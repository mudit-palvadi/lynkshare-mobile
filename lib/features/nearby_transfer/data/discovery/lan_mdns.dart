import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../protocol/lan_messages.dart';
import '../protocol/lan_protocol.dart';

/// DNS record type numbers used by the LAN discovery records.
class LanDnsType {
  LanDnsType._();

  static const int a = 1;
  static const int ptr = 12;
  static const int txt = 16;
  static const int aaaa = 28;
  static const int srv = 33;
  static const int any = 255;
}

class LanDnsName {
  LanDnsName._();

  static String normalize(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.') ? lower.substring(0, lower.length - 1) : lower;
  }

  static Uint8List encode(String name) {
    final normalized = normalize(name);
    final builder = BytesBuilder(copy: false);
    if (normalized.isEmpty) {
      builder.addByte(0);
      return builder.takeBytes();
    }
    for (final label in normalized.split('.')) {
      final bytes = utf8.encode(label);
      LanCodec.require(
        bytes.isNotEmpty && bytes.length <= 63,
        'DNS label is empty or over 63 bytes.',
      );
      builder.addByte(bytes.length);
      builder.add(bytes);
    }
    builder.addByte(0);
    final result = builder.takeBytes();
    LanCodec.require(result.length <= 255, 'DNS name is over 255 bytes.');
    return result;
  }

  /// Decodes a name and returns it with the offset just past its on-wire form.
  /// Compression pointers are followed with a hard loop guard.
  static (String, int) decode(Uint8List data, int offset) {
    final labels = <String>[];
    var cursor = offset;
    var nextOffset = -1;
    var jumps = 0;

    while (true) {
      LanCodec.require(
        cursor >= 0 && cursor < data.length,
        'DNS name is truncated.',
      );
      final length = data[cursor];
      if (length == 0) {
        cursor++;
        if (nextOffset < 0) nextOffset = cursor;
        break;
      }
      if ((length & 0xc0) == 0xc0) {
        LanCodec.require(
          cursor + 1 < data.length,
          'DNS compression pointer is truncated.',
        );
        final pointer = ((length & 0x3f) << 8) | data[cursor + 1];
        if (nextOffset < 0) nextOffset = cursor + 2;
        cursor = pointer;
        jumps++;
        LanCodec.require(jumps <= 32, 'DNS compression loop.');
        continue;
      }
      LanCodec.require((length & 0xc0) == 0, 'Unsupported DNS label encoding.');
      LanCodec.require(
        cursor + 1 + length <= data.length,
        'DNS label is truncated.',
      );
      try {
        labels.add(
          utf8.decode(
            Uint8List.sublistView(data, cursor + 1, cursor + 1 + length),
          ),
        );
      } on FormatException {
        LanCodec.fail('DNS label is not valid UTF-8.');
      }
      cursor += 1 + length;
    }
    return (normalize(labels.join('.')), nextOffset);
  }
}

class LanDnsQuestion {
  const LanDnsQuestion({
    required this.name,
    this.type = LanDnsType.ptr,
    this.recordClass = 1,
  });

  final String name;
  final int type;
  final int recordClass;

  Uint8List toBytes() {
    final builder = BytesBuilder(copy: false);
    builder.add(LanDnsName.encode(name));
    builder.add(_u16(type));
    builder.add(_u16(recordClass));
    return builder.takeBytes();
  }

  static (LanDnsQuestion, int) decode(Uint8List data, int offset) {
    final (name, afterName) = LanDnsName.decode(data, offset);
    LanCodec.require(
      afterName + 4 <= data.length,
      'DNS question is truncated.',
    );
    final type = _readU16(data, afterName);
    final recordClass = _readU16(data, afterName + 2) & 0x7fff;
    return (
      LanDnsQuestion(name: name, type: type, recordClass: recordClass),
      afterName + 4,
    );
  }
}

class LanDnsRecord {
  LanDnsRecord._({
    required this.name,
    required this.type,
    required this.ttl,
    required this.recordClass,
    this.ptrTarget,
    this.srvTarget,
    this.srvPort,
    this.txtValues = const [],
    this.address,
  });

  final String name;
  final int type;
  final int ttl;
  final int recordClass;
  final String? ptrTarget;
  final String? srvTarget;
  final int? srvPort;
  final List<String> txtValues;
  final InternetAddress? address;

  factory LanDnsRecord.ptr({
    required String name,
    required String target,
    int ttl = 120,
  }) => LanDnsRecord._(
    name: LanDnsName.normalize(name),
    type: LanDnsType.ptr,
    ttl: ttl,
    recordClass: 1,
    ptrTarget: LanDnsName.normalize(target),
  );

  factory LanDnsRecord.srv({
    required String name,
    required String target,
    required int port,
    int ttl = 120,
  }) {
    LanCodec.require(port >= 1 && port <= 65535, 'SRV port is out of range.');
    return LanDnsRecord._(
      name: LanDnsName.normalize(name),
      type: LanDnsType.srv,
      ttl: ttl,
      recordClass: 1,
      srvTarget: LanDnsName.normalize(target),
      srvPort: port,
    );
  }

  factory LanDnsRecord.txt({
    required String name,
    required List<String> values,
    int ttl = 120,
  }) {
    for (final value in values) {
      LanCodec.require(
        utf8.encode(value).length <= 255,
        'A TXT value is over 255 bytes.',
      );
    }
    return LanDnsRecord._(
      name: LanDnsName.normalize(name),
      type: LanDnsType.txt,
      ttl: ttl,
      recordClass: 1,
      txtValues: List<String>.unmodifiable(values),
    );
  }

  factory LanDnsRecord.a({
    required String name,
    required InternetAddress address,
    int ttl = 120,
  }) {
    LanCodec.require(
      address.type == InternetAddressType.IPv4,
      'An A record needs an IPv4 address.',
    );
    return LanDnsRecord._(
      name: LanDnsName.normalize(name),
      type: LanDnsType.a,
      ttl: ttl,
      recordClass: 1,
      address: address,
    );
  }

  Uint8List toBytes() {
    final rdata = _rdataBytes();
    LanCodec.require(rdata.length <= 65535, 'DNS RDATA is too large.');
    final builder = BytesBuilder(copy: false);
    builder.add(LanDnsName.encode(name));
    builder.add(_u16(type));
    builder.add(_u16(recordClass));
    builder.add(_u32(ttl));
    builder.add(_u16(rdata.length));
    builder.add(rdata);
    return builder.takeBytes();
  }

  Uint8List _rdataBytes() {
    switch (type) {
      case LanDnsType.ptr:
        return LanDnsName.encode(ptrTarget!);
      case LanDnsType.srv:
        final builder = BytesBuilder(copy: false);
        builder.add(_u16(0));
        builder.add(_u16(0));
        builder.add(_u16(srvPort!));
        builder.add(LanDnsName.encode(srvTarget!));
        return builder.takeBytes();
      case LanDnsType.txt:
        final builder = BytesBuilder(copy: false);
        for (final value in txtValues) {
          final bytes = utf8.encode(value);
          builder.addByte(bytes.length);
          builder.add(bytes);
        }
        return builder.takeBytes();
      case LanDnsType.a:
        return Uint8List.fromList(address!.rawAddress);
      default:
        LanCodec.fail('Unsupported DNS record type $type.');
    }
  }

  static (LanDnsRecord, int) decode(Uint8List data, int offset) {
    final (name, afterName) = LanDnsName.decode(data, offset);
    LanCodec.require(
      afterName + 10 <= data.length,
      'DNS record header is truncated.',
    );
    final type = _readU16(data, afterName);
    final recordClass = _readU16(data, afterName + 2) & 0x7fff;
    final ttl = _readU32(data, afterName + 4);
    final length = _readU16(data, afterName + 8);
    final rdataStart = afterName + 10;
    final rdataEnd = rdataStart + length;
    LanCodec.require(rdataEnd <= data.length, 'DNS record RDATA is truncated.');

    switch (type) {
      case LanDnsType.ptr:
        final (target, next) = LanDnsName.decode(data, rdataStart);
        LanCodec.require(next == rdataEnd, 'DNS PTR RDATA has trailing bytes.');
        return (
          LanDnsRecord.ptr(name: name, target: target, ttl: ttl),
          rdataEnd,
        );
      case LanDnsType.srv:
        LanCodec.require(length >= 7, 'DNS SRV RDATA is too short.');
        final port = _readU16(data, rdataStart + 4);
        final (target, next) = LanDnsName.decode(data, rdataStart + 6);
        LanCodec.require(next == rdataEnd, 'DNS SRV RDATA has trailing bytes.');
        return (
          LanDnsRecord.srv(name: name, target: target, port: port, ttl: ttl),
          rdataEnd,
        );
      case LanDnsType.txt:
        final values = <String>[];
        var cursor = rdataStart;
        while (cursor < rdataEnd) {
          final valueLength = data[cursor];
          cursor++;
          LanCodec.require(
            cursor + valueLength <= rdataEnd,
            'DNS TXT value is truncated.',
          );
          try {
            values.add(
              utf8.decode(
                Uint8List.sublistView(data, cursor, cursor + valueLength),
              ),
            );
          } on FormatException {
            LanCodec.fail('DNS TXT value is not valid UTF-8.');
          }
          cursor += valueLength;
        }
        return (
          LanDnsRecord.txt(name: name, values: values, ttl: ttl),
          rdataEnd,
        );
      case LanDnsType.a:
        LanCodec.require(length == 4, 'DNS A RDATA must be 4 bytes.');
        return (
          LanDnsRecord.a(
            name: name,
            address: InternetAddress.fromRawAddress(
              Uint8List.sublistView(data, rdataStart, rdataEnd),
              type: InternetAddressType.IPv4,
            ),
            ttl: ttl,
          ),
          rdataEnd,
        );
      case LanDnsType.aaaa:
        LanCodec.require(length == 16, 'DNS AAAA RDATA must be 16 bytes.');
        return (
          LanDnsRecord._(
            name: name,
            type: LanDnsType.aaaa,
            ttl: ttl,
            recordClass: recordClass,
            address: InternetAddress.fromRawAddress(
              Uint8List.sublistView(data, rdataStart, rdataEnd),
              type: InternetAddressType.IPv6,
            ),
          ),
          rdataEnd,
        );
      default:
        return (
          LanDnsRecord._(
            name: name,
            type: type,
            ttl: ttl,
            recordClass: recordClass,
          ),
          rdataEnd,
        );
    }
  }
}

class LanDnsMessage {
  LanDnsMessage({
    this.id = 0,
    required this.flags,
    List<LanDnsQuestion> questions = const [],
    List<LanDnsRecord> answers = const [],
    List<LanDnsRecord> authorities = const [],
    List<LanDnsRecord> additionals = const [],
  }) : questions = List<LanDnsQuestion>.unmodifiable(questions),
       answers = List<LanDnsRecord>.unmodifiable(answers),
       authorities = List<LanDnsRecord>.unmodifiable(authorities),
       additionals = List<LanDnsRecord>.unmodifiable(additionals);

  final int id;
  final int flags;
  final List<LanDnsQuestion> questions;
  final List<LanDnsRecord> answers;
  final List<LanDnsRecord> authorities;
  final List<LanDnsRecord> additionals;

  bool get isResponse => (flags & 0x8000) != 0;

  List<LanDnsRecord> get allRecords => [
    ...answers,
    ...authorities,
    ...additionals,
  ];

  factory LanDnsMessage.query({
    required String name,
    int type = LanDnsType.ptr,
  }) => LanDnsMessage(
    flags: 0,
    questions: [LanDnsQuestion(name: name, type: type)],
  );

  factory LanDnsMessage.response({required List<LanDnsRecord> answers}) =>
      LanDnsMessage(flags: 0x8400, answers: answers);

  Uint8List encode() {
    final builder = BytesBuilder(copy: false);
    builder.add(_u16(id));
    builder.add(_u16(flags));
    builder.add(_u16(questions.length));
    builder.add(_u16(answers.length));
    builder.add(_u16(authorities.length));
    builder.add(_u16(additionals.length));
    for (final question in questions) {
      builder.add(question.toBytes());
    }
    for (final record in answers) {
      builder.add(record.toBytes());
    }
    for (final record in authorities) {
      builder.add(record.toBytes());
    }
    for (final record in additionals) {
      builder.add(record.toBytes());
    }
    return builder.takeBytes();
  }

  static LanDnsMessage decode(Uint8List data) {
    LanCodec.require(
      data.length >= 12,
      'DNS message is shorter than 12 bytes.',
    );
    final id = _readU16(data, 0);
    final flags = _readU16(data, 2);
    final questionCount = _readU16(data, 4);
    final answerCount = _readU16(data, 6);
    final authorityCount = _readU16(data, 8);
    final additionalCount = _readU16(data, 10);
    var offset = 12;

    final questions = <LanDnsQuestion>[];
    for (var i = 0; i < questionCount; i++) {
      final (question, next) = LanDnsQuestion.decode(data, offset);
      questions.add(question);
      offset = next;
    }
    final answers = <LanDnsRecord>[];
    for (var i = 0; i < answerCount; i++) {
      final (record, next) = LanDnsRecord.decode(data, offset);
      answers.add(record);
      offset = next;
    }
    final authorities = <LanDnsRecord>[];
    for (var i = 0; i < authorityCount; i++) {
      final (record, next) = LanDnsRecord.decode(data, offset);
      authorities.add(record);
      offset = next;
    }
    final additionals = <LanDnsRecord>[];
    for (var i = 0; i < additionalCount; i++) {
      final (record, next) = LanDnsRecord.decode(data, offset);
      additionals.add(record);
      offset = next;
    }
    LanCodec.require(offset == data.length, 'DNS message has trailing bytes.');
    return LanDnsMessage(
      id: id,
      flags: flags,
      questions: questions,
      answers: answers,
      authorities: authorities,
      additionals: additionals,
    );
  }
}

/// The fixed DNS-SD identity used by Nearby LAN.
class LanMdns {
  LanMdns._();

  static const String service = '_lynkshare._tcp.local';
  static const String multicastAddress = '224.0.0.251';
  static const int port = 5353;

  static String instance(String deviceId) => 'lynk-$deviceId.$service';

  static String host(String deviceId) => 'lynk-$deviceId.local';
}

class LanMdnsTxt {
  LanMdnsTxt._();

  static List<String> encode(Map<String, String> values) => [
    for (final entry in values.entries) '${entry.key}=${entry.value}',
  ];

  static Map<String, String> decode(Iterable<String> values) {
    final result = <String, String>{};
    for (final value in values) {
      final separator = value.indexOf('=');
      if (separator <= 0) continue;
      result[value.substring(0, separator)] = value.substring(separator + 1);
    }
    return result;
  }
}

class LanMdnsPeer {
  const LanMdnsPeer({
    required this.id,
    required this.name,
    required this.port,
    required this.address,
    required this.caps,
    required this.lastSeen,
  });

  final String id;
  final String name;
  final int port;
  final InternetAddress address;
  final LanCapabilities caps;
  final DateTime lastSeen;
}

class LanMdnsPeerCache {
  LanMdnsPeerCache({required this.selfId, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final String selfId;
  final DateTime Function() _now;

  final Map<String, _Expiring<String>> _ptrs = {};
  final Map<String, _Expiring<_SrvEntry>> _srvs = {};
  final Map<String, _Expiring<Map<String, String>>> _txts = {};
  final Map<String, _Expiring<InternetAddress>> _addresses = {};

  void apply(LanDnsMessage message, {InternetAddress? sourceAddress}) {
    final now = _now();
    for (final record in message.allRecords) {
      final name = LanDnsName.normalize(record.name);
      if (record.ttl == 0) {
        _remove(name, record);
        continue;
      }
      final expiry = now.add(Duration(seconds: record.ttl));
      switch (record.type) {
        case LanDnsType.ptr:
          final target = record.ptrTarget;
          if (target != null && name == LanMdns.service) {
            _ptrs[target] = _Expiring(target, expiry);
          }
        case LanDnsType.srv:
          final target = record.srvTarget;
          final port = record.srvPort;
          if (target != null && port != null) {
            _srvs[name] = _Expiring(_SrvEntry(target, port), expiry);
          }
        case LanDnsType.txt:
          _txts[name] = _Expiring(LanMdnsTxt.decode(record.txtValues), expiry);
        case LanDnsType.a:
          final address = record.address;
          if (address != null && address.type == InternetAddressType.IPv4) {
            _addresses[name] = _Expiring(address, expiry);
          }
        default:
          break;
      }
    }
    _prune(now);
    lastSourceAddress = sourceAddress ?? lastSourceAddress;
  }

  InternetAddress? lastSourceAddress;

  List<LanMdnsPeer> get peers {
    _prune(_now());
    final now = _now();
    final result = <String, LanMdnsPeer>{};
    for (final entry in _ptrs.entries) {
      final instance = entry.key;
      final srv = _srvs[instance];
      final txt = _txts[instance];
      if (srv == null || txt == null) continue;
      final address =
          _addresses[srv.value.target]?.value ??
          (lastSourceAddress?.type == InternetAddressType.IPv4
              ? lastSourceAddress
              : null);
      if (address == null) continue;
      final id = txt.value['id'];
      if (id == null || id == selfId) continue;
      final nameRaw = txt.value['name'] ?? id;
      final name = _safeName(nameRaw) ? nameRaw : id;
      final caps = _caps(txt.value['caps']);
      result[id] = LanMdnsPeer(
        id: id,
        name: name,
        port: srv.value.port,
        address: address,
        caps: caps,
        lastSeen: now,
      );
    }
    final peers = result.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return List<LanMdnsPeer>.unmodifiable(peers);
  }

  void _remove(String name, LanDnsRecord record) {
    switch (record.type) {
      case LanDnsType.ptr:
        final target = record.ptrTarget;
        if (target != null) _ptrs.remove(target);
      case LanDnsType.srv:
        _srvs.remove(name);
      case LanDnsType.txt:
        _txts.remove(name);
      case LanDnsType.a:
        _addresses.remove(name);
      default:
        break;
    }
  }

  void _prune(DateTime now) {
    _ptrs.removeWhere((_, entry) => !entry.expiry.isAfter(now));
    _srvs.removeWhere((_, entry) => !entry.expiry.isAfter(now));
    _txts.removeWhere((_, entry) => !entry.expiry.isAfter(now));
    _addresses.removeWhere((_, entry) => !entry.expiry.isAfter(now));
  }

  static bool _safeName(String value) {
    try {
      LanCodec.validateDeviceName(value);
      return true;
    } on LanProtocolException {
      return false;
    }
  }

  static LanCapabilities _caps(String? raw) {
    if (raw == null) return const LanCapabilities();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return LanCapabilities.fromJson(
          decoded.map((key, value) => MapEntry(key.toString(), value)),
        );
      }
    } catch (_) {
      // A malformed TXT capability falls back to the protocol defaults.
    }
    return const LanCapabilities();
  }
}

class LanMdnsResponseBuilder {
  LanMdnsResponseBuilder._();

  static Uint8List query() =>
      LanDnsMessage.query(name: LanMdns.service).encode();

  static Uint8List response({
    required String deviceId,
    required String deviceName,
    required int dataPort,
    required List<InternetAddress> addresses,
    required LanCapabilities caps,
    int ttl = 120,
  }) => _message(
    deviceId: deviceId,
    deviceName: deviceName,
    dataPort: dataPort,
    addresses: addresses,
    caps: caps,
    ttl: ttl,
  ).encode();

  static Uint8List goodbye({
    required String deviceId,
    required String deviceName,
    required int dataPort,
    required List<InternetAddress> addresses,
    required LanCapabilities caps,
  }) => _message(
    deviceId: deviceId,
    deviceName: deviceName,
    dataPort: dataPort,
    addresses: addresses,
    caps: caps,
    ttl: 0,
  ).encode();

  static LanDnsMessage _message({
    required String deviceId,
    required String deviceName,
    required int dataPort,
    required List<InternetAddress> addresses,
    required LanCapabilities caps,
    required int ttl,
  }) {
    LanCodec.asDeviceId(deviceId, 'deviceId');
    LanCodec.validateDeviceName(deviceName);
    LanCodec.require(
      dataPort >= 1 && dataPort <= 65535,
      'Data port is out of range.',
    );
    final instance = LanMdns.instance(deviceId);
    final host = LanMdns.host(deviceId);
    final txt = LanMdnsTxt.encode({
      'v': '${LanLimits.protocolVersion}',
      'id': deviceId,
      'name': deviceName,
      'caps': jsonEncode(caps.toJson()),
    });
    final records = <LanDnsRecord>[
      LanDnsRecord.ptr(name: LanMdns.service, target: instance, ttl: ttl),
      LanDnsRecord.srv(name: instance, target: host, port: dataPort, ttl: ttl),
      LanDnsRecord.txt(name: instance, values: txt, ttl: ttl),
      for (final address in addresses)
        if (address.type == InternetAddressType.IPv4)
          LanDnsRecord.a(name: host, address: address, ttl: ttl),
    ];
    return LanDnsMessage.response(answers: records);
  }
}

class _SrvEntry {
  const _SrvEntry(this.target, this.port);

  final String target;
  final int port;
}

class _Expiring<T> {
  const _Expiring(this.value, this.expiry);

  final T value;
  final DateTime expiry;
}

Uint8List _u16(int value) =>
    Uint8List.fromList([(value >> 8) & 0xff, value & 0xff]);

Uint8List _u32(int value) => Uint8List.fromList([
  (value >> 24) & 0xff,
  (value >> 16) & 0xff,
  (value >> 8) & 0xff,
  value & 0xff,
]);

int _readU16(Uint8List bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

int _readU32(Uint8List bytes, int offset) =>
    (bytes[offset] << 24) |
    (bytes[offset + 1] << 16) |
    (bytes[offset + 2] << 8) |
    bytes[offset + 3];
