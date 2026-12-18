/// The one order of every list of projects, rigs and agents: the person's pins first (in the order they pinned them), then the
/// main agent, then A to Z by name. A status (needs you, working, idle) shows on the row and never in its position, so a list
/// holds still unless the person moves something.
List<T> stableOrder<T>(Iterable<T> items, {required String Function(T) name, int? Function(T)? pinned, bool Function(T)? main}) {
  final list = items.toList();
  list.sort((a, b) {
    final ma = main?.call(a) ?? false, mb = main?.call(b) ?? false;
    final pa = pinned?.call(a), pb = pinned?.call(b);
    // Pins first (in pin order), then the main agent, then the rest by name.
    if (pa != null || pb != null) {
      if (pa == null) return 1;
      if (pb == null) return -1;
      if (pa != pb) return pa.compareTo(pb);
    }
    if (ma != mb) return ma ? -1 : 1;
    final byName = name(a).toLowerCase().compareTo(name(b).toLowerCase());
    return byName != 0 ? byName : name(a).compareTo(name(b));
  });
  return list;
}

/// [next] plus the items of [previous] that [next] lacks for the first time: a rig or seat the daemon omitted from one reply is
/// still listed; only a second miss in a row drops it. [misses] is the memory between polls. (A stopped one is still in the reply, so it is not "missing".)
List<T> holdMissing<T>(List<T> previous, List<T> next, String Function(T) key, Map<String, int> misses) {
  final nextKeys = {for (final i in next) key(i)};
  misses.removeWhere((k, _) => nextKeys.contains(k));
  final kept = <T>[];
  for (final i in previous) {
    final k = key(i);
    if (nextKeys.contains(k)) continue;
    final n = (misses[k] ?? 0) + 1;
    misses[k] = n;
    if (n < 2) kept.add(i);
  }
  misses.removeWhere((k, _) => !previous.any((i) => key(i) == k) && !nextKeys.contains(k));
  return [...next, ...kept];
}

/// Rig cards whose '+N stopped' line is open, by rig key: remembered for the session.
final Set<String> homeIdleOpen = {};
