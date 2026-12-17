import '../main_agent.dart' show MainMarkOfSeat;
import 'package:flutter/material.dart';

import '../../api/openrig_client.dart' show OpenRigException;
import '../../data/needs_you.dart' show askSig;
import '../../models.dart';
import '../../terminal/transport.dart';
import '../answer_bar.dart';
import '../blast_radius.dart';
import '../common.dart';
import '../permission_card.dart';
import '../theme.dart';
import 'answering.dart';
import 'question_carousel.dart';

/// One waiting agent's request on Needs you, answerable where it is: the shared [RequestCard] with the exact command or
/// question, the answers (the shared [AnswerBar], the question carousel, or a reply) and Open agent.
class NeedsYouCard extends StatefulWidget {
  const NeedsYouCard({
    super.key,
    required this.host,
    required this.seat,
    required this.where,
    this.age,
    this.pending,
    this.loose,
    this.onOpen,
    this.onAnswered,
  });

  final Host host;
  final Seat seat;

  /// "homelab, app, conveyor": computer, project, team.
  final String where;
  final DateTime? age;
  final PendingAsk? pending;

  /// Set for an agent outside a rig: answered through its tmux pane, Allow or Deny only.
  final LooseAgent? loose;
  final VoidCallback? onOpen;

  /// The answer went out: the screen can drop the card before the next refresh.
  final VoidCallback? onAnswered;

  @override
  State<NeedsYouCard> createState() => _NeedsYouCardState();
}

class _NeedsYouCardState extends State<NeedsYouCard> {
  bool _busy = false;
  final _reply = TextEditingController();

  /// The last answer that didn't go through: the ask it was for, whether it may have arrived, and how to send it again.
  (String, bool, VoidCallback)? _failed;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  /// A newer ask on the same agent must never get an old answer. The time tells an agent outside a team's two asks for the
  /// same command apart: its seat carries none.
  String get _askNow => '${askSig(widget.seat)}|${widget.pending?.call?.id}|${widget.age?.toIso8601String()}';

  Future<void> _run(Future<bool> Function(ValueChanged<Object> onError) send) async {
    if (_busy) return;
    final ask = _askNow;
    Object? error;
    setState(() {
      _busy = true;
      _failed = null;
    });
    final ok = await send((e) => error = e);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (error case final e?) _failed = (ask, e is OpenRigException && e.maybeSent, () => _run(send));
    });
    if (ok) widget.onAnswered?.call();
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final s = widget.seat;
    final loose = widget.loose;
    final ask = askOf(s, widget.pending);
    final questions = widget.pending?.questions;
    final name = loose?.name ?? s.logicalId;
    final permission = loose != null ? loose.isPermission : ask.isPermission && questions == null;
    final command = switch (ask) {
      PermissionAsk(tool: final t?, :final detail) when t != 'Bash' => '$t · $detail',
      PermissionAsk(:final detail) => detail,
    };
    final failed = _failed?.$1 == _askNow ? _failed : null;
    return RequestCard(
      title: '$name ${wantsPhrase(ask, questions: questions?.length ?? 0)}',
      mark: MainMarkOfSeat(widget.seat),
      where: widget.where,
      age: widget.age == null ? null : ago(widget.age),
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (questions == null) ...[
          if (permission) ...[
            if (widget.pending?.why case final why?)
              Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(why, style: TextStyle(fontSize: kSmall, color: k.muted))),
            PermissionCode(command),
            BlastRadius(host: widget.host, ask: ask, cwd: widget.pending?.cwd ?? loose?.cwd, since: widget.age?.toIso8601String()),
          ] else if (ask.detail != PermissionAsk.waiting)
            // Reading text stops at about 80 characters a line; the card itself takes the width.
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Text(ask.detail, style: TextStyle(fontSize: kText, height: 1.45))),
            ),
          const SizedBox(height: 12),
        ],
        if (failed?.$2 ?? false)
          // The keys may have been typed: offering the answers again could press them into the next prompt.
          ...[_note('May have arrived: open the agent to check.'), _openRow()]
        else ...[
          ..._answer(ask, questions, permission),
          if (failed != null) NotSent(onRetry: _busy ? null : failed.$3),
        ],
      ]),
    );
  }

  List<Widget> _answer(PermissionAsk ask, List<dynamic>? questions, bool permission) {
    final k = Tokens.of(context);
    final s = widget.seat;
    final host = widget.host;
    final loose = widget.loose;
    if (loose != null) {
      if (!loose.inTmux) return [_note('Not in tmux, so it can\'t be answered from here. Answer it at the Mac.'), _openRow()];
      if (!loose.isPermission) return [_note('Waiting for your input. Open it to reply.'), _openRow()];
      return [
        AnswerBar(
          busy: _busy,
          onDeny: () => _run((onError) => answerLooseOn(context, host, loose, allow: false, onError: onError)),
          onAllow: () => _run((onError) => answerLooseOn(context, host, loose, allow: true, onError: onError)),
          onOpen: widget.onOpen,
        ),
      ];
    }
    if (s.sessionName == null) return [_note('This agent has no session to answer.'), _openRow()];
    final qs = widget.pending?.questions;
    if (qs != null) {
      return [
        QuestionCarousel(
          seatName: s.logicalId,
          questions: qs,
          busy: _busy,
          onSend: (picks, others) =>
              _run((onError) => sendQuestionAnswers(context, host, s, qs, picks, [for (final o in others) o ?? ''], onError: onError)),
          onDecline: () => _run((onError) =>
              answerSeatOn(context, host, s, SeatAnswer.decline, ShownQuestion(qs.first.question, [for (final o in qs.first.options) o.$1]), onError: onError)),
        ),
        _openRow(),
      ];
    }
    if (permission) {
      final shown = ShownPrompt.of(ask, widget.pending?.call);
      final auto = s.isClaude && PermissionMode.fromWire(s.permissionMode) != PermissionMode.auto;
      return [
        AnswerBar(
          busy: _busy,
          alwaysScope: ask.alwaysScope,
          onDeny: () => _run((onError) => answerSeatOn(context, host, s, SeatAnswer.deny, shown, onError: onError)),
          onAlways: () => _run((onError) =>
              answerSeatOn(context, host, s, SeatAnswer.allowAlways, shown, scope: ask.alwaysScope, onError: onError)),
          onAllow: () => _run((onError) => answerSeatOn(context, host, s, SeatAnswer.allowOnce, shown, onError: onError)),
          onDenyWithNote: () => _run((onError) => denyWithNoteOn(context, host, s, shown, onError: onError)),
          onAllowAuto: auto ? () => _run((onError) => allowAndAutoOn(context, host, s, shown, onError: onError)) : null,
          askKey: (ask.tool, ask.detail, s.waitingSince),
          onOpen: widget.onOpen,
        ),
      ];
    }
    // A question the log doesn't spell out: reply in words.
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(kRadius), borderSide: BorderSide(color: k.border));
    return [
      Row(children: [
        Expanded(
          child: TextField(
            controller: _reply,
            enabled: !_busy,
            minLines: 1,
            maxLines: 3,
            style: TextStyle(fontSize: kText),
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _sendReply(),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Reply to ${s.logicalId}…',
              hintStyle: TextStyle(color: k.faint),
              border: border,
              enabledBorder: border,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(onPressed: _busy ? null : _sendReply, child: const Text('Send')),
      ]),
      _openRow(),
    ];
  }

  void _sendReply() {
    final text = _reply.text.trim();
    if (text.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final k = Tokens.of(context);
    _run((onError) async {
      final ok = await sendTo(messenger, k, widget.host, widget.seat, text, 'Sent · ${widget.seat.logicalId}', onError: onError);
      if (ok) _reply.clear();
      return ok;
    });
  }

  Widget _note(String text) => Text(text, style: TextStyle(fontSize: kSmall, color: Tokens.of(context).muted));

  Widget _openRow() => widget.onOpen == null ? const SizedBox.shrink() : OpenAgent(onPressed: widget.onOpen);
}
