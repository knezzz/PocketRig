import 'package:flutter/material.dart';

import '../../api/openrig_client.dart';
import '../../data/person_reply.dart';
import '../../models.dart';
import '../../data/fleet.dart' show HostFeed, fleet;
import '../../main.dart' show AppScope;
import '../common.dart' show ToastKind, debugAgoClock, toastOn;
import '../kit.dart' show navMouse;
import '../rig/work_queue_screen.dart' show isOpenQueueState;
import '../theme.dart';

/// What the person has answered from any place, by queue id: every box for that row shows it at once, before the feed drops the row.
/// [text] is null for a dismissed update.
final repliedNow = ValueNotifier<Map<String, ({String? text, DateTime at})>>(const {});

@visibleForTesting
void resetRepliedNow() => repliedNow.value = const {};

/// A reply box on a row addressed to the person: a text field and Send. [send] writes it (see [replyToPerson]); on failure the text
/// stays and the card says so. After it went, the card shows what was sent, and [onSent] asks the screen to re-read so the row leaves.
class PersonReplyBox extends StatefulWidget {
  const PersonReplyBox({super.key, required this.item, required this.send, this.onSent, this.dismiss});
  final AttentionItem item;

  /// Sends [text]; [opId] is the same on every retry of this reply.
  final Future<void> Function(String text, String opId, String? revision) send;
  final VoidCallback? onSent;

  /// Closes the row with no reply (an update's Dismiss).
  final Future<void> Function()? dismiss;

  @override
  State<PersonReplyBox> createState() => _PersonReplyBoxState();
}

class _PersonReplyBoxState extends State<PersonReplyBox> {
  final _text = TextEditingController();
  String _opId = OpenRigClient.newQitemId();
  String? _opText; // what the current operation id was made for
  bool _unknown = false; // the last send may have gone through (a timeout), so its operation id stays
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
  void initState() {
    super.initState();
    _text.addListener(() => _rev ??= widget.item.revision);
  }

  /// One operation id per reply: a retry is absorbed by the daemon. Changed words get a new one only when the last send is known not
  /// written (refused, or never left); if it may have gone through, the id stays so the sender never gets two rows.
  String _opFor(String text) {
    if (_opText != null && _opText != text && !_unknown) _opId = OpenRigClient.newQitemId();
    _opText = text;
    return _opId;
  }

  Future<void> _go(Future<void> Function() act, {String? sent}) async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await act();
      if (!mounted) return;
      final at = debugAgoClock ?? DateTime.now();
      setState(() {
        _busy = false;
        if (sent != null) _sent = (text: sent, at: at);
      });
      if (widget.item.queueId case final id?) repliedNow.value = {...repliedNow.value, id: (text: sent, at: at)};
      // Outside the send's own try: a toast that cannot show must never turn a sent reply into 'Not confirmed'.
      if (sent != null) {
        try {
          toastOn(ScaffoldMessenger.of(context), Tokens.of(context), 'Replied · ${_hm((debugAgoClock ?? DateTime.now()))} · $sent', kind: ToastKind.done);
        } catch (_) {}
      }
      widget.onSent?.call();
    } catch (e) {
      if (!mounted) return;
      // The text stays in the field: nothing the person wrote is lost.
      _unknown = e is! OpenRigException || e.maybeSent;
      final changed = e is OpenRigException && e.status == 409;
      if (changed) _rev = null; // the next try reads the row as it is now
      setState(() {
        _busy = false;
        _failed = _unknown ? 'Not confirmed; Try again sends the same words. ($e)' : changed ? 'This row changed since you began typing, so nothing was sent. Read it again, then send.' : '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: repliedNow,
      builder: (context, done, _) => _box(context, done[widget.item.queueId]));

  Widget _box(BuildContext context, ({String? text, DateTime at})? elsewhere) {
    final k = Tokens.of(context);
    // Answered here or in another place: the same line everywhere.
    final sent = _sent ?? (elsewhere?.text == null ? null : (text: elsewhere!.text!, at: elsewhere.at));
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
    final size = navMouse()
        ? compactAction.copyWith(tapTargetSize: MaterialTapTargetSize.shrinkWrap)
        : const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));
    final style = TextStyle(fontFamily: fontMono, fontSize: kText, fontWeight: FontWeight.w600);
    final filled = FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: style).merge(size);
    final outlined = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: style, side: BorderSide(color: k.border)).merge(size);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (replyKind(widget.item) != null)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: TextField(
                  controller: _text,
                  enabled: !_busy,
                  readOnly: _unknown, // locked to the words that may have gone: still read at full strength, the box greyed
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.newline,
                  decoration: InputDecoration(hintText: 'Your reply', filled: _unknown, fillColor: k.border.withValues(alpha: 0.4)))),
          const SizedBox(width: 8),
          ListenableBuilder(
            listenable: _text,
            builder: (context, _) => FilledButton(
                style: filled,
                onPressed: _busy || _text.text.trim().isEmpty ? null : () => _go(() => widget.send(_text.text.trim(), _opFor(_text.text.trim()), _rev ?? widget.item.revision), sent: _text.text.trim()),
                child: Text(_busy ? 'Sending…' : _unknown ? 'Try again' : 'Send')),
          ),
        ]),
      // The daemon offers Approve on this ask: the words go to the agent, which decides; they never approve by themselves.
      if (widget.item.answerVerb == 'approve')
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Your words go to ${widget.item.asker?.split('@').first ?? 'the agent'}, which decides what to do. They are not an approval.',
                style: TextStyle(fontSize: kSmall, color: k.muted))),
      if (widget.dismiss != null)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(style: outlined, onPressed: _busy ? null : () => _go(widget.dismiss!), child: const Text('Dismiss')))),
      if (_failed case final why?)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_failed!.startsWith('This row') || _failed!.startsWith('Not confirmed') ? why : 'Not sent: $why Your text is kept; try again.', style: TextStyle(fontSize: kSmall, color: k.removed))),
    ]);
  }
}

String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The reply box for [i], a row the feed [f] lists for the person: one construction for every place that shows it. After it went, the
/// feed reads again so the row leaves, and [onSent] lets the place do the same. [person] answers a dismiss when the row names none.
Widget? personReplyBoxOn(HostFeed f, OpenRigClient api, AttentionItem i, {VoidCallback? onSent, String? person}) {
  if (replyKind(i) == null) return null;
  return PersonReplyBox(
    key: ValueKey('reply|${f.host.id}|${i.id}'),
    item: i,
    send: (text, opId, rev) => replyToPerson(api, i, text, opId, revision: rev),
    dismiss: i.kind == 'update' && i.queueId != null ? () async => api.dismissUpdate(i.queueId!, i.recipient ?? person ?? await api.defaultPerson() ?? '') : null,
    onSent: () {
      f.refresh();
      onSent?.call();
    },
  );
}

/// The reply box for an open queue row addressed to the person (the Work card's detail, the handoff sheet), or null: no box. The row is
/// the host feed's own [AttentionItem] for it, so the daemon's revision and its answer verb are used, never guessed; a row the feed does
/// not list as answerable (a runner's permission ask, a row already closed) gets none.
Widget? personReplyBoxFor(BuildContext context, QueueItem q, {VoidCallback? onSent}) {
  final host = context.getInheritedWidgetOfExactType<AppScope>()?.notifier?.active;
  final api = AppScope.clientOf(context);
  if (host == null || api == null || !isOpenQueueState(q.state) || !OpenRigClient.isPerson(q.destinationSession)) return null;
  final item = fleet.feedFor(host).attention.where((i) => i.queueId == q.id).firstOrNull;
  // A runner's permission ask is approved or denied, never replied to (its tag is on the queue row, not on the attention item).
  if (item == null || q.tags.contains('runner-permission') || replyKind(item) == null || item.revision == null && item.kind != 'update') {
    return Text('Reply from Needs you', style: TextStyle(fontSize: kSmall, color: Tokens.of(context).muted));
  }
  return personReplyBoxOn(fleet.feedFor(host), api, item, onSent: onSent, person: q.destinationSession);
}
