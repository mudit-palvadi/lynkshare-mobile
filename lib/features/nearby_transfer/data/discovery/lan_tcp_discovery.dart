import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../protocol/lan_protocol.dart';
import 'lan_subnet_sweep.dart';

/// Public metadata returned by a TCP discovery probe. It is never trust.
class LanTcpDiscoveryPeer {
  const LanTcpDiscoveryPeer({
    required this.id,
    required this.name,
    required this.port,
    required this.address,
  });

  final String id;
  final String name;
  final int port;
  final String address;
}

/// Answers a one-line TCP discovery request while the receiver is waiting.
///
/// UDP broadcast and multicast are blocked on some hotspots. TCP to the
/// receiver's data port already works there, so this gives discovery a second
/// transport without weakening the authenticated handshake.
class LanTcpDiscoveryServer {
  LanTcpDiscoveryServer._(
    this._server,
    this.deviceId,
    this.deviceName,
    this.dataPort,
  );

  // 53317 is LocalSend's TCP port; 53318 is the receiver data port.
  static const int port = 53319;
  static const String request = 'LYNKDISC1';

  final ServerSocket _server;
  final String deviceId;
  final String deviceName;
  final int dataPort;
  StreamSubscription<Socket>? _subscription;

  static Future<LanTcpDiscoveryServer?> start({
    required String deviceId,
    required String deviceName,
    required int dataPort,
    int port = port,
  }) async {
    if (!Platform.isAndroid) return null;
    LanCodec.asDeviceId(deviceId, 'deviceId');
    LanCodec.validateDeviceName(deviceName);
    LanCodec.require(
      dataPort >= 1 && dataPort <= 65535,
      'Data port is out of range.',
    );
    try {
      final server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
      final discovery = LanTcpDiscoveryServer._(
        server,
        deviceId,
        deviceName,
        dataPort,
      );
      discovery._subscription = server.listen(discovery._onSocket);
      return discovery;
    } on SocketException {
      return null;
    }
  }

  void _onSocket(Socket socket) {
    unawaited(_handle(socket));
  }

  Future<void> _handle(Socket socket) async {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      final line = await socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(milliseconds: 500));
      if (line.trim() != request) return;
      socket.write(
        '${jsonEncode({'v': 1, 'id': deviceId, 'n': deviceName, 'p': dataPort})}\n',
      );
      await socket.flush();
    } catch (_) {
      // A malformed or abandoned probe must not affect receiving.
    } finally {
      socket.destroy();
    }
  }

  Future<void> close() async {
    await _subscription?.cancel();
    _subscription = null;
    await _server.close();
  }
}

/// Scans the local /24 over TCP for receivers that cannot be reached over UDP.
class LanTcpDiscoveryProbe {
  LanTcpDiscoveryProbe({
    this.port = LanTcpDiscoveryServer.port,
    this.connectTimeout = const Duration(milliseconds: 120),
    this.responseTimeout = const Duration(milliseconds: 400),
    this.concurrency = 16,
  });

  final int port;
  final Duration connectTimeout;
  final Duration responseTimeout;
  final int concurrency;

  Future<List<LanTcpDiscoveryPeer>> probe({
    required List<String> localAddresses,
  }) async {
    if (!Platform.isAndroid) return const [];
    final locals = <InternetAddress>[];
    for (final value in localAddresses) {
      final address = InternetAddress.tryParse(value);
      if (address != null && address.type == InternetAddressType.IPv4) {
        locals.add(address);
      }
    }
    if (locals.isEmpty) return const [];

    final seen = <String>{for (final address in locals) address.address};
    final targets = <InternetAddress>[];
    for (final local in locals) {
      for (final address in LanSubnetSweep.addresses(local)) {
        if (seen.add(address.address)) targets.add(address);
      }
    }
    if (targets.isEmpty) return const [];

    final peers = <LanTcpDiscoveryPeer>[];
    var next = 0;

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= targets.length) return;
        final address = targets[index];
        Socket? socket;
        try {
          socket = await Socket.connect(address, port, timeout: connectTimeout);
          socket.setOption(SocketOption.tcpNoDelay, true);
          socket.write('${LanTcpDiscoveryServer.request}\n');
          await socket.flush();
          final line = await socket
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(responseTimeout);
          final decoded = jsonDecode(line);
          if (decoded is! Map) continue;
          if (decoded['v'] != 1) continue;
          final id = decoded['id'];
          final name = decoded['n'];
          final dataPort = decoded['p'];
          if (id is! String || name is! String || dataPort is! int) continue;
          LanCodec.asDeviceId(id, 'id');
          LanCodec.validateDeviceName(name);
          if (dataPort < 1 || dataPort > 65535) continue;
          peers.add(
            LanTcpDiscoveryPeer(
              id: id,
              name: name,
              port: dataPort,
              address: address.address,
            ),
          );
        } catch (_) {
          // Most hosts refuse or time out; that is expected on a /24 sweep.
        } finally {
          socket?.destroy();
        }
      }
    }

    await Future.wait([
      for (var index = 0; index < concurrency; index++) worker(),
    ]);
    return peers;
  }
}
