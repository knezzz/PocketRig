import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:loggy/loggy.dart';

import '../api/openrig_client.dart';
import '../models.dart';
import 'usage_rings.dart';

/// One provider's allowance on one computer: whose it is and its 5-hour and weekly windows.
///
/// The email stays in memory: it never goes into widget storage ([usageRingsJson] knows nothing of this), logs or prints.
class AccountReading {
  AccountReading({required this.provider, this.email, this.key, required this.windows, this.offline = false});
  final String provider;
  final String? email;

  /// Says two computers are on one account; null when it can't be told, so the reading is never grouped.
  final String? key;
  final List<UsageReading> windows;

  /// Its computer did not answer: the name is the last one heard, and any numbers are another computer's.
  final bool offline;

  AccountReading withWindows(List<UsageReading> windows, {bool? offline}) =>
      AccountReading(provider: provider, email: email, key: key, windows: windows, offline: offline ?? this.offline);
}

const _windowByMins = {300: 'five_hour', 10080: 'weekly'};

List<UsageReading> _windows(Object? rows) => [
      for (final w in rows is List ? rows.whereType<Map>() : const <Map>[])
        if (_windowByMins[w['durationMins']] case final name?)
          if (w['usedPercent'] case final num used)
            if (DateTime.tryParse('${w['resetsAt']}') case final resets?)
              if (DateTime.tryParse('${w['observedAt']}') case final seen?)
                UsageReading(window: name, windowSeconds: usageWindowSeconds[name]!, usedPercent: used.round(), resetsAt: resets, asOf: seen),
    ]..sort((a, b) => a.windowSeconds.compareTo(b.windowSeconds));

String? _text(Object? v) => v is String && v.isNotEmpty ? v : null;

/// Claude: organisation and email. Codex: account (else workspace) id, limit bucket and email.
String? _key(String provider, Map identity) {
  final email = _text(identity['email']);
  final id = provider == 'claude' ? _text(identity['orgId']) : _text(identity['accountId']) ?? _text(identity['workspaceId']);
  if (email == null || id == null) return null;
  return [provider, id, if (provider == 'codex') '${identity['limitId']}', email].join('|');
}

/// One computer's `/api/provider/status`. `usage[]` (the setting on) names the account of the current login; a provider
/// without one, an older daemon and the setting off keep today's `hostUsage` numbers with no name.
List<AccountReading> accountReadings(Host host, Map<String, Object?> status) {
  final plain = UsageRing.from([
    (host, [
      for (final j in status['hostUsage'] is List ? (status['hostUsage'] as List).whereType<Map>() : const <Map>[])
        if ((j['host'] ?? 'local') == 'local') HostUsage.fromJson(j.cast<String, Object?>()),
    ])
  ]);
  final out = {for (final r in plain) r.provider: AccountReading(provider: r.provider, windows: r.windows)};
  final usage = status['usage'] is List ? (status['usage'] as List).whereType<Map>() : const <Map>[];
  // Only the current login's rows (not an earlier account, a failed sign-in or a token probe). One bucket per provider:
  // Codex's own when it reports several.
  final current = [
    for (final row in usage)
      if (row['latestFromSource'] == true && row['identity'] is Map && (row['source'] as Map?)?['kind'] != 'claude_token_probe') row,
  ]..sort((a, b) => ((a['identity'] as Map)['limitId'] == 'codex' ? 0 : 1) - ((b['identity'] as Map)['limitId'] == 'codex' ? 0 : 1));
  final named = <String>{};
  for (final row in current) {
    final provider = _text(row['provider']);
    if (provider == null || !named.add(provider)) continue;
    final identity = row['identity'] as Map;
    final windows = _windows(row['windows']);
    if (windows.isEmpty && !out.containsKey(provider) && _text(identity['email']) == null) continue;
    out[provider] = AccountReading(
      provider: provider,
      email: _text(identity['email']),
      key: _key(provider, identity),
      windows: windows.isEmpty ? out[provider]?.windows ?? const [] : windows,
    );
  }
  return out.values.toList()..sort((a, b) => a.provider.compareTo(b.provider));
}

/// Whether two readings can be of one allowance: a window both have resets within two minutes.
bool _sameResets(AccountReading a, AccountReading b) => a.windows.every((w) => b.windows
    .where((o) => o.window == w.window)
    .every((o) => o.resetsAt.difference(w.resetsAt).abs() <= const Duration(minutes: 2)));

/// Every computer keeps its own entry; those on one account show the same numbers, the freshest reading of each window.
Map<String, List<AccountReading>> shareAccounts(Map<String, List<AccountReading>> byComputer) {
  final groups = <List<AccountReading>>[];
  final groupOf = <AccountReading, List<AccountReading>>{};
  for (final r in byComputer.values.expand((l) => l)) {
    if (r.key == null) continue;
    var group = groups.where((g) => g.first.key == r.key && g.every((o) => _sameResets(r, o))).firstOrNull;
    if (group == null) groups.add(group = []);
    group.add(r);
    groupOf[r] = group;
  }
  List<UsageReading> freshest(List<AccountReading> group) {
    final best = <String, UsageReading>{};
    for (final w in group.expand((r) => r.windows)) {
      if (best[w.window] == null || w.asOf.isAfter(best[w.window]!.asOf)) best[w.window] = w;
    }
    return best.values.toList()..sort((a, b) => a.windowSeconds.compareTo(b.windowSeconds));
  }

  return {
    for (final e in byComputer.entries)
      e.key: [for (final r in e.value) groupOf[r] == null ? r : r.withWindows(freshest(groupOf[r]!))],
  };
}

/// The latest accounts by app host id, for the screens. Nothing is read unless a screen is [watch]ing.
class AccountsNow extends ValueNotifier<Map<String, List<AccountReading>>> {
  AccountsNow() : super(const {});

  final _own = <String, List<AccountReading>>{};
  final _inFlight = <String, Future<void>>{};
  Set<String> _hosts = const {};
  final _watching = <List<Host> Function()>[];
  Timer? _timer;
  static const every = Duration(minutes: 5);

  /// A screen that shows account usage calls this when it comes into view, and the returned function when it leaves.
  /// It reads once now, then every [every] while such a screen is up and the app is in front.
  VoidCallback watch(List<Host> Function() hosts) {
    _watching.add(hosts);
    // After the caller's frame: the first publish must not land inside its build.
    scheduleMicrotask(() {
      if (_watching.contains(hosts)) fetch(hosts());
    });
    _timer ??= Timer.periodic(every, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) fetch(_watching.last());
    });
    return () {
      _watching.remove(hosts);
      if (_watching.isEmpty) {
        _timer?.cancel();
        _timer = null;
      }
    };
  }

  /// Shows what each computer already has, then has its daemon read the accounts again (Claude about 10 s, Codex up to
  /// 35 s) and shows that. Nothing waits on it; each computer is best effort.
  Future<void> fetch(List<Host> hosts) {
    _hosts = {for (final h in hosts) h.id};
    _own.removeWhere((id, _) => !_hosts.contains(id));
    _publish();
    return Future.wait([
      // A block body: returning the removed future would make the read wait for itself.
      for (final h in hosts) _inFlight[h.id] ??= _read(h).whenComplete(() { _inFlight.remove(h.id); }),
    ]);
  }

  Future<void> _read(Host host) async {
    final client = OpenRigClient.create(host);
    try {
      final status = await client.providerStatus();
      _put(host, accountReadings(host, status));
      // No usage[]: the setting is off or the daemon is older, so there is nothing to ask it to read.
      if (status['usage'] is! List) return;
      await Future.wait([for (final p in const ['claude', 'codex']) client.refreshUsage(p).catchError((Object _) {})]);
      _put(host, accountReadings(host, await client.providerStatus()));
    } catch (e) {
      // Its names stay, in memory only; its numbers go (an online computer on the same account still gives them).
      _put(host, [for (final r in _own[host.id] ?? const <AccountReading>[]) r.withWindows(const [], offline: true)]);
      // The type only: the response holds the email, so nothing derived from it goes to a log.
      logWarning('accounts: ${host.name}: ${e.runtimeType}');
    } finally {
      client.close();
    }
  }

  void _put(Host host, List<AccountReading> readings) {
    if (!_hosts.contains(host.id)) return;
    _own[host.id] = readings;
    _publish();
  }

  void _publish() => value = shareAccounts(_own);

  @visibleForTesting
  void reset() {
    _timer?.cancel();
    _timer = null;
    _watching.clear();
    _own.clear();
    _inFlight.clear();
    _hosts = const {};
    value = const {};
  }
}

final accountsNow = AccountsNow();
