import 'dart:async';

import '../protocol/lan_protocol.dart';

/// Buffers a single ordered message stream so the engine can await the next
/// ACK/FILE_STATE without losing messages that arrived early.
class LanMessageInbox {
  LanMessageInbox(Stream<LanMessage> messages) {
    _subscription = messages.listen(
      _onMessage,
      onError: _onError,
      onDone: _onDone,
    );
  }

  final List<LanMessage> _queue = [];
  final List<_InboxWaiter> _waiters = [];
  StreamSubscription<LanMessage>? _subscription;
  Object? _error;
  bool _done = false;
  bool _closed = false;

  Future<LanMessage> next({Duration timeout = LanLimits.idleTimeout}) {
    if (_queue.isNotEmpty) {
      return Future<LanMessage>.value(_queue.removeAt(0));
    }
    if (_error != null) {
      return Future<LanMessage>.error(_error!);
    }
    if (_done) {
      return Future<LanMessage>.error(
        LanProtocolException(
          LanErrorCode.timeout,
          'The LAN session closed before the next message.',
        ),
      );
    }

    final waiter = _InboxWaiter();
    _waiters.add(waiter);
    return waiter.completer.future.timeout(
      timeout,
      onTimeout: () {
        _waiters.remove(waiter);
        throw LanProtocolException(
          LanErrorCode.timeout,
          'Timed out waiting for the next LAN message.',
        );
      },
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription?.cancel();
    _subscription = null;
    if (!_done && _waiters.isNotEmpty) {
      _onDone();
    }
  }

  void _onMessage(LanMessage message) {
    if (_closed) return;
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).completer.complete(message);
      return;
    }
    _queue.add(message);
  }

  void _onError(Object error, StackTrace stackTrace) {
    if (_closed) return;
    _error = error;
    for (final waiter in _waiters) {
      waiter.completer.completeError(error, stackTrace);
    }
    _waiters.clear();
  }

  void _onDone() {
    if (_closed) return;
    _done = true;
    final error = LanProtocolException(
      LanErrorCode.timeout,
      'The LAN session closed before the next message.',
    );
    for (final waiter in _waiters) {
      waiter.completer.completeError(error);
    }
    _waiters.clear();
  }
}

class _InboxWaiter {
  final Completer<LanMessage> completer = Completer<LanMessage>();
}
