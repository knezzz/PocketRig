import 'package:flutter/material.dart';

import '../../api/openrig_client.dart';
import '../../main.dart';
import '../../models.dart';
import '../check_row.dart';
import '../common.dart';
import '../kit.dart';
import '../theme.dart';

/// What the rig is getting done: the slices whose work touches it (blocked,
/// then active, then the rest, most recent first) and their missions'
/// PROGRESS.md checklists.
typedef RigProgress = ({List<SliceDetail> slices, List<ProgressFile> missions});

/// Reads [rig]'s progress: one request per slice, so callers poll slowly.
Future<RigProgress> loadRigProgress(OpenRigClient api, Rig rig) async {
  final list = await api.slices();
  final details = await Future.wait(list.map((s) => api.slice(s.name)));
  final mine = details.where((d) => d.touches(rig)).toList()
    ..sort((a, b) {
      int rank(String s) => switch (s) { 'blocked' => 0, 'active' => 1, _ => 2 };
      final r = rank(a.summary.status) - rank(b.summary.status);
      if (r != 0) return r;
      final at = a.summary.lastActivityAt, bt = b.summary.lastActivityAt;
      return bt == null ? -1 : (at == null ? 1 : bt.compareTo(at));
    });
  final missionIds = {for (final d in mine) d.summary.missionId};
  List<ProgressFile> files = [];
  try {
    files = (await api.progressFiles()).where((f) => missionIds.contains(f.missionId) && f.rows.isNotEmpty).toList();
  } catch (_) {/* the slices still show */}
  return (slices: mine, missions: files);
}

/// Progress: each mission's PROGRESS.md checklist, then every slice whose
/// work touches this rig, with its acceptance checks and latest story.
/// Read-only; OpenRig owns the files. Stacked sections, no scroll of its own: it sits inside another page.
class ProgressBody extends StatefulWidget {
  const ProgressBody({super.key, required this.rig, this.mission});
  final Rig rig;

  /// Only this mission's checklist and its slices (the Work tab's mission pill); null: every mission.
  final String? mission;

  @override
  State<ProgressBody> createState() => _ProgressBodyState();
}

class _ProgressBodyState extends State<ProgressBody> with Polling {
  List<SliceDetail>? _slices;
  List<ProgressFile> _missions = [];
  String? _error;
  final Set<String> _open = {};

  // Each load is one request per slice, so poll slowly and on queue moves.
  @override
  Duration get every => const Duration(seconds: 60);
  @override
  Duration get slowEvery => const Duration(minutes: 2);
  @override
  bool wants(RigEvent e) => e.rigId == widget.rig.id && e.type.startsWith('queue.');

  @override
  Future<void> load() async {
    final api = AppScope.clientOf(context);
    if (api == null) return;
    try {
      final p = await loadRigProgress(api, widget.rig);
      if (!mounted) return;
      setState(() {
        _slices = p.slices;
        _missions = p.missions;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final m = widget.mission;
    final slices = m == null ? _slices : _slices?.where((s) => s.summary.name == m || s.summary.missionId == m).toList();
    final missions = m == null ? _missions : _missions.where((f) => f.missionId == m).toList();
    final left = <Widget>[
          if (_error != null) ErrorBanner(_error!, margin: const EdgeInsets.only(bottom: 16)),
          if (slices == null && _error == null)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
          if (slices != null && slices.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No slices touch ${widget.rig.name} yet. Progress shows here once its agents work on a mission slice.',
                textAlign: TextAlign.center,
                style: TextStyle(color: k.muted),
              ),
            ),
          for (final f in missions) ...[
            SectionLabel(f.title),
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, (text, status, depth)) in f.rows.indexed)
                  CheckRow(_checkState(status), text,
                      indent: depth * 16.0,
                      struck: status == 'done',
                      word: _checkWord(status),
                      note: _blockedBelow(f.rows, i)),
              ]),
            ),
            const SizedBox(height: 16),
          ],
          if (slices != null && slices.isNotEmpty) SectionLabel('Slices · ${slices.length}'),
          for (final s in slices ?? const <SliceDetail>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SliceCard(
                slice: s,
                open: _open.contains(s.summary.name),
                onToggle: () => setState(() =>
                    _open.contains(s.summary.name) ? _open.remove(s.summary.name) : _open.add(s.summary.name)),
              ),
            ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left);
  }
}

class _SliceCard extends StatelessWidget {
  const _SliceCard({required this.slice, required this.open, required this.onToggle});
  final SliceDetail slice;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final s = slice.summary;
    final total = slice.checks.length;
    final recent = slice.events.reversed.take(5).toList();
    return Panel(
      onTap: onToggle,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(s.displayName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Pill(s.status, tone: toneOfStatus(statusOfWord(s.status))),
        ]),
        const SizedBox(height: 4),
        Text(
          [
            if (s.missionId != null) s.missionId!,
            '${s.qitemCount} queue item${s.qitemCount == 1 ? '' : 's'}',
            if (s.lastActivityAt != null) ago(s.lastActivityAt),
          ].join(' · '),
          style: TextStyle(fontSize: kSmall, color: k.muted),
        ),
        if (total > 0) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Semantics(
                label: '${slice.done} of $total checks done',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: slice.done / total,
                    minHeight: 8,
                    backgroundColor: k.divider,
                    color: k.added,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text('${slice.done}/$total', style: metaText(context)),
          ]),
        ],
        if (open) ...[
          if (total > 0) ...[
            const SizedBox(height: 12),
            Text('Acceptance', style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w600, color: k.muted)),
            const SizedBox(height: 4),
            for (final (text, done) in slice.checks) CheckRow(done ? CheckState.ok : CheckState.todo, text, struck: done, word: done ? 'done' : 'to do'),
          ],
          if (recent.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Latest', style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w600, color: k.muted)),
            const SizedBox(height: 4),
            for (final e in recent)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 40, child: Text(ago(e.at), style: metaText(context))),
                  Expanded(
                    child: Text.rich(
                      TextSpan(children: [
                        if (e.actor != null)
                          TextSpan(
                              text: '${e.actor!.split('@').first} ',
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                        TextSpan(text: e.summary),
                      ]),
                      style: TextStyle(fontSize: kText),
                    ),
                  ),
                ]),
              ),
          ],
        ],
        Align(
          alignment: Alignment.centerRight,
          child: Icon(open ? Icons.expand_less : Icons.expand_more, size: 18, color: k.muted),
        ),
      ]),
    );
  }
}

/// "2 blocked" for a row with blocked steps under it (the rows after it that are nested deeper), else null.
String? _blockedBelow(List<(String, String, int)> rows, int i) {
  var n = 0;
  for (var j = i + 1; j < rows.length && rows[j].$3 > rows[i].$3; j++) {
    if (rows[j].$2 == 'blocked') n++;
  }
  return n == 0 ? null : '$n blocked';
}

/// A checklist line's state: done is passed, blocked waiting (grey), the rest still to do.
CheckState _checkState(String status) => switch (status) {
      'done' => CheckState.ok,
      'blocked' => CheckState.off, // waiting, not failed: red is for failed
      _ => CheckState.todo,
    };

/// How a screen reader says a PROGRESS.md row's status: an item under way is not the same as one not started.
String _checkWord(String status) => switch (status) {
      'done' => 'done',
      'blocked' => 'blocked',
      'active' => 'in progress',
      _ => 'to do',
    };
