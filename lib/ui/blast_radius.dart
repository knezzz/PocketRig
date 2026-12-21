import 'package:flutter/material.dart';

import '../data/blast_radius.dart';
import '../data/host_store.dart' show isDesktop;
import '../data/needs_you.dart' show PermissionAsk;
import '../models.dart' show Host;
import 'theme.dart';

/// A collapsed "Blast radius" row under a risky Bash command on a permission request (Chat and Needs you only): what the
/// command would touch, measured on the agent's host when it is opened. A report only; Allow and Deny never wait on it.
/// Nothing for a command that isn't risky, or isn't Bash.
/// A long path with its head cut, `…/flutter-apk/app.so`: the file name is the part that matters.
@visibleForTesting
String blastTail(String p, [int max = 38]) {
  if (p.length <= max) return p;
  final parts = p.split('/');
  var out = parts.removeLast();
  while (parts.isNotEmpty && out.length + parts.last.length + 1 <= max - 2) {
    out = '${parts.removeLast()}/$out';
  }
  return '…/$out';
}

String _tail(String p) => blastTail(p);

class BlastRadius extends StatefulWidget {
  const BlastRadius({super.key, required this.host, required this.ask, required this.cwd, this.since});
  final Host host;
  final PermissionAsk ask;

  /// The agent's working folder on [host].
  final String? cwd;

  /// When the request began: two asks for the same command are two requests.
  final String? since;

  @visibleForTesting
  static void forget() => _measured.clear();

  static final _measured = <String, Future<List<BlastLines>?>>{};

  @override
  State<BlastRadius> createState() => _BlastRadiusState();
}

class _BlastRadiusState extends State<BlastRadius> {
  Future<List<BlastLines>?>? _lines;

  BlastPlan? get _plan => !widget.ask.isPermission || widget.ask.tool != 'Bash'
      ? null
      : widget.ask.partial
          ? const BlastPlan.cant('Only the start of the command is known here.')
          : blastPlan(widget.ask.detail, cwd: widget.cwd);

  bool _open = false;

  void _toggle(BlastPlan plan) {
    setState(() => _open = !_open);
    if (!_open || plan.cant != null || _lines != null) return;
    // Once per request: closing and opening again, or the list rebuilding, doesn't measure again.
    final key = '${widget.host.id}|${widget.cwd}|${widget.since}|${widget.ask.detail}';
    final f = BlastRadius._measured[key] ??= measureBlast(widget.host, plan).then<List<BlastLines>?>((l) => l).catchError((_) => null);
    setState(() {
      _lines = f;
    });
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    if (plan == null) return const SizedBox.shrink();
    final k = Tokens.of(context);
    final small = TextStyle(fontSize: kSmall, color: k.muted);
    // The can't-measure line is the answer: the list's size and the normal text colour.
    const answer = TextStyle(fontSize: kCode);
    // The open section, given the room it has (infinite in a list, what the card has left in the dock).
    Widget Function(double room) body;
    if (plan.cant != null) {
      final said = Text('Can\'t measure: ${plan.cant!.substring(0, 1).toLowerCase()}${plan.cant!.substring(1)}', style: answer);
      body = (_) => SingleChildScrollView(child: said);
    } else {
      body = (room) => FutureBuilder<List<BlastLines>?>(
            future: _lines,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) return Text('Measuring…', style: small);
              final lines = snap.data;
              if (lines == null) return const Text('Can\'t measure: the computer didn\'t answer in time.', style: answer);
              final rowH = _height(context, mono(context, size: kCode)), textH = _height(context, TextStyle(fontSize: kText));
              final smallH = _height(context, small);
              // Whole rows only: what is left after each step's summary (and its title and "+ N more") is shared by the steps; under
              // two rows the summary stands alone, and "+ N more" opens the list.
              final per = room.isFinite ? room / lines.length : double.infinity;
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final l in lines) ...[
                  if (lines.length > 1) Text(l.title, style: small),
                  Text(l.summary, style: TextStyle(fontSize: kText)),
                  LayoutBuilder(builder: (context, box) {
                    // A wide Mac pane lists the entries in two columns: twice as many rows fit in the same height.
                    final cols = isDesktop && box.maxWidth >= 900 ? 2 : 1;
                    final moreH = smallH + 12; // the "+ N more" line with its 6 px above and below
                    final head = textH + (lines.length > 1 ? smallH : 0);
                    final left = per - head - 4 - moreH - 4;
                    // Not even the summary and "+ N more" fit: the summary stands alone, with nothing clipped under it.
                    if (per - head < moreH + 4) return const SizedBox.shrink();
                    var fit = left.isFinite ? (left / rowH).floor() : blastRows;
                    fit = fit < 2 ? 0 : (fit > blastRows ? blastRows : fit);
                    fit *= cols;
                    if (fit > l.entries.length) fit = l.entries.length;
                    final rest = l.entries.skip(fit).toList();
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (fit > 0) const SizedBox(height: 4),
                      if (cols == 1)
                        for (final e in l.entries.take(fit)) _EntryRow(e)
                      else
                        Wrap(spacing: 16, children: [
                          for (final e in l.entries.take(fit)) SizedBox(width: (box.maxWidth - 16) / 2, child: _EntryRow(e)),
                        ]),
                      if (rest.length + l.more > 0) _More(rest, l),
                      const SizedBox(height: 4),
                    ]);
                  }),
                ],
              ]);
            },
          );
    }
    final open = _open;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        button: true,
        expanded: open,
        label: 'Blast radius',
        onTap: () => _toggle(plan),
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggle(plan),
            child: SizedBox(
              height: 44,
              child: Row(children: [
                Expanded(child: Text('Blast radius', style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600))),
                Icon(open ? Icons.expand_less : Icons.expand_more, size: 20, color: k.muted),
              ]),
            ),
          ),
        ),
      ),
      // In a bounded card (the Chat dock) the list is the one thing that gives way: it scrolls in what the card has left.
      if (open) Flexible(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(child: body(box.maxHeight)))),
    ]);
  }
}

/// "1,204" for a count.
String _n(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');

String _count(BlastEntry e) => '${_n(e.inside)}${e.partial ? '+' : ''} ${e.inside == 1 && !e.partial ? 'file' : 'files'}';

String _entryText(BlastEntry e) => e.inside > 0 ? '${e.name.endsWith('/') ? e.name : '${e.name}/'}  ${_count(e)}' : e.name;

/// One path in the open list; a folder says how many files go with it, at the right.
class _EntryRow extends StatelessWidget {
  const _EntryRow(this.e);
  final BlastEntry e;

  @override
  Widget build(BuildContext context) {
    final style = mono(context, size: kCode, color: Tokens.of(context).muted);
    final path = e.inside > 0 && !e.name.endsWith('/') ? '${e.name}/' : e.name;
    if (e.inside == 0) return Text(_tail(path), maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    return Row(children: [
      Expanded(child: Text(_tail(path), maxLines: 1, overflow: TextOverflow.ellipsis, style: style)),
      Text('  ${_count(e)}', style: style),
    ]);
  }
}

/// The height of one line of [style].
double _height(BuildContext context, TextStyle style) {
  final p = TextPainter(text: TextSpan(text: 'X', style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context))..layout();
  return p.height;
}

/// "+ 3 more files", "+ 2 more folders", "+ 5 more items", "+ 4 more commits": what the others are.
String moreLabel(List<BlastEntry> rest, BlastLines l) {
  final folders = rest.where((e) => e.inside > 0).length;
  final total = rest.length + l.more;
  final word = l.noun == 'commits'
      ? (total == 1 ? 'commit' : 'commits')
      : folders == 0
          ? (total == 1 ? 'file' : 'files')
          : folders == rest.length && l.more == 0
              ? (total == 1 ? 'folder' : 'folders')
              : 'items';
  return '+ ${_n(total)}${l.capped ? '+' : ''} more $word';
}

/// "+ N more": the whole list in a popover, on the Mac while the pointer is over it, on a phone when it is tapped.
class _More extends StatefulWidget {
  const _More(this.rest, this.lines);
  final List<BlastEntry> rest;
  final BlastLines lines;

  @override
  State<_More> createState() => _MoreState();
}

class _MoreState extends State<_More> {
  final _tip = GlobalKey<TooltipState>();
  static const _shown = 60;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final all = widget.lines.entries;
    final label = moreLabel(widget.rest, widget.lines);
    final text = [
      for (final e in all.take(_shown)) _entryText(e),
      if (all.length > _shown) '… and ${all.length - _shown} more',
      if (widget.lines.capped) '… and more the computer did not list (it stops at 10,000)',
    ].join('\n');
    return Semantics(
      button: true,
      label: label.substring(2),
      onTap: () => _tip.currentState?.ensureTooltipVisible(),
      excludeSemantics: true,
      child: Tooltip(
        key: _tip,
        message: text,
        triggerMode: TooltipTriggerMode.tap,
        preferBelow: false,
        waitDuration: Duration.zero,
        showDuration: const Duration(seconds: 12),
        constraints: const BoxConstraints(maxWidth: 640),
        textStyle: mono(context, size: kCode, color: Colors.white),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(label, style: TextStyle(fontSize: kSmall, color: k.muted)),
        ),
      ),
    );
  }
}
