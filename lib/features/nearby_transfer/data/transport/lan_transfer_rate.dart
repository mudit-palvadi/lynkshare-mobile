/// Smoothed byte-rate and ETA for a running nearby transfer.
class LanTransferRate {
  DateTime? _lastAt;
  int _lastBytes = 0;
  int _bytesPerSecond = 0;

  int get bytesPerSecond => _bytesPerSecond;

  void reset() {
    _lastAt = null;
    _lastBytes = 0;
    _bytesPerSecond = 0;
  }

  /// Samples [bytes] at [now] and returns the smoothed bytes per second.
  ///
  /// Samples closer than 500 ms keep the previous estimate so the UI does not
  /// flicker on every chunk.
  int update({required int bytes, required DateTime now}) {
    final lastAt = _lastAt;
    if (lastAt == null || bytes < _lastBytes) {
      _lastAt = now;
      _lastBytes = bytes;
      _bytesPerSecond = 0;
      return _bytesPerSecond;
    }
    final elapsedMs = now.difference(lastAt).inMilliseconds;
    if (elapsedMs < 500) return _bytesPerSecond;
    final delta = bytes - _lastBytes;
    final instant = (delta * 1000 / elapsedMs).round();
    _bytesPerSecond = _bytesPerSecond == 0
        ? instant
        : ((_bytesPerSecond * 3 + instant) ~/ 4);
    _lastAt = now;
    _lastBytes = bytes;
    return _bytesPerSecond;
  }

  static int etaSeconds({
    required int remainingBytes,
    required int bytesPerSecond,
  }) {
    if (remainingBytes <= 0 || bytesPerSecond <= 0) return 0;
    return (remainingBytes / bytesPerSecond).ceil();
  }
}
