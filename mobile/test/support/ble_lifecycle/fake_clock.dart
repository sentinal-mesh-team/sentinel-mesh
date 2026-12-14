import 'dart:async';

import 'package:mobile/core/network_client.dart';

final class _PendingTimer {
  _PendingTimer(this.due, this.period, this.callback);

  DateTime due;
  final Duration? period;
  final void Function() callback;
  bool cancelled = false;
}

final class _FakeTimer implements Timer {
  _FakeTimer(this.pending);

  final _PendingTimer pending;

  @override
  bool get isActive => !pending.cancelled;

  @override
  int get tick => 0;

  @override
  void cancel() => pending.cancelled = true;
}

/// Fully controllable time: the lifecycle budgets fire only when the test
/// advances the clock, so no test waits real seconds.
final class FakeClock implements NetworkClock {
  FakeClock({DateTime? now}) : _now = now ?? DateTime.utc(2026);

  final List<_PendingTimer> _timers = <_PendingTimer>[];
  DateTime _now;

  @override
  DateTime now() => _now;

  @override
  Timer timer(Duration duration, void Function() callback) {
    final pending = _PendingTimer(_now.add(duration), null, callback);
    _timers.add(pending);
    return _FakeTimer(pending);
  }

  @override
  Timer periodic(Duration duration, void Function() callback) {
    final pending = _PendingTimer(_now.add(duration), duration, callback);
    _timers.add(pending);
    return _FakeTimer(pending);
  }

  /// Advances to `now + duration` and fires every timer scheduled up to that
  /// moment, in due-time order. A periodic timer keeps the same pending slot
  /// (its due moves forward), so cancelling the returned handle after the
  /// first tick really stops the following ticks. Timers scheduled by fired
  /// callbacks are picked up by the same loop.
  void elapse(Duration duration) {
    final target = _now.add(duration);
    while (true) {
      _PendingTimer? next;
      for (final pending in _timers) {
        if (pending.cancelled || pending.due.isAfter(target)) continue;
        if (next == null ||
            pending.due.isBefore(next.due) ||
            (pending.due == next.due &&
                _timers.indexOf(pending) < _timers.indexOf(next))) {
          next = pending;
        }
      }
      if (next == null) break;
      final callback = next.callback;
      final period = next.period;
      _now = next.due;
      if (period != null) {
        // Keep the same slot so cancel() always reaches this timer.
        next.due = next.due.add(period);
        callback();
        continue;
      }
      _timers.remove(next);
      callback();
    }
    _now = target;
    _timers.removeWhere((timer) => timer.cancelled);
  }

  bool get hasPendingTimers => _timers.any((timer) => !timer.cancelled);
}
