import 'package:client/features/nearby_transfer/data/discovery/lan_platform_service.dart';

class FakeLanPlatform implements LanPlatform {
  FakeLanPlatform({this.granted = true});

  bool granted;
  int permissionRequests = 0;
  int acquireCalls = 0;
  int releaseCalls = 0;
  bool? keepScreenOn;
  String? systemDeviceName;

  @override
  Future<bool> ensureLocalNetworkPermission() async {
    permissionRequests++;
    return granted;
  }

  @override
  Future<void> acquireMulticastLock() async {
    acquireCalls++;
  }

  @override
  Future<void> releaseMulticastLock() async {
    releaseCalls++;
  }

  @override
  Future<void> setKeepScreenOn(bool on) async {
    keepScreenOn = on;
  }

  @override
  Future<String?> deviceName() async => systemDeviceName;
}
