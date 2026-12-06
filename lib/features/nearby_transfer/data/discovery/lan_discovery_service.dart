import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';
import 'lan_discovery.dart';
import 'lan_known_peer_store.dart';
import 'lan_platform_service.dart';
import 'lan_subnet_sweep.dart';

class LanDiscoveryDatagram {
  const LanDiscoveryDatagram({
    required this.address,
    required this.port,
    required this.data,
  });

  final InternetAddress address;
  final int port;
  final Uint8List data;
}

/// The socket boundary, so the discovery policy can be tested without a real
/// network and swapped for a multicast-capable implementation later.
abstract class LanDiscoveryTransport {
  Future<void> bind({required int port});

  Stream<LanDiscoveryDatagram> get datagrams;

  Future<void> send(List<int> data, InternetAddress address, int port);

  Future<void> close();
}

/// UDP broadcast transport on the discovery port.
class UdpLanDiscoveryTransport implements LanDiscoveryTransport {
  RawDatagramSocket? _socket;
  Future<void>? _binding;
  int _bindCount = 0;
  bool _disposed = false;
  final StreamController<LanDiscoveryDatagram> _controller =
      StreamController<LanDiscoveryDatagram>.broadcast();

  @override
  Stream<LanDiscoveryDatagram> get datagrams => _controller.stream;

  @override
  Future<void> bind({required int port}) async {
    if (_disposed) {
      throw StateError('The LAN discovery transport has been disposed.');
    }
    if (_socket != null) {
      _bindCount++;
      return;
    }
    final binding = _binding;
    if (binding != null) {
      await binding;
      _bindCount++;
      return;
    }
    final next = _bind(port);
    _binding = next;
    try {
      await next;
    } finally {
      _binding = null;
    }
  }

  Future<void> _bind(int port) async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
    );
    socket.broadcastEnabled = true;
    _socket = socket;
    _bindCount = 1;
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        _controller.add(
          LanDiscoveryDatagram(
            address: datagram.address,
            port: datagram.port,
            data: datagram.data,
          ),
        );
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_controller.isClosed) {
          _controller.addError(error, stackTrace);
        }
      },
    );
  }

  @override
  Future<void> send(List<int> data, InternetAddress address, int port) async {
    final socket = _socket;
    if (socket == null) {
      throw StateError('LAN discovery transport is not bound.');
    }
    socket.send(data, address, port);
  }

  @override
  Future<void> close() async {
    if (_bindCount > 1) {
      _bindCount--;
      return;
    }
    _bindCount = 0;
    _socket?.close();
    _socket = null;
  }

  /// Closes the shared socket and its stream for good. The provider owns this.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _bindCount = 0;
    _socket?.close();
    _socket = null;
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

/// Announces and scans for Nearby LAN peers over UDP broadcast.
///
/// The scan is staged: broadcast query, then a /24 unicast sweep when the
/// caller waits past [multicastScanDelay]. A multicast-blocked network still
/// gets the sweep, and the UI always keeps the manual address/QR path.
class LanDiscoveryService {
  LanDiscoveryService({
    required this.transport,
    required this.deviceId,
    required this.deviceName,
    required this.dataPort,
    this.discoveryPort = 53317,
    int? bindPort,
    this.announceInterval = const Duration(seconds: 2),
    this.staleAfter = const Duration(seconds: 6),
    this.multicastScanDelay = const Duration(milliseconds: 1200),
    this.caps = const LanCapabilities(),
    LanPlatform? platform,
    this.knownPeers,
    DateTime Function()? now,
    Future<List<InternetAddress>> Function()? localAddresses,
  }) : _now = now ?? DateTime.now,
       _platform = platform ?? LanPlatformService(),
       _localAddresses = localAddresses ?? _systemAddresses,
       _bindPort = bindPort ?? discoveryPort {
    LanCodec.asDeviceId(deviceId, 'deviceId');
    LanCodec.validateDeviceName(deviceName);
    LanCodec.require(
      dataPort >= 1 && dataPort <= 65535,
      'Data port is out of range.',
    );
    LanCodec.require(
      discoveryPort >= 1 && discoveryPort <= 65535,
      'Discovery port is out of range.',
    );
    LanCodec.require(
      _bindPort >= 0 && _bindPort <= 65535,
      'Bind port is out of range.',
    );
    _registry = LanDiscoveryRegistry(now: _now, staleAfter: staleAfter);
    final random = Random.secure();
    _nonce = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
  }

  final LanDiscoveryTransport transport;
  final String deviceId;
  final String deviceName;
  final int dataPort;
  final int discoveryPort;
  final int _bindPort;
  final Duration announceInterval;
  final Duration staleAfter;
  final Duration multicastScanDelay;
  final LanCapabilities caps;

  final DateTime Function() _now;
  final LanPlatform _platform;
  final LanKnownPeerStore? knownPeers;
  final Future<List<InternetAddress>> Function() _localAddresses;
  final StreamController<List<LanDiscoveryPeer>> _changes =
      StreamController<List<LanDiscoveryPeer>>.broadcast();

  late final LanDiscoveryRegistry _registry;
  late final Uint8List _nonce;

  Timer? _announceTimer;
  Timer? _pruneTimer;
  StreamSubscription<LanDiscoveryDatagram>? _subscription;
  Future<void>? _bindFuture;
  Set<String> _localIps = const {};
  bool _advertising = false;
  bool _stopped = false;
  bool _lockAcquired = false;

  bool get isAdvertising => _advertising;

  Stream<List<LanDiscoveryPeer>> get changes => _changes.stream;

  List<LanDiscoveryPeer> get peers => _registry.peers;

  Future<void> startAdvertising() async {
    _ensureNotStopped();
    await _ensureBound();
    _advertising = true;
    await _sendToTargets(_packet(LanDiscoveryType.announce));
    _announceTimer ??= Timer.periodic(announceInterval, (_) {
      unawaited(_sendToTargets(_packet(LanDiscoveryType.announce)));
    });
  }

  Future<void> scan() async {
    _ensureNotStopped();
    await _ensureBound();
    await _probeKnownPeers();
    await _sendToTargets(_packet(LanDiscoveryType.query));
    await Future<void>.delayed(multicastScanDelay);
    if (_stopped) return;

    final locals = await _safeLocalAddresses();
    final seen = <String>{};
    final query = LanDiscoveryCodec.encode(_packet(LanDiscoveryType.query));
    var sent = 0;
    for (final local in locals) {
      for (final address in LanSubnetSweep.addresses(local)) {
        if (_stopped) return;
        if (!seen.add(address.address)) continue;
        await transport.send(query, address, discoveryPort);
        sent++;
        // Android drops a tight 253-packet burst on some Wi-Fi drivers.
        if (sent % 16 == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      }
    }
  }

  Future<void> reannounce() async {
    _ensureNotStopped();
    if (!_advertising) return;
    await _ensureBound();
    await _sendToTargets(_packet(LanDiscoveryType.announce));
  }

  Future<void> _probeKnownPeers() async {
    final store = knownPeers;
    if (store == null) return;
    final query = LanDiscoveryCodec.encode(_packet(LanDiscoveryType.query));
    for (final peer in await store.load()) {
      if (_stopped) return;
      final address = InternetAddress.tryParse(peer.address);
      if (address == null) continue;
      await transport.send(query, address, discoveryPort);
    }
  }

  Future<void> stop() async {
    if (_stopped) return;
    final wasAdvertising = _advertising;
    _announceTimer?.cancel();
    _announceTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;

    if (wasAdvertising) {
      try {
        await _sendToTargets(_packet(LanDiscoveryType.bye));
      } catch (_) {
        // A goodbye is best-effort; the peer also expires on staleness.
      }
    }
    _advertising = false;
    _stopped = true;
    await _subscription?.cancel();
    _subscription = null;
    if (!_changes.isClosed) await _changes.close();
    await transport.close();
    await _releaseLock();
  }

  Future<void> _releaseLock() async {
    if (!_lockAcquired) return;
    _lockAcquired = false;
    try {
      await _platform.releaseMulticastLock();
    } catch (_) {
      // Releasing a lock must not turn a clean stop into a failure.
    }
  }

  Future<void> _sendToTargets(LanDiscoveryPacket packet) async {
    final data = LanDiscoveryCodec.encode(packet);
    for (final target in await _targets()) {
      if (_stopped) return;
      await transport.send(data, target, discoveryPort);
    }
  }

  Future<List<InternetAddress>> _targets() async {
    final targets = <InternetAddress>[LanInterfaces.limitedBroadcast];
    final locals = await _safeLocalAddresses();
    for (final local in locals) {
      final directed = LanInterfaces.directedBroadcast(local);
      if (directed != null) targets.add(directed);
    }
    final seen = <String>{};
    return [
      for (final target in targets)
        if (seen.add(target.address)) target,
    ];
  }

  Future<void> _ensureBound() {
    final existing = _bindFuture;
    if (existing != null) return existing;
    final future = _bind();
    _bindFuture = future;
    return future;
  }

  Future<void> _bind() async {
    await _platform.ensureLocalNetworkPermission();
    await _platform.acquireMulticastLock();
    _lockAcquired = true;
    try {
      await transport.bind(port: _bindPort);
    } catch (_) {
      await _releaseLock();
      rethrow;
    }
    _subscription = transport.datagrams.listen(
      _handleDatagram,
      onError: (Object _, StackTrace _) {
        // A socket read error is transient; the next read can still arrive.
      },
    );
    _pruneTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _registry.prune();
      _emitPeers();
    });
  }

  void _handleDatagram(LanDiscoveryDatagram datagram) {
    unawaited(_processDatagram(datagram));
  }

  Future<void> _processDatagram(LanDiscoveryDatagram datagram) async {
    if (_stopped) return;
    LanDiscoveryPacket packet;
    try {
      packet = LanDiscoveryCodec.decode(datagram.data);
    } on LanProtocolException {
      return;
    }
    // Ignore our own looped-back packets. A cloned install can share our id on
    // another phone, so only a packet from one of our own addresses is self.
    if (packet.id == deviceId &&
        (_localIps.isEmpty || _localIps.contains(datagram.address.address))) {
      return;
    }

    if (packet.type == LanDiscoveryType.query) {
      if (!_advertising) return;
      final announce = LanDiscoveryCodec.encode(
        _packet(LanDiscoveryType.announce),
      );
      await transport.send(announce, datagram.address, datagram.port);
      return;
    }

    _registry.upsert(packet: packet, address: datagram.address);
    final store = knownPeers;
    if (store != null && packet.type == LanDiscoveryType.announce) {
      await store.remember(
        LanDiscoveryPeer(
          id: packet.id,
          name: packet.name,
          port: packet.port,
          address: datagram.address,
          caps: packet.caps,
          lastSeen: _now(),
        ),
      );
    }
    _emitPeers();
  }

  LanDiscoveryPacket _packet(LanDiscoveryType type) => LanDiscoveryPacket(
    type: type,
    id: deviceId,
    name: deviceName,
    port: dataPort,
    caps: caps,
    nonce: _nonce,
    timestamp: _now().millisecondsSinceEpoch,
  );

  void _emitPeers() {
    if (!_changes.isClosed) _changes.add(_registry.peers);
  }

  Future<List<InternetAddress>> _safeLocalAddresses() async {
    try {
      final addresses = await _localAddresses();
      _localIps = {for (final address in addresses) address.address};
      return addresses;
    } catch (_) {
      return const [];
    }
  }

  void _ensureNotStopped() {
    if (_stopped) {
      throw StateError('This LAN discovery service has been stopped.');
    }
  }

  static Future<List<InternetAddress>> _systemAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final filtered = <InternetAddress>[];
    final all = <InternetAddress>[];
    for (final interface in interfaces) {
      all.addAll(interface.addresses);
      if (LanInterfaces.isLikelyLan(interface.name)) {
        filtered.addAll(interface.addresses);
      }
    }
    return filtered.isEmpty ? all : filtered;
  }
}
