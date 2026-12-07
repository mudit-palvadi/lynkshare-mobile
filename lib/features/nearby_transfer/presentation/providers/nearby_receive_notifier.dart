import 'dart:async';
import 'dart:io';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../../core/services/download_folder_service.dart';
import '../../data/discovery/lan_device_name.dart';
import '../../data/discovery/lan_discovery_service.dart';
import '../../data/discovery/lan_known_peer_store.dart';
import '../../data/discovery/lan_local_addresses.dart';
import '../../data/discovery/lan_mdns_service.dart';
import '../../data/discovery/lan_platform_service.dart';
import '../../data/discovery/lan_tcp_discovery.dart';
import '../../data/protocol/lan_manifest.dart';
import '../../data/protocol/lan_protocol.dart';
import '../../data/storage/lan_checkpoint.dart';
import '../../data/storage/lan_file_publisher.dart';
import '../../data/storage/lan_free_space_service.dart';
import '../../data/storage/lan_identity_store.dart';
import '../../data/storage/lan_space_preflight.dart';
import '../../data/storage/lan_trusted_device_store.dart';
import '../../data/transport/lan_foreground_service.dart';
import '../../data/transport/lan_secure_channel.dart';
import '../../data/transport/lan_server.dart';
import '../../data/transport/lan_transfer_engine.dart';
import '../../data/transport/lan_transfer_rate.dart';
import '../../../onboarding/presentation/providers/onboarding_provider.dart';
import '../../../recent_transfers/data/models/recent_transfer_record_model.dart';
import '../../../recent_transfers/domain/entities/recent_transfer_record.dart';
import '../../../recent_transfers/presentation/providers/recent_transfers_notifier.dart';

final lanIdentityStoreProvider = Provider<LanIdentityStore>(
  (ref) => LanIdentityStore(),
);

final lanCheckpointRootProvider = FutureProvider<Directory>((ref) async {
  final dir = await getApplicationSupportDirectory();
  return Directory('${dir.path}/lynk_lan_sessions');
});

final lanTrustedDeviceStoreProvider = Provider<LanTrustedDeviceStore>(
  (ref) => LanTrustedDeviceStore(),
);

/// Best-effort IPv4 addresses shown to the user for the manual fallback.
final lanLocalAddressesProvider = FutureProvider.autoDispose<List<String>>((
  ref,
) async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final lan = <InternetAddress>[];
    for (final interface in interfaces) {
      if (LanLocalAddresses.isVpnInterface(interface.name)) continue;
      if (!LanLocalAddresses.isLanInterface(interface.name)) continue;
      lan.addAll(interface.addresses);
    }
    // Do not offer a cellular or VPN address as a manual LAN fallback; the
    // other phone cannot route to it.
    return LanLocalAddresses.preferred(lan);
  } catch (_) {
    return const [];
  }
});

final lanPlatformProvider = Provider<LanPlatform>(
  (ref) => LanPlatformService(),
);

final lanFilePublisherProvider = Provider<LanFilePublisher>(
  (ref) => LanFilePublisher(folders: DownloadFolderService()),
);

final lanKnownPeerStoreProvider = Provider<LanKnownPeerStore>(
  (ref) => LanKnownPeerStore(),
);

/// One UDP socket for discovery, shared by the app-open receiver and the
/// sender's scanner. Two sockets cannot both receive port 53317 datagrams.
final lanDiscoveryTransportProvider = Provider<UdpLanDiscoveryTransport>((ref) {
  final transport = UdpLanDiscoveryTransport();
  ref.onDispose(() => unawaited(transport.dispose()));
  return transport;
});

final lanFreeSpaceProvider = Provider<LanFreeSpaceProvider>(
  (ref) => LanFreeSpaceService(),
);

final lanForegroundServiceProvider = Provider<LanTransferForegroundService>(
  (ref) => LanTransferForegroundService(),
);

final nearbyVisibilityProvider =
    NotifierProvider<NearbyVisibilityNotifier, bool>(
      NearbyVisibilityNotifier.new,
    );

class NearbyVisibilityNotifier extends Notifier<bool> {
  static const String storageKey = 'nearby_visible_while_open';

  @override
  bool build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return prefs.getBool(storageKey) ?? true;
  }

  Future<void> setVisible(bool value) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setBool(storageKey, value);
    state = value;
  }
}

final nearbyReceiveProvider =
    NotifierProvider<NearbyReceiveNotifier, NearbyReceiveState>(
      NearbyReceiveNotifier.new,
    );

enum NearbyReceivePhase {
  idle,
  starting,
  waiting,
  pairing,
  offer,
  transferring,
  completed,
  failed,
}

class NearbyReceiveState extends Equatable {
  const NearbyReceiveState({
    this.phase = NearbyReceivePhase.idle,
    this.deviceName,
    this.connectionAddress,
    this.peerId,
    this.peerName,
    this.pairingCode,
    this.offer,
    this.progress = 0,
    this.fileIndex = 0,
    this.fileCount = 0,
    this.bytesTransferred = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.etaSeconds = 0,
    this.published = const [],
    this.peerTrusted = false,
    this.peerAutoAccept = false,
    this.errorMessage,
  });

  final NearbyReceivePhase phase;
  final String? deviceName;
  final String? connectionAddress;
  final String? peerId;
  final String? peerName;
  final String? pairingCode;
  final LanOffer? offer;
  final double progress;
  final int fileIndex;
  final int fileCount;
  final int bytesTransferred;
  final int totalBytes;
  final int bytesPerSecond;
  final int etaSeconds;
  final List<LanPublishedFile> published;
  final bool peerTrusted;
  final bool peerAutoAccept;
  final String? errorMessage;

  NearbyReceiveState copyWith({
    NearbyReceivePhase? phase,
    String? deviceName,
    String? connectionAddress,
    String? peerId,
    String? peerName,
    String? pairingCode,
    LanOffer? offer,
    double? progress,
    int? fileIndex,
    int? fileCount,
    int? bytesTransferred,
    int? totalBytes,
    int? bytesPerSecond,
    int? etaSeconds,
    List<LanPublishedFile>? published,
    bool? peerTrusted,
    bool? peerAutoAccept,
    String? errorMessage,
  }) => NearbyReceiveState(
    phase: phase ?? this.phase,
    deviceName: deviceName ?? this.deviceName,
    connectionAddress: connectionAddress ?? this.connectionAddress,
    peerId: peerId ?? this.peerId,
    peerName: peerName ?? this.peerName,
    pairingCode: pairingCode ?? this.pairingCode,
    offer: offer ?? this.offer,
    progress: progress ?? this.progress,
    fileIndex: fileIndex ?? this.fileIndex,
    fileCount: fileCount ?? this.fileCount,
    bytesTransferred: bytesTransferred ?? this.bytesTransferred,
    totalBytes: totalBytes ?? this.totalBytes,
    bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
    etaSeconds: etaSeconds ?? this.etaSeconds,
    published: published ?? this.published,
    peerTrusted: peerTrusted ?? this.peerTrusted,
    peerAutoAccept: peerAutoAccept ?? this.peerAutoAccept,
    errorMessage: errorMessage ?? this.errorMessage,
  );

  @override
  List<Object?> get props => [
    phase,
    deviceName,
    connectionAddress,
    peerId,
    peerName,
    pairingCode,
    offer,
    progress,
    fileIndex,
    fileCount,
    bytesTransferred,
    totalBytes,
    bytesPerSecond,
    etaSeconds,
    published,
    peerTrusted,
    peerAutoAccept,
    errorMessage,
  ];
}

class NearbyReceiveNotifier extends Notifier<NearbyReceiveState> {
  LanReceiverServer? _server;
  LanDiscoveryService? _discovery;
  LanMdnsService? _mdns;
  LanSecureChannel? _channel;
  LanTcpDiscoveryServer? _tcpDiscovery;
  LanTransferForegroundService? _foreground;
  Completer<bool>? _offerDecision;
  Uint8List? _peerKey;
  Timer? _addressTimer;
  final LanTransferRate _rate = LanTransferRate();
  bool _cancelled = false;
  bool _started = false;
  bool _declinedOffer = false;
  bool _restartAfterCancel = false;

  @override
  NearbyReceiveState build() {
    ref.onDispose(() {
      _cancelled = true;
      unawaited(_shutdown());
    });
    return const NearbyReceiveState();
  }

  Future<void> start({String? notice}) async {
    if (_started) return;
    _started = true;
    _cancelled = false;
    _declinedOffer = false;
    _restartAfterCancel = false;
    _peerKey = null;
    state = const NearbyReceiveState(phase: NearbyReceivePhase.starting);
    try {
      final identity = await ref.read(lanIdentityStoreProvider).loadOrCreate();
      final root = await ref.read(lanCheckpointRootProvider.future);
      if (_cancelled) return;
      await root.create(recursive: true);
      final store = LanCheckpointStore(root: root);
      final platform = ref.read(lanPlatformProvider);
      final deviceName = LanDeviceName.resolve(
        await platform.deviceName(),
        identity.id,
      );
      final server = await LanReceiverServer.start(
        identity: identity,
        deviceName: deviceName,
        pinnedSenderKeyFor: (sender) async {
          try {
            final device = await ref
                .read(lanTrustedDeviceStoreProvider)
                .find(sender.id);
            return device?.ik;
          } catch (_) {
            return null;
          }
        },
        onVerificationCode: (code, sender) {
          state = state.copyWith(
            phase: NearbyReceivePhase.pairing,
            pairingCode: code,
            peerName: sender.name,
          );
        },
      );
      if (_cancelled) {
        await server.close();
        return;
      }
      _server = server;
      // Accept immediately. Discovery/mDNS can stall on Android's port 5353;
      // the device can already be listed by the TCP discovery server while
      // this loop is what turns the sender's connection into a code.
      unawaited(_acceptLoop(store));
      try {
        _tcpDiscovery = await LanTcpDiscoveryServer.start(
          deviceId: identity.id,
          deviceName: deviceName,
          dataPort: server.port,
        ).timeout(const Duration(seconds: 2));
      } catch (e) {
        debugPrint('LAN discovery: TCP discovery server failed: $e');
      }
      if (_cancelled) return;
      final addresses = await ref
          .read(lanLocalAddressesProvider.future)
          .timeout(const Duration(seconds: 3), onTimeout: () => const []);
      if (_cancelled) return;
      final connectionAddress = addresses.isEmpty
          ? null
          : addresses
                .take(3)
                .map((address) => '$address:${server.port}')
                .join('\n');
      final discovery = LanDiscoveryService(
        transport: ref.read(lanDiscoveryTransportProvider),
        deviceId: identity.id,
        deviceName: deviceName,
        dataPort: server.port,
        platform: platform,
        knownPeers: ref.read(lanKnownPeerStoreProvider),
      );
      _discovery = discovery;
      var udpAdvertised = true;
      try {
        await discovery.startAdvertising().timeout(const Duration(seconds: 3));
      } catch (e) {
        udpAdvertised = false;
        debugPrint('LAN discovery: UDP advertising failed: $e');
      }
      if (_cancelled) return;
      final mdns = LanMdnsService(
        transport: UdpLanMdnsTransport(),
        deviceId: identity.id,
        deviceName: deviceName,
        dataPort: server.port,
        platform: platform,
      );
      _mdns = mdns;
      var mdnsAdvertised = true;
      try {
        await mdns.startAdvertising().timeout(const Duration(seconds: 3));
      } catch (e) {
        mdnsAdvertised = false;
        debugPrint('LAN discovery: mDNS advertising failed: $e');
      }
      if (_cancelled) return;
      if (state.phase == NearbyReceivePhase.starting) {
        state = NearbyReceiveState(
          phase: NearbyReceivePhase.waiting,
          deviceName: deviceName,
          connectionAddress: connectionAddress,
          errorMessage:
              notice ??
              (udpAdvertised || mdnsAdvertised
                  ? null
                  : 'Automatic discovery is blocked on this Wi-Fi. Enter the '
                        'address below on the sender.'),
        );
      } else {
        // A sender can connect while discovery is still starting. Do not
        // overwrite the pairing code or offer it has produced.
        state = state.copyWith(
          deviceName: deviceName,
          connectionAddress: connectionAddress,
        );
      }
      _startAddressRefresh();
    } catch (e) {
      if (!_cancelled) {
        state = NearbyReceiveState(
          phase: NearbyReceivePhase.failed,
          errorMessage: _message(e),
        );
      }
      await _shutdown();
    }
  }

  void acceptOffer() {
    if (_offerDecision == null) return;
    _offerDecision!.complete(true);
    _offerDecision = null;
    final offer = state.offer;
    if (offer != null) _beginReceiving(offer);
  }

  void _beginReceiving(LanOffer offer) {
    state = state.copyWith(phase: NearbyReceivePhase.transferring);
    _rate.reset();
    final LanTransferForegroundService foreground =
        _foreground ?? ref.read(lanForegroundServiceProvider);
    _foreground = foreground;
    unawaited(
      foreground.start(
        text:
            'Receiving ${offer.fileCount} file${offer.fileCount == 1 ? '' : 's'}',
      ),
    );
  }

  Future<bool> _autoAccept(String peerId, Uint8List? peerKey) async {
    if (peerKey == null) return false;
    try {
      final device = await ref.read(lanTrustedDeviceStoreProvider).find(peerId);
      return device != null &&
          device.autoAccept &&
          _bytesEqual(device.ik, peerKey);
    } catch (_) {
      return false;
    }
  }

  void declineOffer() {
    _declinedOffer = true;
    _offerDecision?.complete(false);
    _offerDecision = null;
  }

  /// Rejects the current request but keeps the receiver visible.
  Future<void> cancelRequest() async {
    _restartAfterCancel = true;
    _cancelled = true;
    _offerDecision?.complete(false);
    _offerDecision = null;
    await _shutdown();
    state = const NearbyReceiveState();
  }

  Future<void> cancel() async {
    _restartAfterCancel = false;
    _declinedOffer = false;
    _cancelled = true;
    _offerDecision?.complete(false);
    _offerDecision = null;
    await _shutdown();
    state = const NearbyReceiveState();
  }

  Future<void> resetToIdle() async {
    await cancel();
    if (ref.read(nearbyVisibilityProvider)) await start();
  }

  void _startAddressRefresh() {
    _addressTimer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      if (_cancelled || _server == null) return;
      final phase = state.phase;
      if (phase != NearbyReceivePhase.waiting &&
          phase != NearbyReceivePhase.pairing &&
          phase != NearbyReceivePhase.offer) {
        return;
      }
      unawaited(_refreshAddress());
    });
  }

  Future<void> _refreshAddress() async {
    final server = _server;
    if (server == null) return;
    final addresses = await ref.read(lanLocalAddressesProvider.future);
    if (addresses.isEmpty || _cancelled || _server == null) return;
    final address = addresses
        .take(3)
        .map((item) => '$item:${server.port}')
        .join('\n');
    if (address != state.connectionAddress) {
      state = state.copyWith(connectionAddress: address);
    }
    unawaited(_discovery?.reannounce());
    unawaited(_mdns?.reannounce());
  }

  Future<void> _acceptLoop(LanCheckpointStore store) async {
    final LanTransferForegroundService foreground =
        _foreground ?? ref.read(lanForegroundServiceProvider);
    _foreground = foreground;
    var restart = false;
    String? restartNotice;
    try {
      while (!_cancelled) {
        final LanSecureChannel channel;
        try {
          channel = await _server!.accept();
        } on LanProtocolException {
          if (_cancelled) return;
          // A failed handshake (unknown trusted sender, wrong code, stray
          // probe) must not kill the receiver. Keep the same port and let a
          // sender retry or fall back to the matching code.
          state = NearbyReceiveState(
            phase: NearbyReceivePhase.waiting,
            deviceName: state.deviceName,
            connectionAddress: state.connectionAddress,
          );
          continue;
        }
        _channel = channel;
        _peerKey = channel.peerKey;
        final peerId = channel.peerId;
        if (peerId == null) {
          throw LanProtocolException(
            LanErrorCode.protocol,
            'The sender identity was not established.',
          );
        }
        final receiver = LanReceiverEngine(
          channel: channel,
          store: store,
          publisher: ref.read(lanFilePublisherProvider),
          peerId: peerId,
          freeSpace: ref.read(lanFreeSpaceProvider),
        );
        final result = await receiver.run(
          onOffer: (offer) async {
            // The engine is already subscribed to the channel, so stopping
            // discovery here cannot drop the OFFER. Advertising a paired
            // receiver would invite senders to a closed data listener.
            await _stopAdvertising();
            final auto = await _autoAccept(peerId, channel.peerKey);
            if (_cancelled) return false;
            if (auto) {
              state = state.copyWith(
                phase: NearbyReceivePhase.transferring,
                offer: offer,
                peerId: peerId,
                peerName: channel.peerName,
              );
              _beginReceiving(offer);
              return true;
            }
            _offerDecision = Completer<bool>();
            state = state.copyWith(
              phase: NearbyReceivePhase.offer,
              offer: offer,
              peerId: peerId,
              peerName: channel.peerName,
            );
            return _offerDecision!.future;
          },
          onProgress: (progress) {
            if (_cancelled) return;
            final fraction = progress.totalBytes == 0
                ? 0.0
                : progress.bytesReceived / progress.totalBytes;
            final speed = _rate.update(
              bytes: progress.bytesReceived,
              now: DateTime.now(),
            );
            final remaining = progress.totalBytes > progress.bytesReceived
                ? progress.totalBytes - progress.bytesReceived
                : 0;
            state = state.copyWith(
              phase: NearbyReceivePhase.transferring,
              progress: fraction,
              fileIndex: progress.fileIndex,
              fileCount: progress.fileCount,
              bytesTransferred: progress.bytesReceived,
              totalBytes: progress.totalBytes,
              bytesPerSecond: speed,
              etaSeconds: LanTransferRate.etaSeconds(
                remainingBytes: remaining,
                bytesPerSecond: speed,
              ),
            );
            unawaited(
              foreground.update(
                text: 'Receiving files',
                progress: progress.bytesReceived,
                max: progress.totalBytes,
              ),
            );
          },
        );
        var trusted = false;
        var autoAccept = false;
        final key = _peerKey;
        if (key != null) {
          try {
            final device = await ref
                .read(lanTrustedDeviceStoreProvider)
                .find(peerId);
            trusted = device != null && _bytesEqual(device.ik, key);
            autoAccept = trusted && device.autoAccept;
          } catch (_) {
            // Trust is a convenience; never fail a completed transfer over it.
          }
        }
        if (_cancelled) return;
        state = state.copyWith(
          phase: NearbyReceivePhase.completed,
          progress: 1,
          published: result.published,
          peerId: peerId,
          peerName: channel.peerName,
          peerTrusted: trusted,
          peerAutoAccept: autoAccept,
          errorMessage: null,
        );
        final offer = state.offer;
        if (offer != null) {
          unawaited(_recordReceived(offer, result, channel.peerName));
        }
        return;
      }
    } catch (e) {
      if (_declinedOffer) {
        _declinedOffer = false;
        restart = true;
      } else if (!_cancelled) {
        if (_canAutoRestart(e)) {
          restart = true;
          restartNotice =
              'Connection lost. Waiting for the sender to resume...';
        } else {
          state = state.copyWith(
            phase: NearbyReceivePhase.failed,
            errorMessage: _message(e),
          );
        }
      }
    } finally {
      _addressTimer?.cancel();
      _addressTimer = null;
      await _channel?.close();
      _channel = null;
      await foreground.stop();
      await _stopAdvertising();
      final shouldRestart = restart || _restartAfterCancel;
      _restartAfterCancel = false;
      _started = false;
      if (shouldRestart && ref.read(nearbyVisibilityProvider)) {
        unawaited(start(notice: restartNotice));
      }
    }
  }

  bool _canAutoRestart(Object error) {
    if (error is LanProtocolException) {
      return error.retryable &&
          error.code != LanErrorCode.cancelled &&
          error.code != LanErrorCode.noSpace &&
          error.code != LanErrorCode.receipt;
    }
    return error is SocketException || error is TimeoutException;
  }

  Future<void> _recordReceived(
    LanOffer offer,
    LanReceiveResult result,
    String? peerName,
  ) async {
    try {
      await ref
          .read(recentTransfersProvider.notifier)
          .addRecord(
            RecentTransferRecordModel(
              id: LanCodec.hex(offer.transferId),
              type: RecentTransferType.received,
              fileNames: [for (final file in result.published) file.savedName],
              totalSize: result.totalBytes,
              timestamp: DateTime.now(),
              status: 'completed',
              filePaths: [for (final file in result.published) file.uri],
              peerName: peerName,
              channel: 'nearby',
            ),
          );
    } catch (_) {
      // History is best-effort; never fail a completed transfer over it.
    }
  }

  Future<void> trustPeer({bool autoAccept = false}) async {
    final peerId = state.peerId;
    final key = _peerKey;
    if (peerId == null || key == null) return;
    final name = state.peerName;
    if (name == null) return;
    try {
      await ref
          .read(lanTrustedDeviceStoreProvider)
          .trust(id: peerId, name: name, ik: key, autoAccept: autoAccept);
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      peerTrusted: true,
      peerAutoAccept: autoAccept || state.peerAutoAccept,
    );
  }

  Future<void> _stopAdvertising() async {
    await _tcpDiscovery?.close();
    _tcpDiscovery = null;
    await _discovery?.stop();
    _discovery = null;
    await _mdns?.stop();
    _mdns = null;
    await _server?.close();
    _server = null;
  }

  Future<void> _shutdown() async {
    _addressTimer?.cancel();
    _addressTimer = null;
    await _channel?.close();
    _channel = null;
    await _stopAdvertising();
    await _foreground?.stop();
    _foreground = null;
    _peerKey = null;
    _started = false;
  }

  String _message(Object error) {
    if (error is LanProtocolException) return error.message;
    return 'Nearby transfer failed. Please try again.';
  }
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var index = 0; index < a.length; index++) {
    difference |= a[index] ^ b[index];
  }
  return difference == 0;
}
