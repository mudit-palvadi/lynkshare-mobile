import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/transfer_ad_gate.dart';
import '../../data/crypto/lan_crypto.dart';
import '../../data/discovery/lan_device_name.dart';
import '../../data/discovery/lan_discovery.dart';
import '../../data/discovery/lan_discovery_service.dart';
import '../../data/discovery/lan_manual_address.dart';
import '../../data/discovery/lan_mdns.dart';
import '../../data/discovery/lan_mdns_service.dart';
import '../../data/discovery/lan_tcp_discovery.dart';
import '../../data/protocol/lan_messages.dart';
import '../../data/protocol/lan_protocol.dart';
import '../../data/storage/lan_file_source.dart';
import '../../data/transport/lan_foreground_service.dart';
import '../../data/transport/lan_secure_channel.dart';
import '../../data/transport/lan_server.dart';
import '../../data/transport/lan_transfer_engine.dart';
import '../../data/transport/lan_transfer_preparer.dart';
import '../../data/transport/lan_transfer_rate.dart';
import '../../../recent_transfers/data/models/recent_transfer_record_model.dart';
import '../../../recent_transfers/domain/entities/recent_transfer_record.dart';
import '../../../recent_transfers/presentation/providers/recent_transfers_notifier.dart';
import 'nearby_receive_notifier.dart';

final lanSafPickerProvider = Provider<LanSafPicker>(
  (ref) => MethodChannelLanSafPicker(),
);

final nearbySendProvider =
    NotifierProvider.autoDispose<NearbySendNotifier, NearbySendState>(
      NearbySendNotifier.new,
    );

enum NearbySendPhase {
  idle,
  picked,
  scanning,
  pairing,
  preparing,
  transferring,
  completed,
  failed,
}

class NearbyPeer extends Equatable {
  const NearbyPeer({
    required this.id,
    required this.name,
    required this.address,
    required this.port,
    this.isTrusted = false,
  });

  final String id;
  final String name;
  final String address;
  final int port;
  final bool isTrusted;

  NearbyPeer copyWith({String? name, bool? isTrusted}) => NearbyPeer(
    id: id,
    name: name ?? this.name,
    address: address,
    port: port,
    isTrusted: isTrusted ?? this.isTrusted,
  );

  @override
  List<Object?> get props => [id, name, address, port, isTrusted];
}

class NearbySendState extends Equatable {
  const NearbySendState({
    this.phase = NearbySendPhase.idle,
    this.files = const [],
    this.peers = const [],
    this.selectedPeer,
    this.pairingCode,
    this.progress = 0,
    this.fileIndex = 0,
    this.fileCount = 0,
    this.bytesTransferred = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.etaSeconds = 0,
    this.result,
    this.peerTrusted = false,
    this.canResume = false,
    this.errorMessage,
  });

  final NearbySendPhase phase;
  final List<LanSafFile> files;
  final List<NearbyPeer> peers;
  final NearbyPeer? selectedPeer;
  final String? pairingCode;
  final double progress;
  final int fileIndex;
  final int fileCount;
  final int bytesTransferred;
  final int totalBytes;
  final int bytesPerSecond;
  final int etaSeconds;
  final LanSendResult? result;
  final bool peerTrusted;
  final bool canResume;
  final String? errorMessage;

  NearbySendState copyWith({
    NearbySendPhase? phase,
    List<LanSafFile>? files,
    List<NearbyPeer>? peers,
    NearbyPeer? selectedPeer,
    String? pairingCode,
    double? progress,
    int? fileIndex,
    int? fileCount,
    int? bytesTransferred,
    int? totalBytes,
    int? bytesPerSecond,
    int? etaSeconds,
    LanSendResult? result,
    bool? peerTrusted,
    bool? canResume,
    String? errorMessage,
  }) => NearbySendState(
    phase: phase ?? this.phase,
    files: files ?? this.files,
    peers: peers ?? this.peers,
    selectedPeer: selectedPeer ?? this.selectedPeer,
    pairingCode: pairingCode ?? this.pairingCode,
    progress: progress ?? this.progress,
    fileIndex: fileIndex ?? this.fileIndex,
    fileCount: fileCount ?? this.fileCount,
    bytesTransferred: bytesTransferred ?? this.bytesTransferred,
    totalBytes: totalBytes ?? this.totalBytes,
    bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
    etaSeconds: etaSeconds ?? this.etaSeconds,
    result: result ?? this.result,
    peerTrusted: peerTrusted ?? this.peerTrusted,
    canResume: canResume ?? this.canResume,
    errorMessage: errorMessage ?? this.errorMessage,
  );

  @override
  List<Object?> get props => [
    phase,
    files,
    peers,
    selectedPeer,
    pairingCode,
    progress,
    fileIndex,
    fileCount,
    bytesTransferred,
    totalBytes,
    bytesPerSecond,
    etaSeconds,
    result,
    peerTrusted,
    canResume,
    errorMessage,
  ];
}

class NearbySendNotifier extends Notifier<NearbySendState> {
  LanIdentity? _identity;
  String? _friendlyName;
  List<LanSafFileSource> _sources = const [];
  LanDiscoveryService? _discovery;
  LanMdnsService? _mdns;
  StreamSubscription<List<LanDiscoveryPeer>>? _discoverySub;
  StreamSubscription<List<LanMdnsPeer>>? _mdnsSub;
  LanSecureChannel? _channel;
  LanTransferForegroundService? _foreground;
  Completer<bool>? _codeDecision;
  Uint8List? _completedPeerKey;
  Map<String, Uint8List> _trustedKeys = const {};
  PreparedLanTransfer? _prepared;
  int _autoResumeAttempts = 0;
  final LanTransferRate _rate = LanTransferRate();
  Timer? _scanTimer;
  bool _quietScanning = false;
  bool _cancelled = false;
  bool _codeRejected = false;

  @override
  NearbySendState build() {
    ref.onDispose(() {
      _cancelled = true;
      unawaited(_shutdown());
    });
    return const NearbySendState();
  }

  Future<void> pickFiles() async {
    _cancelled = false;
    final picker = ref.read(lanSafPickerProvider);
    try {
      final files = await picker.pickFiles();
      if (_cancelled) return;
      if (files.isEmpty) return;
      if (files.length > LanLimits.maxFiles) {
        state = state.copyWith(
          phase: NearbySendPhase.failed,
          errorMessage:
              'A transfer can contain at most ${LanLimits.maxFiles} files.',
        );
        return;
      }
      await _closeSources();
      _prepared = null;
      _sources = [
        for (final file in files) LanSafFileSource(file: file, picker: picker),
      ];
      state = NearbySendState(phase: NearbySendPhase.picked, files: files);
      unawaited(startScan());
    } catch (e) {
      if (!_cancelled) {
        state = state.copyWith(
          phase: NearbySendPhase.failed,
          errorMessage: _message(e),
        );
      }
    }
  }

  Future<void> startScan() async {
    if (_sources.isEmpty) return;
    _cancelled = false;
    try {
      final devices = await ref.read(lanTrustedDeviceStoreProvider).load();
      _trustedKeys = {for (final device in devices) device.id: device.ik};
    } catch (_) {
      _trustedKeys = const {};
    }
    if (_cancelled) return;
    state = NearbySendState(
      phase: NearbySendPhase.scanning,
      files: state.files,
    );
    try {
      await _ensureDiscovery();
      // UDP and mDNS are independent discovery paths; one being blocked by
      // the network must not discard peers found by the other.
      var udpScanned = true;
      var mdnsScanned = true;
      try {
        await _discovery!.scan();
      } catch (e) {
        udpScanned = false;
        debugPrint('LAN discovery: UDP scan failed: $e');
      }
      try {
        await _mdns!.scan();
      } catch (e) {
        mdnsScanned = false;
        debugPrint('LAN discovery: mDNS scan failed: $e');
      }
      if (_cancelled) return;
      if (state.peers.isEmpty) await _probeTcpDiscovery();
      if (_cancelled) return;
      if (state.phase == NearbySendPhase.scanning) {
        state = state.copyWith(
          phase: NearbySendPhase.picked,
          errorMessage: !udpScanned && !mdnsScanned && state.peers.isEmpty
              ? 'Could not scan this Wi-Fi. Enter the address manually.'
              : null,
        );
      }
      _startScanTimer();
    } catch (e) {
      state = state.copyWith(
        phase: NearbySendPhase.failed,
        errorMessage: _message(e),
      );
    }
  }

  Future<void> _probeTcpDiscovery() async {
    if (!Platform.isAndroid || _cancelled) return;
    final locals = await ref.read(lanLocalAddressesProvider.future);
    if (locals.isEmpty || _cancelled) return;
    final peers = await LanTcpDiscoveryProbe().probe(localAddresses: locals);
    if (_cancelled) return;
    for (final peer in peers) {
      _upsertPeer(
        NearbyPeer(
          id: peer.id,
          name: peer.name,
          address: peer.address,
          port: peer.port,
        ),
      );
    }
  }

  void _startScanTimer() {
    _scanTimer ??= Timer.periodic(const Duration(seconds: 6), (_) {
      if (_cancelled) return;
      final phase = state.phase;
      if (phase != NearbySendPhase.picked &&
          phase != NearbySendPhase.scanning) {
        return;
      }
      // Stop sweeping once a peer is visible; the user can tap Scan again.
      if (state.peers.isNotEmpty) return;
      unawaited(_quietScan());
    });
  }

  Future<void> _quietScan() async {
    if (_quietScanning || _cancelled || _discovery == null) return;
    _quietScanning = true;
    try {
      try {
        await _discovery!.scan();
      } catch (_) {}
      try {
        await _mdns!.scan();
      } catch (_) {}
      if (state.peers.isEmpty) await _probeTcpDiscovery();
    } finally {
      _quietScanning = false;
    }
  }

  Future<void> cancelScan() async {
    await _stopDiscovery();
    if (state.phase == NearbySendPhase.scanning) {
      state = NearbySendState(
        phase: NearbySendPhase.picked,
        files: state.files,
        peers: state.peers,
      );
    }
  }

  Future<void> selectManualPeer(LanEndpoint endpoint) => selectPeer(
    NearbyPeer(
      id: 'manual:${endpoint.authority}',
      name: endpoint.authority,
      address: endpoint.host,
      port: endpoint.port,
    ),
  );

  Future<void> selectPeer(NearbyPeer peer) async {
    if (state.phase == NearbySendPhase.pairing ||
        state.phase == NearbySendPhase.preparing ||
        state.phase == NearbySendPhase.transferring) {
      return;
    }
    _cancelled = false;
    _codeRejected = false;
    _completedPeerKey = null;
    _prepared = null;
    _autoResumeAttempts = 0;
    state = NearbySendState(
      phase: NearbySendPhase.preparing,
      files: state.files,
      peers: state.peers,
      selectedPeer: peer,
    );

    final allowed = await _showAd();
    if (_cancelled) return;
    if (!allowed) {
      state = NearbySendState(
        phase: NearbySendPhase.picked,
        files: state.files,
        peers: state.peers,
        errorMessage: 'The transfer was not started.',
      );
      return;
    }

    try {
      final identity = await _ensureIdentity();
      if (_cancelled) return;
      final prepared = await LanTransferPreparer.prepare(
        transferId: _randomBytes(16),
        sources: _sources,
        onProgress: (fileIndex, processed, total) {
          if (total == 0 || _cancelled) return;
          state = state.copyWith(
            phase: NearbySendPhase.preparing,
            progress: processed / total,
          );
        },
      );
      if (_cancelled) return;
      _prepared = prepared;
      await _performTransfer(peer, identity, prepared);
    } catch (e) {
      _handleTransferError(e);
    } finally {
      await _finishTransport();
    }
  }

  Future<void> resume() async {
    _autoResumeAttempts = 0;
    await _resume(auto: false);
  }

  Future<void> _resume({required bool auto}) async {
    final prepared = _prepared;
    final previous = state.selectedPeer;
    if (prepared == null ||
        previous == null ||
        previous.id.startsWith('manual:') ||
        state.phase == NearbySendPhase.transferring ||
        (!auto && state.phase == NearbySendPhase.preparing) ||
        (auto && state.phase != NearbySendPhase.preparing)) {
      return;
    }
    _cancelled = false;
    _codeRejected = false;
    _completedPeerKey = null;
    state = NearbySendState(
      phase: NearbySendPhase.preparing,
      files: state.files,
      selectedPeer: previous,
      errorMessage: 'Looking for the receiver...',
    );
    try {
      await _ensureDiscovery();
      // The receiver restarts its listener on a new port, so find the same
      // authenticated device id again before reconnecting.
      try {
        await _discovery!.scan();
      } catch (_) {}
      try {
        await _mdns!.scan();
      } catch (_) {}
      if (_cancelled) return;
      NearbyPeer? target;
      NearbyPeer? findTarget() {
        for (final peer in state.peers) {
          if (peer.id == previous.id) return peer;
        }
        return null;
      }

      target = findTarget();
      if (target == null) {
        // On a hotspot, UDP and mDNS can be blocked while TCP discovery
        // works. Resume must use the same TCP fallback as the first scan.
        await _probeTcpDiscovery();
        if (_cancelled) return;
        target = findTarget();
      }
      if (target == null) {
        throw LanProtocolException(
          LanErrorCode.timeout,
          'Receiver not found. Open Receive nearby on the other phone, '
          'then resume.',
        );
      }
      final identity = await _ensureIdentity();
      if (_cancelled) return;
      state = NearbySendState(
        phase: NearbySendPhase.preparing,
        files: state.files,
        peers: state.peers,
        selectedPeer: target,
      );
      await _performTransfer(target, identity, prepared);
    } catch (e) {
      _handleTransferError(e);
    } finally {
      await _finishTransport();
    }
  }

  Future<void> _performTransfer(
    NearbyPeer peer,
    LanIdentity identity,
    PreparedLanTransfer prepared,
  ) async {
    final trustedKey = _trustedKeys[peer.id];
    var pairingMode = trustedKey == null
        ? LanPairingMode.code
        : LanPairingMode.trusted;
    LanSecureChannel channel;
    try {
      channel = await LanSenderConnector.connect(
        host: peer.address,
        port: peer.port,
        identity: identity,
        deviceName: await _deviceName(identity),
        mode: pairingMode,
        pinnedReceiverIdentityKey: trustedKey,
        confirmCode: pairingMode == LanPairingMode.code ? _confirmCode : null,
      );
    } on LanProtocolException catch (error) {
      if (pairingMode != LanPairingMode.trusted ||
          error.code != LanErrorCode.trustRequired ||
          _cancelled) {
        rethrow;
      }
      // The receiver has not pinned this phone yet. Fall back to the
      // matching code, which still requires the user's explicit comparison.
      pairingMode = LanPairingMode.code;
      state = state.copyWith(
        phase: NearbySendPhase.preparing,
        errorMessage:
            'The receiver has not trusted this phone yet. '
            'Confirm the matching code.',
      );
      channel = await LanSenderConnector.connect(
        host: peer.address,
        port: peer.port,
        identity: identity,
        deviceName: await _deviceName(identity),
        mode: LanPairingMode.code,
        confirmCode: _confirmCode,
      );
    }
    if (_cancelled) {
      await channel.close();
      return;
    }
    _channel = channel;
    _completedPeerKey = channel.peerKey;
    final foreground = ref.read(lanForegroundServiceProvider);
    _foreground = foreground;
    _rate.reset();
    await foreground.start(text: 'Sending nearby files');
    state = state.copyWith(
      phase: NearbySendPhase.transferring,
      pairingCode: null,
      progress: 0,
    );

    final sender = LanSenderEngine(channel: channel, prepared: prepared);
    final result = await sender.run(
      isCancelled: () => _cancelled,
      onProgress: (progress) {
        if (_cancelled) return;
        final fraction = progress.totalBytes == 0
            ? 0.0
            : progress.bytesSent / progress.totalBytes;
        final speed = _rate.update(
          bytes: progress.bytesSent,
          now: DateTime.now(),
        );
        final remaining = progress.totalBytes > progress.bytesSent
            ? progress.totalBytes - progress.bytesSent
            : 0;
        state = state.copyWith(
          phase: NearbySendPhase.transferring,
          progress: fraction,
          fileIndex: progress.fileIndex,
          fileCount: progress.fileCount,
          bytesTransferred: progress.bytesSent,
          totalBytes: progress.totalBytes,
          bytesPerSecond: speed,
          etaSeconds: LanTransferRate.etaSeconds(
            remainingBytes: remaining,
            bytesPerSecond: speed,
          ),
        );
        unawaited(
          foreground.update(
            text: 'Sending files',
            progress: progress.bytesSent,
            max: progress.totalBytes,
          ),
        );
      },
    );
    final resolvedId = channel.peerId ?? peer.id;
    final resolvedName = channel.peerName ?? peer.name;
    var trusted = false;
    final key = _completedPeerKey;
    if (key != null) {
      try {
        trusted = await ref
            .read(lanTrustedDeviceStoreProvider)
            .isTrusted(resolvedId, key);
      } catch (_) {
        // Trust is a convenience; never fail a completed transfer over it.
      }
    }
    if (_cancelled) return;
    _prepared = null;
    _autoResumeAttempts = 0;
    state = NearbySendState(
      phase: NearbySendPhase.completed,
      files: state.files,
      peers: state.peers,
      selectedPeer: NearbyPeer(
        id: resolvedId,
        name: resolvedName,
        address: peer.address,
        port: peer.port,
        isTrusted: trusted,
      ),
      progress: 1,
      result: result,
      peerTrusted: trusted,
    );
    unawaited(_recordSent(prepared, result, resolvedName));
  }

  Future<void> _recordSent(
    PreparedLanTransfer prepared,
    LanSendResult result,
    String peerName,
  ) async {
    try {
      await ref
          .read(recentTransfersProvider.notifier)
          .addRecord(
            RecentTransferRecordModel(
              id: LanCodec.hex(prepared.offer.transferId),
              type: RecentTransferType.sent,
              fileNames: [for (final file in prepared.offer.files) file.name],
              totalSize: result.totalBytes,
              timestamp: DateTime.now(),
              status: 'completed',
              peerName: peerName,
              channel: 'nearby',
            ),
          );
    } catch (_) {
      // History is best-effort; never fail a completed transfer over it.
    }
  }

  void _handleTransferError(Object error) {
    if (_cancelled) return;
    debugPrint('LAN sender: transfer error: $error');
    if (_codeRejected) {
      state = NearbySendState(
        phase: NearbySendPhase.picked,
        files: state.files,
        errorMessage: 'The pairing code was not confirmed.',
      );
      return;
    }
    final peer = state.selectedPeer;
    final resumable =
        _prepared != null &&
        peer != null &&
        !peer.id.startsWith('manual:') &&
        _isRetryable(error);
    if (resumable && _canAutoRetry(error) && _autoResumeAttempts < 3) {
      _autoResumeAttempts++;
      state = NearbySendState(
        phase: NearbySendPhase.preparing,
        files: state.files,
        peers: state.peers,
        selectedPeer: peer,
        errorMessage: _autoResumeAttempts == 1
            ? 'Connection lost. Reconnecting...'
            : 'Reconnecting (attempt $_autoResumeAttempts of 3)...',
      );
      unawaited(_scheduleAutoResume());
      return;
    }
    state = NearbySendState(
      phase: NearbySendPhase.failed,
      files: state.files,
      peers: state.peers,
      selectedPeer: peer,
      canResume: resumable,
      errorMessage: _message(error),
    );
  }

  Future<void> _scheduleAutoResume() async {
    final attempt = _autoResumeAttempts;
    await Future<void>.delayed(Duration(seconds: attempt));
    if (_cancelled || state.phase != NearbySendPhase.preparing) return;
    await _resume(auto: true);
  }

  bool _isRetryable(Object error) {
    if (error is LanProtocolException) {
      return error.retryable &&
          error.code != LanErrorCode.cancelled &&
          error.code != LanErrorCode.receipt;
    }
    return error is SocketException || error is TimeoutException;
  }

  bool _canAutoRetry(Object error) {
    if (error is LanProtocolException) {
      return error.code != LanErrorCode.noSpace &&
          error.code != LanErrorCode.code;
    }
    return true;
  }

  Future<void> _finishTransport() async {
    await _channel?.close();
    _channel = null;
    await _foreground?.stop();
    _foreground = null;
    await _stopDiscovery();
  }

  void acceptCode() {
    _codeDecision?.complete(true);
    _codeDecision = null;
  }

  void rejectCode() {
    _codeRejected = true;
    _codeDecision?.complete(false);
    _codeDecision = null;
  }

  Future<void> cancel() async {
    _cancelled = true;
    _codeRejected = false;
    _codeDecision?.complete(false);
    _codeDecision = null;
    await _shutdown();
    state = const NearbySendState();
  }

  Future<void> reset() async {
    await _shutdown();
    state = const NearbySendState();
  }

  /// Drops the cached identity after the receiver resets it in Settings.
  Future<void> resetIdentity() async {
    _identity = null;
    _friendlyName = null;
    await _stopDiscovery();
    if (_sources.isNotEmpty && !_cancelled) {
      await startScan();
    }
  }

  Future<void> trustPeer() async {
    final peer = state.selectedPeer;
    final key = _completedPeerKey;
    if (peer == null || key == null) return;
    try {
      await ref
          .read(lanTrustedDeviceStoreProvider)
          .trust(id: peer.id, name: peer.name, ik: key);
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    _trustedKeys = {..._trustedKeys, peer.id: key};
    state = state.copyWith(
      peerTrusted: true,
      selectedPeer: peer.copyWith(isTrusted: true),
      peers: [
        for (final item in state.peers)
          item.id == peer.id ? item.copyWith(isTrusted: true) : item,
      ],
    );
  }

  /// Returns to the peer step without reopening the file picker.
  void tryAnotherDevice() {
    if (_sources.isEmpty) return;
    _prepared = null;
    _completedPeerKey = null;
    state = NearbySendState(
      phase: NearbySendPhase.picked,
      files: state.files,
      peers: state.peers,
    );
  }

  Future<bool> _confirmCode(String code, LanPeerInfo receiver) {
    _codeDecision = Completer<bool>();
    state = state.copyWith(
      phase: NearbySendPhase.pairing,
      pairingCode: code,
      selectedPeer: NearbyPeer(
        id: receiver.id,
        name: receiver.name,
        address: state.selectedPeer?.address ?? '',
        port: state.selectedPeer?.port ?? 0,
      ),
    );
    return _codeDecision!.future;
  }

  Future<bool> _showAd() async {
    var allowed = false;
    await TransferAdGate().start(
      p2p: true,
      online: await _isOnline(),
      onAllowed: () => allowed = true,
    );
    return allowed;
  }

  Future<LanIdentity> _ensureIdentity() async {
    final existing = _identity;
    if (existing != null) return existing;
    final identity = await ref.read(lanIdentityStoreProvider).loadOrCreate();
    _identity = identity;
    return identity;
  }

  Future<void> _ensureDiscovery() async {
    if (_discovery != null) return;
    final identity = await _ensureIdentity();
    final platform = ref.read(lanPlatformProvider);
    final deviceName = await _deviceName(identity);
    final discovery = LanDiscoveryService(
      // The same socket the app-open receiver advertises on. Binding a second
      // ephemeral socket made the sender miss every 53317 announce.
      transport: ref.read(lanDiscoveryTransportProvider),
      deviceId: identity.id,
      deviceName: deviceName,
      dataPort: 1,
      platform: platform,
      knownPeers: ref.read(lanKnownPeerStoreProvider),
    );
    _discovery = discovery;
    _discoverySub = discovery.changes.listen((peers) {
      for (final peer in peers) {
        _upsertPeer(
          NearbyPeer(
            id: peer.id,
            name: peer.name,
            address: peer.address.address,
            port: peer.port,
          ),
        );
      }
    });
    final mdns = LanMdnsService(
      transport: UdpLanMdnsTransport(),
      deviceId: identity.id,
      deviceName: deviceName,
      dataPort: 1,
      platform: platform,
    );
    _mdns = mdns;
    _mdnsSub = mdns.changes.listen((peers) {
      for (final peer in peers) {
        _upsertPeer(
          NearbyPeer(
            id: peer.id,
            name: peer.name,
            address: peer.address.address,
            port: peer.port,
          ),
        );
      }
    });
  }

  void _upsertPeer(NearbyPeer peer) {
    if (_cancelled) return;
    final trusted = NearbyPeer(
      id: peer.id,
      name: peer.name,
      address: peer.address,
      port: peer.port,
      isTrusted: _trustedKeys.containsKey(peer.id),
    );
    final peers = [
      trusted,
      ...state.peers.where((item) => item.id != trusted.id),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    state = state.copyWith(peers: peers);
  }

  Future<void> _stopDiscovery() async {
    _scanTimer?.cancel();
    _scanTimer = null;
    await _discoverySub?.cancel();
    _discoverySub = null;
    await _mdnsSub?.cancel();
    _mdnsSub = null;
    await _discovery?.stop();
    _discovery = null;
    await _mdns?.stop();
    _mdns = null;
  }

  Future<void> _closeSources() async {
    final sources = _sources;
    _sources = const [];
    for (final source in sources) {
      await source.close();
    }
  }

  Future<void> _shutdown() async {
    await _channel?.close();
    _channel = null;
    await _stopDiscovery();
    await _foreground?.stop();
    _foreground = null;
    _completedPeerKey = null;
    _prepared = null;
    await _closeSources();
    _identity = null;
  }

  Future<bool> _isOnline() async {
    try {
      final result = await InternetAddress.lookup(
        'example.com',
      ).timeout(const Duration(milliseconds: 1500));
      return result.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<String> _deviceName(LanIdentity identity) async {
    final cached = _friendlyName;
    if (cached != null) return cached;
    final name = LanDeviceName.resolve(
      await ref.read(lanPlatformProvider).deviceName(),
      identity.id,
    );
    _friendlyName = name;
    return name;
  }

  String _message(Object error) {
    if (error is LanProtocolException) return error.message;
    return 'Nearby transfer failed. Please try again.';
  }

  Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }
}
