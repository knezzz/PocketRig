import 'package:flutter/material.dart';

import '../../api/openrig_client.dart';
import '../../data/person_reply.dart';
import '../../models.dart';
import '../../data/needs_you.dart' show isNotice;
import '../../data/fleet.dart' show HostFeed, fleet;
import '../../main.dart' show AppScope;
import '../common.dart' show ToastKind, appNow, toastOn;
import '../kit.dart' show navMouse;
import '../rig/work_queue_screen.dart' show isOpenQueueState;
import '../theme.dart';

/// What the person has answered from any place, by queue id: every box for that row shows it at once, before the feed drops the row.
/// [text] is null for a dismissed update. It counts only while the row has the [revision] it had when answered: the daemon parks the
/// same row on the person again as a new ask with a new revision, and that ask is open.
final repliedNow = ValueNotifier<Map<String, ({String? text, DateTime at, String? revision})>>(const {});

/// Forgets what was answered on rows [f] no longer lists (they left; a later ask on the same id starts clean).
void pruneReplied(HostFeed f) {
  final listed = {for (final a in f.attention) a.queueId};
  final kept = {for (final e in repliedNow.value.entries) if (listed.contains(e.key)) e.key: e.value};
  if (kept.length != repliedNow.value.length) repliedNow.value = kept;
  final lock = {for (final e in forwardedNow.value.entries) if (listed.contains(e.key)) e.key: e.value};
  if (lock.length != forwardedNow.value.length) forwardedNow.value = lock;
}

/// Words that are already with another agent while the answer on the row is not confirmed, by queue id: every box for that row (and a
/// screen opened later) shows the same lock, so no second row can be made for X. Counts only for the same [revision].
final forwardedNow = ValueNotifier<Map<String, ({String to, String text, String opId, String? revision})>>(const {});

@visibleForTesting
void resetRepliedNow() {
  repliedNow.value = const {};
  forwardedNow.value = const {};
}

/// A reply box on a row addressed to the person: a text field and Send. [send] writes it (see [replyToPerson]); on failure the text
/// stays and the card says so. After it went, the card shows what was sent, and [onSent] asks the screen to re-read so the row leaves.
class PersonReplyBox extends StatefulWidget {
  const PersonReplyBox({super.key, required this.item, required this.send, this.onSent, this.dismiss, this.dismissOnly = false, this.others = const [], this.sendTo, this.focus});
  final AttentionItem item;

  /// The other agents the words may go to instead of the asker (session names), and the write that sends them there; none: no picker.
  final List<String> others;
  final Future<void> Function(String text, String opId, String? revision, String to)? sendTo;

  /// Lets the place open the field (the card's Answer link).
  final FocusNode? focus;

  /// Sends [text]; [opId] is the same on every retry of this reply.
  final Future<void> Function(String text, String opId, String? revision) send;
  final VoidCallback? onSent;

  /// Closes the row with no reply (an update's Dismiss).
  final Future<void> Function()? dismiss;

  /// A notice: nothing to reply to, only Dismiss.
  final bool dismissOnly;

  @override
  State<PersonReplyBox> createState() => _PersonReplyBoxState();
}

class _PersonReplyBoxState extends State<PersonReplyBox> {
  final _text = TextEditingController();
  String _opId = OpenRigClient.newQitemId();
  String? _opText; // what the current operation id was made for
  bool _unknown = false; // the last send may have gone through (a timeout), so its operation id stays
  String? _sentRev; // the row's revision when this box sent
  String? _wentTo; // the words are already with another agent; only the same row and the answer may follow
  String? _to; // another agent chosen to receive the words; null: the asker
  String? _rev; // the row's revision when the person began typing
  bool _busy = false;
  String? _failed;
  ({String text, DateTime at})? _sent;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PersonReplyBox old) {
    super.didUpdateWidget(old);
    // The row was parked on the person again (a new revision): an open ask, so the box starts clean.
    if (_sent != null && old.item.revision != widget.item.revision) {
      _sent = null;
      _sentRev = null;
      _opText = null;
      _opId = OpenRigClient.newQitemId();
      _unknown = false;
      _wentTo = null;
      _failed = null;
      _rev = null;
      _text.clear();
    }
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(() => _rev ??= widget.item.revision);
  }

  /// One operation id per reply: a retry is absorbed by the daemon. Changed words get a new one only when the last send is known not
  /// written (refused, or never left); if it may have gone through, the id stays so the sender never gets two rows.
  String _opFor(String text) {
    final key = '${_to ?? ''}|$text'; // another agent chosen is another write: it gets its own id
    if (_opText != null && _opText != key && !_unknown && _wentTo == null) _opId = OpenRigClient.newQitemId();
    _opText = key;
    return _opId;
  }

  Future<void> _write(String text) {
    final to = _to, rev = _rev ?? widget.item.revision, op = _opFor(text);
    return to != null && widget.sendTo != null ? widget.sendTo!(text, op, rev, to) : widget.send(text, op, rev);
  }

  Future<void> _go(Future<void> Function() act, {String? sent}) async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await act();
      if (!mounted) return;
      final at = appNow();
      setState(() {
        _busy = false;
        if (sent != null) _sent = (text: sent, at: at);
      });
      _sentRev = widget.item.revision;
      if (widget.item.queueId case final id? when forwardedNow.value.containsKey(id)) forwardedNow.value = {...forwardedNow.value}..remove(id);
      if (widget.item.queueId case final id?) repliedNow.value = {...repliedNow.value, id: (text: sent, at: at, revision: widget.item.revision)};
      // Outside the send's own try: a toast that cannot show must never turn a sent reply into 'Not confirmed'.
      if (sent != null) {
        try {
          toastOn(ScaffoldMessenger.of(context), Tokens.of(context), 'Replied · ${_hm(appNow())} · $sent', kind: ToastKind.done);
        } catch (_) {}
      }
      widget.onSent?.call();
    } catch (e) {
      if (!mounted) return;
      // The text stays in the field: nothing the person wrote is lost.
      if (e is AlreadyForwarded) {
        // The words are with the other agent: the field is locked to them, and a retry writes the same row, then answers.
        final who = e.to.split('@').first;
        _wentTo = e.to;
        _to = e.to;
        _unknown = false;
        if (widget.item.queueId case final id?) {
          forwardedNow.value = {...forwardedNow.value, id: (to: e.to, text: _text.text.trim(), opId: _opId, revision: widget.item.revision)};
        }
        if (e.cause.status == 409) _rev = null;
        setState(() {
          _busy = false;
          _failed = e.cause.status == 409
              ? '$who already has your text. This row changed since you began typing, so it was not answered. Try again answers it.'
              : '$who already has your text; answering this row is not confirmed. Try again. (${e.cause})';
        });
        return;
      }
      _unknown = e is! OpenRigException || e.maybeSent;
      final changed = e is OpenRigException && e.status == 409;
      if (changed) _rev = null; // the next try reads the row as it is now
      setState(() {
        _busy = false;
        _failed = _unknown ? 'Not confirmed; Try again sends the same words. ($e)' : changed ? 'This row changed since you began typing, so nothing was sent. Read it again, then send.' : '$e';
      });
    }
  }

  /// "To orch-lead" with a menu of the team's other agents: the words go to the one chosen, and the asker's row says where.
  /// [trailing] sits at the row's right edge (Dismiss, when the chip has a row to share).
  Widget _picker(Tokens k, {Widget? trailing}) {
    String name(String s) => s.split('@').first;
    final asker = widget.item.asker;
    return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Row(children: [
          Expanded(child: Align(
            alignment: Alignment.centerLeft,
            child: PopupMenuButton<String?>(
              tooltip: 'Send to another agent',
              enabled: !_busy && !_unknown && _wentTo == null,
              onSelected: (v) => setState(() => _to = v),
              // The menu is a surface of its own: a 1 px border (the muted ink at 35%) keeps it apart from the card in the dark theme.
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.muted.withValues(alpha: 0.35))),
              itemBuilder: (_) => [
                for (final (value, label) in [(null, '${name(asker ?? 'the agent')} (asked you)'), for (final o in widget.others) (o, name(o))])
                  PopupMenuItem<String?>(
                      value: value,
                      // The current choice: a tick and accent text.
                      child: Row(children: [
                        SizedBox(width: 22, child: _to == value ? Icon(Icons.check, size: 16, color: k.accent) : null),
                        Text(label, style: TextStyle(fontWeight: _to == value ? FontWeight.w600 : FontWeight.w400, color: _to == value ? k.accent : k.ink)),
                      ])),
              ],
              // A chip, not a label: 1 px outline, accent text and the caret; the tap area is 44 px tall (the look is not).
              child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: 1,
                      child: DecoratedBox(
                          decoration: BoxDecoration(border: Border.all(color: k.accent), borderRadius: BorderRadius.circular(kRadius)),
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 5, 4, 5),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Flexible(child: Text('To ${name(_to ?? asker ?? 'the agent')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.accent))),
                                Icon(Icons.arrow_drop_down, size: 18, color: k.accent),
                              ]))))),
            ))),
          if (trailing != null) trailing,
        ]));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([repliedNow, forwardedNow]),
      builder: (context, _) {
        final e = repliedNow.value[widget.item.queueId];
        final lock = forwardedNow.value[widget.item.queueId];
        // Another place's lock: this box takes the same words, the same agent and the same row id.
        if (lock != null && lock.revision == widget.item.revision && _wentTo == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _wentTo != null) return;
            setState(() {
              _wentTo = lock.to;
              _to = lock.to;
              _opId = lock.opId;
              _opText = '${lock.to}|${lock.text}';
              _text.text = lock.text;
              _failed = '${lock.to.split('@').first} already has your text; answering this row is not confirmed. Try again.';
            });
          });
        }
        return _box(context, e != null && e.revision == widget.item.revision ? e : null);
      });

  Widget _box(BuildContext context, ({String? text, DateTime at, String? revision})? elsewhere) {
    final k = Tokens.of(context);
    // Answered here or in another place: the same line everywhere.
    final sent = (_sentRev == widget.item.revision ? _sent : null) ?? (elsewhere?.text == null ? null : (text: elsewhere!.text!, at: elsewhere.at));
    if (elsewhere != null && elsewhere.text == null) {
      return Text('Dismissed · ${_hm(elsewhere.at)}', style: TextStyle(fontSize: kText, color: k.muted));
    }
    if (sent != null) {
      final hm = _hm(sent.at);
      return Semantics(
          label: 'Replied: ${sent.text}',
          excludeSemantics: true,
          child: Text('Replied · $hm · ${sent.text}', style: TextStyle(fontSize: kText, color: k.muted)));
    }
    // The look stays compact on the Mac; the hit area is 44 or more everywhere.
    final size = navMouse() ? compactAction : const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));
    final style = TextStyle(fontFamily: fontText, fontSize: kText, fontWeight: FontWeight.w600);
    final filled = FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: style).merge(size);
    final outlined = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: style, side: BorderSide(color: k.border)).merge(size);
    final reply = !widget.dismissOnly && replyKind(widget.item) != null;
    final picker = reply && widget.sendTo != null && widget.others.isNotEmpty;
    final dismiss = widget.dismiss == null ? null : OutlinedButton(style: outlined, onPressed: _busy ? null : () => _go(widget.dismiss!), child: const Text('Dismiss'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (picker) _picker(k, trailing: dismiss),
      if (reply)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: TextField(
                  controller: _text,
                  focusNode: widget.focus,
                  enabled: !_busy,
                  readOnly: _unknown || _wentTo != null, // locked to the words that may have gone: still read at full strength, the box greyed
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(hintText: 'Your reply', filled: _unknown || _wentTo != null, fillColor: k.border.withValues(alpha: 0.4)))),
          const SizedBox(width: 8),
          ListenableBuilder(
            listenable: _text,
            builder: (context, _) => FilledButton(
                style: filled,
                onPressed: _busy || _text.text.trim().isEmpty ? null : () => _go(() => _write(_text.text.trim()), sent: _text.text.trim()),
                child: Text(_busy ? 'Sending…' : _unknown || _wentTo != null ? 'Try again' : 'Send')),
          ),
        ]),
      // The daemon offers Approve on this ask: the words go to the agent, which decides; they never approve by themselves.
      if (!reply) ...[]
      else if (_to != null && replyKind(widget.item) != 'update')
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Goes to ${_to!.split('@').first}. ${widget.item.asker?.split('@').first ?? 'The agent'}\'s row is answered "Sent to ${_to!.split('@').first}".',
                style: TextStyle(fontSize: kSmall, color: k.muted)))
      else if (widget.item.answerVerb == 'approve')
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Your words go to ${widget.item.asker?.split('@').first ?? 'the agent'}, which decides what to do. They are not an approval.',
                style: TextStyle(fontSize: kSmall, color: k.muted))),
      if (dismiss != null && !picker) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft, child: dismiss)),
      if (_failed case final why?)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_failed!.startsWith('This row') || _failed!.startsWith('Not confirmed') || _wentTo != null ? why : 'Not sent: $why Your text is kept; try again.', style: TextStyle(fontSize: kSmall, color: k.removed))),
    ]);
  }
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The reply box for [i], a row the feed [f] lists for the person: one construction for every place that shows it. After it went, the
/// feed reads again so the row leaves, and [onSent] lets the place do the same. [person] answers a dismiss when the row names none.
Widget? personReplyBoxOn(HostFeed f, OpenRigClient api, AttentionItem i, {VoidCallback? onSent, String? person, FocusNode? focus, bool dismiss = true}) {
  // No revision, no box: a row the daemon offers no revision on can't be answered safely (updates carry none).
  final notice = isNotice(i);
  if (i.queueId == null || !notice && (replyKind(i) == null || i.revision == null && i.kind != 'update')) return null;
  return PersonReplyBox(
    dismissOnly: notice,
    key: ValueKey('reply|${f.host.id}|${i.id}'),
    item: i,
    send: (text, opId, rev) => replyToPerson(api, i, text, opId, revision: rev),
    sendTo: (text, opId, rev, to) => replyToPerson(api, i, text, opId, revision: rev, forwardTo: to),
    others: seatsBeside(f.rigs, i.asker),
    focus: focus,
    dismiss: dismiss && dismissVerb(i) != null ? () async => api.closeRow(dismissVerb(i)!, i.queueId!, i.recipient ?? person ?? await api.defaultPerson() ?? '', revision: i.revision) : null,
    onSent: () {
      f.refresh().whenComplete(() => pruneReplied(f));
      onSent?.call();
    },
  );
}

/// The reply box for an open queue row addressed to the person (the Work card's detail, the handoff sheet), or null: no box. The row is
/// the host feed's own [AttentionItem] for it, so the daemon's revision and its answer verb are used, never guessed; a row the feed does
/// not list as answerable (a runner's permission ask, a row already closed) gets none.
Widget? personReplyBoxFor(BuildContext context, QueueItem q, {VoidCallback? onSent, FocusNode? focus}) {
  final host = context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.active;
  final api = AppScope.clientOf(context);
  if (host == null || api == null || !isOpenQueueState(q.state) || !OpenRigClient.isPerson(q.destinationSession)) return null;
  final item = fleet.feedFor(host).attention.where((i) => i.queueId == q.id).firstOrNull;
  // A runner's permission ask is approved or denied, never replied to (its tag is on the queue row, not on the attention item).
  // A runner's permission ask is approved or denied, never replied to.
  final box = item == null || q.tags.contains('runner-permission') ? null : personReplyBoxOn(fleet.feedFor(host), api, item, onSent: onSent, person: q.destinationSession, focus: focus);
  return box ?? Text('Reply from Needs you', style: TextStyle(fontSize: kSmall, color: Tokens.of(context).muted));
}

/// The one Dismiss in a card's footer, left of Open agent: closes the row on its daemon with the verb its kind allows, then the feed
/// reads again so the row leaves every device. A refusal shows the daemon's own words.
class RowDismiss extends StatefulWidget {
  const RowDismiss({super.key, required this.feed, required this.api, required this.item});
  final HostFeed feed;
  final OpenRigClient api;
  final AttentionItem item;

  @override
  State<RowDismiss> createState() => _RowDismissState();
}

class _RowDismissState extends State<RowDismiss> {
  bool _busy = false;
  String? _failed;

  Future<void> _go() async {
    final f = widget.feed, i = widget.item;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await widget.api.closeRow(dismissVerb(i)!, i.queueId!, i.recipient ?? await widget.api.defaultPerson() ?? '', revision: i.revision);
      await f.refresh();
    } catch (e) {
      if (mounted) setState(() => _failed = '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final size = navMouse() ? compactAction : const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));
    final style = TextStyle(fontFamily: fontText, fontSize: kText, fontWeight: FontWeight.w600);
    return Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
      OutlinedButton(
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: style, side: BorderSide(color: k.border)).merge(size),
          onPressed: _busy ? null : _go,
          child: const Text('Dismiss')),
      if (_failed case final why?) Padding(padding: const EdgeInsets.only(top: 4), child: Text("Not dismissed: $why", style: TextStyle(fontSize: kSmall, color: k.removed))),
    ]);
  }
}
