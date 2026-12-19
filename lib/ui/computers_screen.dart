import 'package:flutter/material.dart';

import '../main.dart';
import '../models.dart';
import 'hosts/host_editor.dart';
import 'hosts/host_state_tile.dart';
import 'kit.dart';
import 'theme.dart';

/// Computers: the ones that are on, then the ones that are off. A tap on a row edits it (docked on a wide window, else its own
/// page); each row has the ⋯ of host actions.
class ComputersScreen extends StatefulWidget {
  const ComputersScreen({super.key});

  @override
  State<ComputersScreen> createState() => _ComputersScreenState();
}

class _ComputersScreenState extends State<ComputersScreen> {
  /// The host whose editor is beside the list: a host's id, or [_adding]; null: the first.
  String? _selected;
  static const _adding = '+';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context);
    final k = Tokens.of(context);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900 && store.all.isNotEmpty;
      final picked = _selected == _adding ? null : store.all.where((h) => h.id == _selected).firstOrNull ?? store.all.firstOrNull;
      final adding = wide && _selected == _adding;
      Widget group(String title, Iterable<HostStateTile> tiles) => tiles.isEmpty
          ? const SizedBox.shrink()
          : Section(title, gap: 18, children: tiles.toList());
      HostStateTile tile(Host h) => HostStateTile(
            key: ValueKey(h.id),
            host: h,
            onSelect: wide ? () => setState(() => _selected = h.id) : null,
            selected: wide && !adding && picked?.id == h.id,
          );
      final list = ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          group('On', store.all.where((h) => h.enabled).map(tile)),
          group('Off', store.all.where((h) => !h.enabled).map(tile)),
          Text('Off computers are not polled and their teams are hidden from Teams.', style: metaText(context, color: k.muted)),
        ],
      );
      final add = TextButton(
        onPressed: () => wide ? setState(() => _selected = _adding) : HostEditor.open(context, null),
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)).merge(compactAction),
        child: Text(wide ? '+ Add computer' : '+ Add', style: const TextStyle(fontWeight: FontWeight.w600)),
      );
      return Scaffold(
        body: Column(children: [
          PageHeader(title: 'Computers', actions: [add]),
          Expanded(
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: list),
                    VerticalDivider(width: 1, color: k.border),
                    SizedBox(
                      width: 430,
                      child: HostEditor(
                        key: ValueKey(adding ? _adding : picked?.id),
                        host: adding ? null : picked,
                        onDone: () => setState(() => _selected = null),
                      ),
                    ),
                  ])
                : list,
          ),
        ]),
      );
    });
  }
}
