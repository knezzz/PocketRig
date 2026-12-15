import 'dart:async';

/// Runs [run] after events, not on each: [delay] after the first one, and never less than [minGap] after the last run began.
/// Events that arrive while a run is waiting join it.
class EventRefetch {
  EventRefetch(this.run, {this.delay = const Duration(milliseconds: 250), this.minGap = const Duration(seconds: 2), DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final void Function() run;
  final Duration delay;
  final Duration minGap;
  final DateTime Function() _now;
  Timer? _timer;
  DateTime? _lastRun;

  /// An event came in.
  void poke() {
    if (_timer != null) return;
    final sinceRun = _lastRun == null ? minGap : _now().difference(_lastRun!);
    final wait = delay > minGap - sinceRun ? delay : minGap - sinceRun;
    _timer = Timer(wait, () {
      _timer = null;
      _lastRun = _now();
      run();
    });
  }

  void dispose() => _timer?.cancel();
}
