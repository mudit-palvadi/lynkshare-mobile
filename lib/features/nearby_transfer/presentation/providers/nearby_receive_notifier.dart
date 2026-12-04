import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/discovery/lan_discovery_service.dart';
import '../../data/discovery/lan_local_addresses.dart';
import '../../data/discovery/lan_mdns_service.dart';
import '../../data/discovery/lan_platform_service.dart';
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
    final other = <InternetAddress>[];
    for (final interface in interfaces) {
      if (LanLocalAddresses.isVpnInterface(interface.name)) continue;
      final target = LanLocalAddresses.isLanInterface(interface.name)
          ? lan
          : other;
      target.addAll(interface.addresses);
    }
    return [
      ...LanLocalAddresses.preferred(lan),
      ...LanLocalAddresses.preferred(other),
    ];
  } catch (_) {
    return const [];
  }
});

final lanPlatformProvider = Provider<LanPlatform>(
  (ref) => LanPlatformService(),
);

final lanFilePublisherProvider = Provider<LanFilePublisher>(
  (ref) => LanFilePublisher(),
);

final lanFreeSpaceProvider = Provider<LanFreeSpaceProvider>(
  (ref) => LanFreeSpaceService(),
);

final lanForegroundServiceProvider = Provider<LanTransferForegroundService>(
  (ref) => LanTransferForegroundService(),
);

final nearbyReceiveProvider =
    NotifierProvider.autoDispose<NearbyReceiveNotifier, NearbyReceiveState>(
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
    this.published = const [],
    this.peerTrusted = false,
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
  final List<LanPublishedFile> published;
  final bool peerTrusted;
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
    List<LanPublishedFile>? published,
    bool? peerTrusted,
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
    published: published ?? this.published,
    peerTrusted: peerTrusted ?? this.peerTrusted,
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
    published,
    peerTrusted,
    errorMessage,
  ];
}

class NearbyReceiveNotifier extends Notifier<NearbyReceiveState> {
  LanReceiverServer? _server;
  LanDiscoveryService? _discovery;
  LanMdnsService? _mdns;
  LanSecureChannel? _channel;
  LanTransferForegroundService? _foreground;
  Completer<bool>? _offerDecision;
  Uint8List? _peerKey;
  bool _cancelled = false;
  bool _started = false;

  @override
  NearbyReceiveState build() {
    ref.onDispose(() {
      _cancelled = true;
      unawaited(_shutdown());
    });
    return const NearbyReceiveState();
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _cancelled = false;
    _peerKey = null;
    state = const NearbyReceiveState(phase: NearbyReceivePhase.starting);
    try {
      final identity = await ref.read(lanIdentityStoreProvider).loadOrCreate();
      final root = await ref.read(lanCheckpointRootProvider.future);
      if (_cancelled) return;
      await root.create(recursive: true);
      final store = LanCheckpointStore(root: root);
      final deviceName = 'LynkShare ${identity.id.substring(0, 4)}';
      final server = await LanReceiverServer.start(
        identity: identity,
        deviceName: deviceName,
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
      final addresses = await ref.read(lanLocalAddressesProvider.future);
      if (_cancelled) return;
      final connectionAddress = addresses.isEmpty
          ? null
          : addresses
                .take(3)
                .map((address) => '$address:${server.port}')
                .join('\n');
      final platform = ref.read(lanPlatformProvider);
      final discovery = LanDiscoveryService(
        transport: UdpLanDiscoveryTransport(),
        deviceId: identity.id,
        deviceName: deviceName,
        dataPort: server.port,
        platform: platform,
      );
      _discovery = discovery;
      try {
        await discovery.startAdvertising();
      } catch (_) {
        // The mDNS and QR/manual paths remain usable.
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
      try {
        await mdns.startAdvertising();
      } catch (_) {
        // UDP discovery remains usable.
      }
      if (_cancelled) return;
      state = NearbyReceiveState(
        phase: NearbyReceivePhase.waiting,
        deviceName: deviceName,
        connectionAddress: connectionAddress,
      );
      unawaited(_acceptLoop(store));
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
    if (offer != null) {
      state = state.copyWith(phase: NearbyReceivePhase.transferring);
      _foreground = ref.read(lanForegroundServiceProvider);
      unawaited(
        _foreground!.start(
          text:
              'Receiving ${offer.fileCount} file${offer.fileCount == 1 ? '' : 's'}',
        ),
      );
    }
  }

  void declineOffer() {
    _offerDecision?.complete(false);
    _offerDecision = null;
  }

  Future<void> cancel() async {
    _cancelled = true;
    _offerDecision?.complete(false);
    _offerDecision = null;
    await _shutdown();
    state = const NearbyReceiveState();
  }

  Future<void> _acceptLoop(LanCheckpointStore store) async {
    final LanTransferForegroundService foreground =
        _foreground ?? ref.read(lanForegroundServiceProvider);
    _foreground = foreground;
    try {
      final channel = await _server!.accept();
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
        onOffer: (offer) {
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
          state = state.copyWith(
            phase: NearbyReceivePhase.transferring,
            progress: fraction,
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
      final key = _peerKey;
      if (key != null) {
        try {
          trusted = await ref
              .read(lanTrustedDeviceStoreProvider)
              .isTrusted(peerId, key);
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
        errorMessage: null,
      );
    } catch (e) {
      if (!_cancelled) {
        state = state.copyWith(
          phase: NearbyReceivePhase.failed,
          errorMessage: _message(e),
        );
      }
    } finally {
      await foreground.stop();
      await _stopAdvertising();
      _started = false;
    }
  }

  Future<void> trustPeer() async {
    final peerId = state.peerId;
    final key = _peerKey;
    if (peerId == null || key == null) return;
    final name = state.peerName;
    if (name == null) return;
    try {
      await ref
          .read(lanTrustedDeviceStoreProvider)
          .trust(id: peerId, name: name, ik: key);
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    state = state.copyWith(peerTrusted: true);
  }

  Future<void> _stopAdvertising() async {
    await _discovery?.stop();
    _discovery = null;
    await _mdns?.stop();
    _mdns = null;
    await _server?.close();
    _server = null;
  }

  Future<void> _shutdown() async {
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
