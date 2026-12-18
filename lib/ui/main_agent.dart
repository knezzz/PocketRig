import 'package:flutter/material.dart';

import '../data/fleet.dart';
import '../data/host_store.dart';
import '../main.dart' show AppScope;
import '../models.dart';
import 'common.dart' show toast, useHost;
import 'kit.dart' show showDialogOrSheet;
import 'option_sheet.dart' show OptionSheet;
import 'needs_you_banner.dart' show openSeatFromAlert;
import 'questions_tab.dart' show seatStatusOf;
import 'status_shape.dart';
import 'theme.dart';

/// What the main agent's entry shows now.
enum MainKind {
  /// Its team runs and the agent is in it: its state, live.
  shown,

  /// Its computer can't be reached: greyed, says so.
  offline,

  /// Its team (or the agent in it, or its computer) is gone from the list: greyed, says so.
  removed,

  /// Its team is stopped: nothing shows, until the team starts.
  hidden,

  /// Its computer has not listed its teams yet: the card holds its place (name, team · computer, no state) so the list does not
  /// jump down when the answer arrives.
  loading,
}

class MainView {
  const MainView(this.ref, this.kind, {this.host, this.seat, this.status, this.line = ''});
  final MainAgentRef ref;
  final MainKind kind;
  final Host? host;
  final Seat? seat;

  /// The agent's state as its icon shows it ([MainKind.shown] only).
  final Status? status;

  /// The second line: "team · computer", or why it can't answer.
  final String line;

  bool get greyed => kind == MainKind.offline || kind == MainKind.removed || kind == MainKind.loading;

  /// The one thing a greyed entry offers: Retry for a computer that does not answer, Change when the agent is gone.
  String? get action => switch (kind) { MainKind.offline => 'Retry', MainKind.removed => 'Change', _ => null };

  /// What a tap on a greyed entry says: why it can't open, and what brings it back.
  String get why => switch (kind) {
        MainKind.offline => '${ref.logicalId} can\'t be opened: $line. It opens again when the computer is back.',
        MainKind.removed => '${ref.logicalId} can\'t be opened: ${line.toLowerCase()}. Make another agent the main one from its ⋯ menu.',
        _ => line,
      };
  String get word => switch (kind) {
        MainKind.offline => 'Offline',
        MainKind.removed => 'Removed',
        _ => status?.label ?? '',
      };
}

/// The marked agent as the lists know it, or null when none is marked.
MainView? mainView(HostStore store) {
  final ref = store.mainAgent;
  if (ref == null) return null;
  final host = store.hosts.where((h) => h.id == ref.hostId).firstOrNull;
  if (host == null) return MainView(ref, MainKind.removed, line: 'Computer removed');
  final feed = fleet.feedFor(host);
  final where = '${ref.rigName} · ${host.name}';
  if (feed.error != null) return MainView(ref, MainKind.offline, host: host, line: '${host.name} is offline');
  final rig = feed.rigs.where((r) => r.rig.name == ref.rigName).firstOrNull;
  if (rig == null) return feed.rigsSettled ? MainView(ref, MainKind.removed, host: host, line: 'Team removed') : MainView(ref, MainKind.loading, host: host, line: where);
  if (rig.rig.status == 'stopped') return MainView(ref, MainKind.hidden, host: host);
  final seat = rig.seats.where((s) => s.logicalId == ref.logicalId).firstOrNull;
  if (seat == null) return MainView(ref, MainKind.removed, host: host, line: 'Removed from the team');
  return MainView(ref, MainKind.shown, host: host, seat: seat, status: seatStatusOf(seat, feed), line: where);
}

/// Opens the main agent's Chat; a greyed one says why instead.
void openMainAgent(BuildContext context, MainView v) {
  final seat = v.seat;
  if (v.kind == MainKind.loading) return;
  if (v.kind != MainKind.shown || seat == null) {
    final act = v.action;
    return toast(context, v.why, action: act, onAction: act == null ? null : () => runMainAction(context, v));
  }
  useHost(context, v.host!);
  openSeatFromAlert(v.ref.rigName, seat, chat: true);
}

/// [MainView.action]: Retry reads the computer's feed again; Change opens the choice of main agent.
void runMainAction(BuildContext context, MainView v) {
  if (v.kind == MainKind.offline && v.host != null) {
    fleet.feedFor(v.host!).refresh();
    return;
  }
  chooseMainAgent(context);
}

/// The choice of main agent: every agent of every computer, by team, each with its team and computer under its name (the same
/// name can be in two teams); picking one marks it, with Undo.
Future<void> chooseMainAgent(BuildContext context) async {
  final store = _storeOf(context);
  if (store == null) return;
  final options = <(MainAgentRef?, String, String?)>[];
  for (final h in store.hosts) {
    for (final r in fleet.feedFor(h).rigs) {
      for (final s in r.seats.where((s) => s.isAgent)) {
        options.add((MainAgentRef(h.id, r.rig.name, s.logicalId), s.logicalId, '${r.rig.name} · ${h.name}'));
      }
    }
  }
  if (options.isEmpty) return toast(context, 'No agents to choose from yet.');
  // By team, then computer, then name.
  options.sort((a, b) => '${a.$3}|${a.$2}'.compareTo('${b.$3}|${b.$2}'));
  final picked = await showDialogOrSheet<MainAgentRef?>(
    context,
    dialogTop: 20,
    child: OptionSheet<MainAgentRef?>(title: 'Choose a main agent', current: store.mainAgent, options: options),
  );
  if (picked == null || !context.mounted) return;
  _set(context, store, picked, '${picked.logicalId} is now the main agent');
}

/// The store, or null where there is no [AppScope] (a screen shown on its own).
HostStore? _storeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;

/// Whether [seat] of the team [rigName] on [host] is the marked main agent (a list puts it first).
bool isMainSeat(BuildContext context, Host host, String rigName, Seat seat) =>
    mainAgentOf(context) == MainAgentRef(host.id, rigName, seat.logicalId);

/// The marked agent, or null.
MainAgentRef? mainAgentOf(BuildContext context) => _storeOf(context)?.mainAgent;

/// Rebuilds [builder] when the mark or the marked agent's state changes.
class MainAgentBuilder extends StatelessWidget {
  const MainAgentBuilder({super.key, required this.builder});
  final Widget Function(BuildContext context, MainView? view) builder;

  @override
  Widget build(BuildContext context) {
    final store = _storeOf(context);
    if (store == null) return builder(context, null);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final host = store.hosts.where((h) => h.id == store.mainAgent?.hostId).firstOrNull;
        return ListenableBuilder(
          listenable: host == null ? store : fleet.feedFor(host),
          builder: (context, _) => builder(context, mainView(store)),
        );
      },
    );
  }
}

/// The five-point star: filled for the marked agent, an outline for "choose one".
class MainStar extends StatelessWidget {
  const MainStar({super.key, this.size = 14, this.outline = false, this.color});
  final double size;
  final bool outline;
  final Color? color;

  @override
  Widget build(BuildContext context) => Icon(outline ? Icons.star_border : Icons.star,
      size: size, color: color ?? (outline ? Tokens.of(context).muted : Tokens.of(context).ink), semanticLabel: 'Main agent');
}

/// The agent's mark in a list: a star after its name when it is the main one.
class MainMarkAfter extends StatelessWidget {
  const MainMarkAfter(this.hostId, this.rigName, this.logicalId, {super.key});
  final String hostId, rigName, logicalId;

  @override
  Widget build(BuildContext context) {
    final ref = mainAgentOf(context);
    return ref == MainAgentRef(hostId, rigName, logicalId) ? Padding(padding: const EdgeInsets.only(left: 6), child: MainStar(size: 12, color: Tokens.of(context).muted)) : const SizedBox.shrink();
  }
}

/// [MainMarkAfter] for a [seat] in a list that knows only the seat: the star when it is the marked agent (the team is found by the
/// seat's rig id in the marked computer's feed). Muted, never amber.
class MainMarkOfSeat extends StatelessWidget {
  const MainMarkOfSeat(this.seat, {super.key});
  final Seat? seat;

  @override
  Widget build(BuildContext context) => MainAgentBuilder(builder: (context, v) {
        final s = seat, m = v?.seat;
        if (s == null || m == null || m.logicalId != s.logicalId || m.rigId != s.rigId) return const SizedBox.shrink();
        return Padding(padding: const EdgeInsets.only(left: 6), child: MainStar(size: 12, color: Tokens.of(context).muted));
      });
}

/// The host that holds [seat]'s team, among the hosts on.
Host? hostOfSeat(BuildContext context, Seat seat) {
  for (final h in AppScope.of(context).hosts) {
    if (fleet.feedFor(h).rigs.any((r) => r.rig.id == seat.rigId)) return h;
  }
  return null;
}

/// "Make main agent" and, for the marked one, "Clear main agent": the row for an agent's ⋯ list; null for an agent outside a team.
({IconData icon, String label, VoidCallback run})? mainAgentRow(BuildContext context, String rigName, Seat seat) {
  if (seat.nodeId == null || rigName == 'no team') return null;
  final host = hostOfSeat(context, seat);
  if (host == null) return null;
  final store = AppScope.of(context);
  final ref = MainAgentRef(host.id, rigName, seat.logicalId);
  if (store.mainAgent == ref) {
    return (icon: Icons.star_border, label: 'Clear main agent', run: () => _set(context, store, null, 'Main agent cleared.'));
  }
  final before = store.mainAgent;
  return (
    icon: Icons.star_border,
    label: 'Make main agent',
    run: () => _set(context, store, ref, before == null ? '${seat.logicalId} is now your main agent.' : '${seat.logicalId} is now your main agent. ${before.logicalId} is no longer main.',
        undo: before),
  );
}

void _set(BuildContext context, HostStore store, MainAgentRef? ref, String said, {MainAgentRef? undo}) {
  final previous = store.mainAgent;
  store.setMainAgent(ref);
  toast(context, said, action: 'Undo', onAction: () => store.setMainAgent(undo ?? previous));
}

/// The sidebar's fixed card: the main agent, its state, one tap to its Chat; "Choose a main agent" when none is marked; nothing
/// while its team is stopped.
class MainAgentEntry extends StatelessWidget {
  const MainAgentEntry({super.key});

  @override
  Widget build(BuildContext context) => MainAgentBuilder(builder: (context, v) => MainAgentCard(v));
}

/// [MainAgentEntry] for a given state of the main agent (null: none marked).
class MainAgentCard extends StatelessWidget {
  const MainAgentCard(this.v, {super.key, this.selected = false});
  final MainView? v;
  final bool selected;

  @override
  Widget build(BuildContext context) {
        final v = this.v;
        if (v?.kind == MainKind.hidden) return const SizedBox.shrink();
        final k = Tokens.of(context);
        final need = v?.status == Status.needsYou;
        final fill = selected ? k.selected : (need ? k.waitFill : null);
        final line = selected ? k.accent : (need ? k.waitLine : k.border);
        final word = v == null ? '' : v.word;
        final grey = v?.greyed ?? true;
        final label = v == null ? 'No main agent. Choose one' : 'Main agent ${v.ref.logicalId}, $word. Opens its chat';
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
          child: Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            onTap: () => _tap(context, v),
            child: Material(
              color: fill ?? (grey ? Colors.transparent : k.control),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: line)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _tap(context, v),
                child: LayoutBuilder(builder: (context, box) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  child: v == null
                      ? Row(children: [
                          const MainStar(outline: true),
                          const SizedBox(width: 8),
                          Expanded(child: Text('Choose a main agent', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, color: k.accent))),
                        ])
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                          Row(children: [
                            MainStar(outline: grey),
                            const SizedBox(width: 8),
                            _logo(v, k, fill ?? k.control),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(v.ref.logicalId,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: grey ? k.muted : null))),
                            const SizedBox(width: 8),
                            if (v.status != null) StatusShape(v.status!, size: 14, semantics: false) else if (v.kind == MainKind.loading) const SizedBox(width: 14, height: 14) else Icon(Icons.block, size: 14, color: k.muted),
                            // A narrow sidebar keeps the mark and drops the word (the semantics still say it).
                            if (box.maxWidth >= 200) ...[
                              const SizedBox(width: 6),
                              Text(word, style: TextStyle(fontSize: kSmall, color: need ? k.wait : (v.status == Status.working ? k.added : k.muted))),
                            ],
                          ]),
                          Padding(
                            padding: const EdgeInsets.only(left: 44, top: 2),
                            child: (v.kind == MainKind.shown || v.kind == MainKind.loading) && v.host != null
                                // The team name gives way; the computer stays whole.
                                ? Row(children: [
                                    Flexible(child: Text(v.ref.rigName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted))),
                                    Text(' · ${v.host!.name}', maxLines: 1, style: TextStyle(fontSize: kSmall, color: k.muted)),
                                  ])
                                : Row(children: [
                                    Expanded(child: Text(v.line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kSmall, color: k.muted))),
                                    // One action: Retry for a computer that does not answer, Change for an agent that is gone.
                                    if (v.action case final a?)
                                      TextButton(
                                        onPressed: () => runMainAction(context, v),
                                        style: TextButton.styleFrom(minimumSize: const Size(48, 32), padding: const EdgeInsets.symmetric(horizontal: 8), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                        child: Text(a),
                                      ),
                                  ]),
                          ),
                        ]),
                )),
              ),
            ),
          ),
        );
  }

  void _tap(BuildContext context, MainView? v) {
    if (v != null) return openMainAgent(context, v);
    chooseMainAgent(context);
  }
}

Widget _logo(MainView v, Tokens k, Color ground) =>
    SizedBox(width: 20, height: 20, child: StatusIcon.agent(compact: true, ground: ground, runtime: v.seat?.runtime));

/// The same entry as a chip, for a header: the star, the agent's name and its state. On the phone in every screen's header; on the
/// Mac while the sidebar is hidden. Nothing when no agent is marked or its team is stopped.
class MainAgentChip extends StatelessWidget {
  const MainAgentChip({super.key, this.compact = false});

  /// Star and state only: where the header has no room for the name (an agent's, with its views switch).
  final bool compact;

  @override
  Widget build(BuildContext context) => MainAgentBuilder(builder: (context, v) => MainAgentChipView(v, compact: compact));
}

/// [MainAgentChip] for a given state of the main agent.
class MainAgentChipView extends StatelessWidget {
  const MainAgentChipView(this.v, {super.key, this.compact = false});
  final MainView? v;
  final bool compact;

  @override
  Widget build(BuildContext context) {
        final v = this.v;
        if (v == null || v.kind == MainKind.hidden || v.kind == MainKind.loading) return const SizedBox.shrink();
        final k = Tokens.of(context);
        final need = v.status == Status.needsYou;
        final grey = v.greyed;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Semantics(
            button: true,
            label: 'Main agent ${v.ref.logicalId}, ${v.word}. Opens its chat',
            excludeSemantics: true,
            onTap: () => openMainAgent(context, v),
            // The chip is 32 tall; the tap target 44.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => openMainAgent(context, v),
              child: SizedBox(height: 44, child: Center(child: Material(
              color: need ? k.waitFill : (grey ? Colors.transparent : k.control),
              shape: StadiumBorder(side: BorderSide(color: need ? k.waitLine : k.border)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => openMainAgent(context, v),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 32, maxWidth: 150),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      MainStar(outline: grey),
                      const SizedBox(width: 6),
                      // Narrow phones drop the name and keep the star and the state.
                      if (!compact) ...[
                        Flexible(child: Text(v.ref.logicalId, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: grey ? k.muted : null))),
                        const SizedBox(width: 6),
                      ],
                      if (v.status != null) StatusShape(v.status!, size: 14, semantics: false) else Icon(Icons.block, size: 14, color: k.muted),
                    ]),
                  ),
                ),
              ),
            )))),
          ),
        );
  }
}
