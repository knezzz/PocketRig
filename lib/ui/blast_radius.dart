import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../data/blast_radius.dart';
import '../data/needs_you.dart' show PermissionAsk;
import '../models.dart' show Host;
import 'theme.dart';

/// The paths listed under a summary; the rest is the "+ N more" line, which always shows.
const blastRows = 5;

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
    Widget body;
    if (plan.cant != null) {
      body = Text('Can\'t measure: ${plan.cant!.substring(0, 1).toLowerCase()}${plan.cant!.substring(1)}', style: answer);
    } else {
      body = FutureBuilder<List<BlastLines>?>(
        future: _lines,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return Text('Measuring…', style: small);
          final lines = snap.data;
          if (lines == null) return const Text('Can\'t measure: the computer didn\'t answer in time.', style: answer);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in lines) ...[
              if (lines.length > 1) Text(l.title, style: small),
              Text(l.summary, style: TextStyle(fontSize: kText)),
              if (l.files.isNotEmpty) const SizedBox(height: 4),
              for (final f in l.files.take(blastRows)) Text(_tail(f), maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: kCode, color: k.muted)),
              if (l.more + max(0, l.files.length - blastRows) case final more when more > 0) Text('+ $more more', style: small),
              const SizedBox(height: 4),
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
      if (open) Flexible(child: SingleChildScrollView(child: body)),
    ]);
  }
}
