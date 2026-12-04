import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';
import 'lan_discovery.dart';
import 'lan_mdns.dart';
import 'lan_platform_service.dart';

class LanMdnsDatagram {
  const LanMdnsDatagram({
    required this.address,
    required this.port,
    required this.data,
  });

  final InternetAddress address;
  final int port;
  final Uint8List data;
}

abstract class LanMdnsTransport {
  Future<void> bind();

  Stream<LanMdnsDatagram> get datagrams;

  Future<void> send(List<int> data);

  Future<void> close();
}

class UdpLanMdnsTransport implements LanMdnsTransport {
  RawDatagramSocket? _socket;
  final StreamController<LanMdnsDatagram> _controller =
      StreamController<LanMdnsDatagram>.broadcast();

  @override
  Stream<LanMdnsDatagram> get datagrams => _controller.stream;

  @override
  Future<void> bind() async {
    if (_socket != null) return;
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      LanMdns.port,
      reuseAddress: true,
    );
    socket.multicastHops = 1;
    socket.multicastLoopback = true;
    socket.joinMulticast(InternetAddress(LanMdns.multicastAddress));
    _socket = socket;
    socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        _controller.add(
          LanMdnsDatagram(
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
  Future<void> send(List<int> data) async {
    final socket = _socket;
    if (socket == null) {
      throw StateError('The mDNS transport is not bound.');
    }
    socket.send(data, InternetAddress(LanMdns.multicastAddress), LanMdns.port);
  }

  @override
  Future<void> close() async {
    _socket?.close();
    _socket = null;
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

/// Advertises `_lynkshare._tcp.local` and resolves peers over mDNS.
class LanMdnsService {
  LanMdnsService({
    required this.transport,
    required this.deviceId,
    required this.deviceName,
    required this.dataPort,
    this.caps = const LanCapabilities(),
    this.ttl = 120,
    this.announceInterval = const Duration(seconds: 60),
    LanPlatform? platform,
    DateTime Function()? now,
    Future<List<InternetAddress>> Function()? localAddresses,
  }) : _now = now ?? DateTime.now,
       _platform = platform ?? LanPlatformService(),
       _localAddresses = localAddresses ?? _systemAddresses {
    LanCodec.asDeviceId(deviceId, 'deviceId');
    LanCodec.validateDeviceName(deviceName);
    LanCodec.require(
      dataPort >= 1 && dataPort <= 65535,
      'Data port is out of range.',
    );
    _cache = LanMdnsPeerCache(selfId: deviceId, now: _now);
  }

  final LanMdnsTransport transport;
  final String deviceId;
  final String deviceName;
  final int dataPort;
  final LanCapabilities caps;
  final int ttl;
  final Duration announceInterval;

  final DateTime Function() _now;
  final LanPlatform _platform;
  final Future<List<InternetAddress>> Function() _localAddresses;
  final StreamController<List<LanMdnsPeer>> _changes =
      StreamController<List<LanMdnsPeer>>.broadcast();

  late final LanMdnsPeerCache _cache;
  Timer? _announceTimer;
  StreamSubscription<LanMdnsDatagram>? _subscription;
  Future<void>? _bindFuture;
  bool _advertising = false;
  bool _stopped = false;
  bool _lockAcquired = false;

  bool get isAdvertising => _advertising;

  Stream<List<LanMdnsPeer>> get changes => _changes.stream;

  List<LanMdnsPeer> get peers => _cache.peers;

  Future<void> startAdvertising() async {
    _ensureNotStopped();
    await _ensureBound();
    _advertising = true;
    await _sendResponse();
    _announceTimer ??= Timer.periodic(announceInterval, (_) {
      unawaited(_sendResponse());
    });
  }

  Future<void> scan() async {
    _ensureNotStopped();
    await _ensureBound();
    await transport.send(LanMdnsResponseBuilder.query());
  }

  Future<void> reannounce() async {
    _ensureNotStopped();
    if (!_advertising) return;
    await _ensureBound();
    await _sendResponse();
  }

  Future<void> stop() async {
    if (_stopped) return;
    final wasAdvertising = _advertising;
    _announceTimer?.cancel();
    _announceTimer = null;
    if (wasAdvertising) {
      try {
        await _sendResponse(goodbye: true);
      } catch (_) {
        // The records also expire by TTL.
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

  Future<void> _sendResponse({bool goodbye = false}) async {
    final addresses = await _safeAddresses();
    final data = goodbye
        ? LanMdnsResponseBuilder.goodbye(
            deviceId: deviceId,
            deviceName: deviceName,
            dataPort: dataPort,
            addresses: addresses,
            caps: caps,
          )
        : LanMdnsResponseBuilder.response(
            deviceId: deviceId,
            deviceName: deviceName,
            dataPort: dataPort,
            addresses: addresses,
            caps: caps,
            ttl: ttl,
          );
    await transport.send(data);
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
      await transport.bind();
    } catch (_) {
      await _releaseLock();
      rethrow;
    }
    _subscription = transport.datagrams.listen(
      _handleDatagram,
      onError: (Object _, StackTrace _) {
        // A multicast read error is transient.
      },
    );
  }

  void _handleDatagram(LanMdnsDatagram datagram) {
    unawaited(_processDatagram(datagram));
  }

  Future<void> _processDatagram(LanMdnsDatagram datagram) async {
    if (_stopped) return;
    LanDnsMessage message;
    try {
      message = LanDnsMessage.decode(datagram.data);
    } on LanProtocolException {
      return;
    }

    if (message.isResponse) {
      _cache.apply(message, sourceAddress: datagram.address);
      _emitPeers();
      return;
    }

    if (!_advertising) return;
    final asksForService = message.questions.any(
      (question) =>
          question.type == LanDnsType.ptr &&
          LanDnsName.normalize(question.name) == LanMdns.service,
    );
    if (!asksForService) return;
    await _sendResponse();
  }

  void _emitPeers() {
    if (!_changes.isClosed) _changes.add(_cache.peers);
  }

  Future<List<InternetAddress>> _safeAddresses() async {
    try {
      return await _localAddresses();
    } catch (_) {
      return const [];
    }
  }

  void _ensureNotStopped() {
    if (_stopped) {
      throw StateError('This mDNS service has been stopped.');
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
