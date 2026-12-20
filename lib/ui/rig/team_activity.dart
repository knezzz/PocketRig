import 'dart:async';

import 'package:flutter/material.dart';

import '../../main.dart' show AppScope;
import '../../models.dart';
import '../common.dart' show ago;
import '../kit.dart';
import '../link_button.dart';
import '../status_shape.dart';
import '../theme.dart';

/// A team's recent activity: the last three events of its stream (the last 20 are kept), the rest behind "Show all". No event
/// stream, no section.
class TeamActivity extends StatefulWidget {
  const TeamActivity({super.key, required this.rig, required this.seats});
  final Rig rig;
  final List<Seat> seats;

  @override
  State<TeamActivity> createState() => _TeamActivityState();
}

class _TeamActivityState extends State<TeamActivity> {
  final List<RigEvent> _events = [];
  StreamSubscription<RigEvent>? _sub;
  bool _all = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _listen(replay: 20));
  }

  void _listen({int? replay}) {
    final api = AppScope.clientOf(context);
    if (!mounted || api == null) return;
    _sub?.cancel();
    _sub = api.events(rigId: widget.rig.id, replay: replay).listen((e) {
      if (!mounted) return;
      setState(() {
        _events.insert(0, e);
        if (_events.length > 20) _events.removeLast();
      });
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final names = {
      for (final s in widget.seats)
        if (s.nodeId != null) s.nodeId!: s.logicalId
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionLabel('Activity',
          trailing: _events.length > 3
              ? LinkButton(_all ? 'Show less' : 'Show all ${_events.length}', onPressed: () => setState(() => _all = !_all))
              : null),
      if (_events.isEmpty)
        Panel(child: Text('No events yet.', style: TextStyle(color: k.muted, fontSize: kText)))
      else
        BorderedList(children: [
          for (final e in _all ? _events : _events.take(3))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 36, child: Text(ago(e.at), style: metaText(context, size: 11).copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 8),
                  child: StatusShape(eventStatus(e), size: 8, semantics: false),
                ),
                Expanded(
                  child: Builder(builder: (context) {
                    final (who, what) = e.describeParts(names);
                    return Text.rich(
                      TextSpan(children: [
                        if (who != null) TextSpan(text: '$who ', style: const TextStyle(fontWeight: FontWeight.w600)),
                        TextSpan(text: what),
                      ]),
                      style: TextStyle(fontSize: kText),
                    );
                  }),
                ),
              ]),
            ),
        ]),
    ]);
  }
}

/// An event in the status vocabulary: asks are needs-you, starts and running are ok, failures and stops failed, the rest idle.
Status eventStatus(RigEvent e) {
  final t = e.type;
  final activity = e.data['activity'];
  final state = activity is Map ? activity['state'] : null;
  if (t == 'agent.activity') {
    return switch (state) { 'running' => Status.ok, 'needs_input' => Status.needsYou, _ => Status.idle };
  }
  if (t.endsWith('failed')) return Status.failed;
  if (t == 'session.stopped' || t == 'rig.stopped') return Status.stopped;
  if (t == 'node.launched' || t == 'node.startup_ready' || t == 'rig.created' || t == 'restore.completed') return Status.ok;
  return Status.idle;
}
