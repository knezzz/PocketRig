import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import '../data/host_store.dart' show isDesktop;

import 'page_column.dart';
import '../main.dart';
import 'agent_view_switch.dart' show AgentView;
import 'appearance.dart';
import 'debug_overlay_setting.dart';
import 'first_run.dart';
import 'kit.dart';
import 'open_agents_on.dart';
import 'theme.dart';
import 'account_lines.dart' show AccountsWatch;
import 'usage_screen.dart' show UsageScreen;
import '../data/accounts.dart' show accountsNow;
import '../data/chat_cache.dart';
import 'hosts/host_editor.dart';
import 'plugins_screen.dart';
import 'hosts/host_state_tile.dart';
export 'hosts/host_editor.dart' show HostEditor;
export 'hosts/host_state_tile.dart' show HostReach, HostStateTile, hostLastSeen;

/// The Settings tab: hosts (each with one honest state line) and the app's own settings. With no host yet, the
/// first-run steps instead. On a wide window the hosts are a list at the left with the selected host's editor beside it;
/// narrower, a tap pushes the editor.
class HostsScreen extends StatefulWidget {
  const HostsScreen({super.key});

  @override
  State<HostsScreen> createState() => _HostsScreenState();
}

class _HostsScreenState extends State<HostsScreen> {
  /// The host whose editor is beside the list: a host's id, or [_adding]; null: the active host.
  String? _selected;
  static const _adding = '+';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900 && store.all.isNotEmpty;
      final picked = _selected == _adding ? null : store.all.where((h) => h.id == (_selected ?? store.active?.id)).firstOrNull ?? store.all.firstOrNull;
      final adding = wide && _selected == _adding;
      final list = ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          if (store.all.isEmpty)
            FirstRunSetup(
              onContinue: (draft) => HostEditor.open(context, null, draft: draft),
              onManual: () => HostEditor.open(context, null),
            )
          else ...[
            // One group: enabled computers, then the disabled ones.
            Section(
              'Computers',
              gap: 8,
              children: [
                for (final h in [...store.all.where((h) => h.enabled), ...store.all.where((h) => !h.enabled)])
                  HostStateTile(
                    key: ValueKey(h.id),
                    host: h,
                    active: h.id == store.active?.id,
                    onSelect: wide ? () => setState(() => _selected = h.id) : null,
                    selected: wide && !adding && picked?.id == h.id,
                  ),
              ],
            ),
            Align(alignment: Alignment.centerLeft, child: _addHost(context, wide)),
            const SizedBox(height: 14),
          ],
          const _UsageSection(),
          const _AppSection(),
          const SizedBox(height: 22),
          const _DeveloperSection(),
        ],
      );
      return Scaffold(
        body: Column(children: [
          const PageHeader(title: 'Settings'),
          Expanded(
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: list),
                    VerticalDivider(width: 1, color: Tokens.of(context).border),
                    SizedBox(
                      width: 460,
                      // Keyed by the host, so picking another starts its editor afresh.
                      child: HostEditor(
                        key: ValueKey(adding ? _adding : picked?.id),
                        host: adding ? null : picked,
                        onDone: () => setState(() => _selected = null),
                      ),
                    ),
                  ])
                : pageBody(list),
          ),
        ]),
      );
    });
  }

  /// [wide] is the layout's own (the pane's width, not the window's): beside the list the editor opens in the pane, else pushed.
  Widget _addHost(BuildContext context, bool wide) => TextButton(
        onPressed: () => wide ? setState(() => _selected = _adding) : HostEditor.open(context, null),
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)).merge(compactAction),
        child: const Text('+ Add computer', style: TextStyle(fontWeight: FontWeight.w600)),
      );
}

/// Usage: one row, the most used 5-hour window of any account; it opens the Usage page.
class _UsageSection extends StatelessWidget {
  const _UsageSection();

  @override
  Widget build(BuildContext context) => AccountsWatch(
        child: ValueListenableBuilder(
          valueListenable: accountsNow,
          builder: (context, all, _) {
            final five = [
              for (final rs in all.values)
                for (final r in rs)
                  for (final w in r.windows)
                    if (w.window == 'five_hour') (r, w)
            ]..sort((a, b) => b.$2.usedPercent.compareTo(a.$2.usedPercent));
            if (five.isEmpty) return const SizedBox.shrink();
            final (r, w) = five.first;
            final name = r.provider == 'codex' ? 'Codex' : 'Claude';
            return Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Section('Usage', children: [
                RowTile(
                  title: 'Usage',
                  meta: '$name ${w.usedPercent}% of the 5-hour limit used',
                  arrow: true,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UsageScreen())),
                ),
              ]),
            );
          },
        ),
      );
}

/// One plain settings row: label, value, an optional control.
class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.label, this.value, this.hint, this.trailing, this.onTap});
  final String label;
  final String? hint;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return RowTile(
      onTap: onTap,
      arrow: trailing == null,
      trailing: trailing,
      child: Row(children: [
        Expanded(child: hint == null ? Text(label, style: TextStyle(fontSize: kText)) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: TextStyle(fontSize: kText)), Text(hint!, style: metaText(context, color: k.muted))])),
        if (value != null) Text(value!, style: TextStyle(fontSize: kText, color: k.muted)),
      ]),
    );
  }
}

/// Settings › App: saved chats, plugins, appearance, what agents and the graph open on.
class _AppSection extends StatelessWidget {
  const _AppSection();

  @override
  Widget build(BuildContext context) {
    Widget seg<T>(String label, ValueListenable<T> v, List<T> values, String Function(T) name, Future<void> Function(T) set, {String? hint}) =>
        ValueListenableBuilder<T>(
          valueListenable: v,
          builder: (context, now, _) {
            final control = Segmented<T>(
                form: true, values: values, labels: [for (final x in values) name(x)], selected: now, onChanged: set, semanticLabel: label);
            // A phone has no room beside the label: the control goes under it, full width.
            if (!isDesktop) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(label, style: TextStyle(fontSize: kText)),
                  if (hint != null) Text(hint, style: metaText(context, color: Tokens.of(context).muted)),
                  const SizedBox(height: 8),
                  control,
                ]),
              );
            }
            return _SettingRow(label: label, hint: hint, trailing: SizedBox(width: 190, child: control));
          },
        );
    return Section('App', children: [
      if (chatCache != null) _ChatCacheRow(chatCache!),
      _SettingRow(
          label: 'Plugins', onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PluginsScreen()))),
      seg<ThemeMode>('Appearance', appearance, const [ThemeMode.system, ThemeMode.light, ThemeMode.dark], appearanceLabel, setAppearance),
      seg<AgentView>('Open agents on', openAgentsOn, AgentView.values, openAgentsOnLabel, setOpenAgentsOn, hint: 'Terminal or Chat'),
    ]);
  }
}

/// Settings › Developer: the debug overlay, last.
class _DeveloperSection extends StatelessWidget {
  const _DeveloperSection();

  @override
  Widget build(BuildContext context) => Section('Developer', children: [
        ValueListenableBuilder(
          valueListenable: debugOverlay,
          builder: (context, on, _) => _SettingRow(label: 'Debug overlay', trailing: Switch(value: on, onChanged: setDebugOverlay)),
        ),
      ]);
}

/// How much the saved chats take, and a way to drop them after asking.
class _ChatCacheRow extends StatefulWidget {
  const _ChatCacheRow(this.cache);
  final ChatCache cache;

  @override
  State<_ChatCacheRow> createState() => _ChatCacheRowState();
}

class _ChatCacheRowState extends State<_ChatCacheRow> {
  late final _usage = widget.cache.watchUsage();

  Future<void> _clear(int chats) async {
    final ok = await confirmSheet(context,
        title: 'Clear $chats saved ${chats == 1 ? 'chat' : 'chats'}?',
        body: 'Removes the copies kept on this device. Nothing changes on your computers; '
            'a chat loads again from its computer when you open it.',
        action: 'Clear');
    if (ok) await widget.cache.clear();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<(int, int)>(
        stream: _usage,
        builder: (context, snap) {
          final (bytes, chats) = snap.data ?? (0, 0);
          final limit = widget.cache.maxTotalBytes ~/ (1024 * 1024);
          return _SettingRow(
            label: 'Saved chats',
            value: '${(bytes / (1024 * 1024)).toStringAsFixed(1)} of $limit MB · $chats',
            trailing: OutlinedButton(
              onPressed: chats == 0 ? null : () => _clear(chats),
              style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)).merge(compactAction),
              child: const Text('Clear…'),
            ),
          );
        },
      );
}
