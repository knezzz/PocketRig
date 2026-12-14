import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/core_answer.dart';
import '../../data/core_app.dart';
import '../../data/core_ask.dart';
import '../common.dart' show ago;
import '../kit.dart' show navMouse;
import '../permission_card.dart' show OpenAgent, RequestCard;
import '../theme.dart';

/// An agent's structured question (OpenRig's Core app job) in the permission card's frame: an accent band "<agent> asks",
/// the question, then one button per option and "Reply…" for typed text. With no [onSubmit] the options are only listed.
/// [onSubmit] sends the answer and says how it ended; [onChanged] asks the screen to re-read (a partial answer to a
/// several-question ask: the next question is there).
class CoreAskCard extends StatefulWidget {
  const CoreAskCard(
      {super.key,
      required this.ask,
      this.onSubmit,
      this.onChanged,
      this.where,
      this.loadSaved,
      this.onOpen,
      this.answeringAs,
      this.unread,
      this.onRetry,
      this.neutral = false});

  /// Waiting on someone else, not on you: the plain header, no amber and no mark (amber means waiting for you).
  final bool neutral;

  /// Why the ask couldn't be read here (so it shows read-only), with [onRetry] to read it again.
  final String? unread;
  final VoidCallback? onRetry;

  /// The person this app answers as on the ask's computer. An ask addressed to someone else says so ("Asked of …"), so
  /// nobody answers another person's question without knowing it.
  final String? answeringAs;
  final VoidCallback? onOpen;
  final CoreAsk ask;
  final Future<AnswerResult> Function(Map<String, Object?> answer)? onSubmit;
  final VoidCallback? onChanged;

  /// Reads an answer saved earlier and not confirmed, so the card offers Send again for it.
  final Future<AnswerResult?> Function()? loadSaved;
  final String? where;

  @override
  State<CoreAskCard> createState() => _CoreAskCardState();
}

class _CoreAskCardState extends State<CoreAskCard> {
  final _reply = TextEditingController();
  bool _typing = false;
  bool _busy = false;
  AnswerResult? _result;

  @override
  void initState() {
    super.initState();
    widget.loadSaved?.call().then((r) {
      if (mounted && r != null && _result == null) setState(() => _result = r);
    });
  }

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _send(Map<String, Object?> answer) async {
    if (_busy) return;
    setState(() {
      _busy = true;
    });
    final r = await widget.onSubmit!(answer);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = r;
    });
    if (r.outcome == AnswerOutcome.recorded && !r.complete) {
      _result = null;
      _reply.clear();
      _typing = false;
      widget.onChanged?.call();
    }
  }

  /// The words of the answer that was actually sent (the saved payload's), not of the last tap.
  String _sentLabel(AnswerResult r) {
    final a = r.sent;
    if (a == null) return '';
    if (a['kind'] != 'option') return '${a['text']}';
    final q = widget.ask.questions.where((q) => q.id == r.questionId).firstOrNull;
    return q?.options.where((o) => o.id == a['optionId']).firstOrNull?.label ?? '${a['optionId']}';
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final ask = widget.ask;
    final q = ask.next ?? ask.questions.lastOrNull;
    final r = _result;
    final saved = r != null && r.outcome == AnswerOutcome.pending && r.sent != null;
    final done = r != null && (r.outcome == AnswerOutcome.recorded || r.outcome == AnswerOutcome.alreadyAnswered) || !ask.answerable && ask.unsupportedReason == null && ask.next == null;
    // The permission card's buttons: the compact 32 with a mouse, 48 on touch, outlined, radius 4.
    // With a mouse, no padded tap target: it put 24 between rows of buttons against 8 within one.
    final size = navMouse()
        ? compactAction.copyWith(tapTargetSize: MaterialTapTargetSize.shrinkWrap)
        : const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 48)));
    final text = TextStyle(fontFamily: fontMono, fontSize: kText, fontWeight: FontWeight.w600);
    final outlined = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: text, side: BorderSide(color: k.border)).merge(size);
    final filled = FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), textStyle: text).merge(size);
    final canAnswer = widget.onSubmit != null && ask.answerable && !done;
    Widget? answer;
    if (done) {
      answer = Text(
          r?.outcome == AnswerOutcome.alreadyAnswered
              ? ['Already answered', if (r!.shown != null) r.shown!].join(' · ')
              : [if (r != null) _sentLabel(r) else ask.answerText, if (r?.message != null) r!.message!].join(' · '),
          style: TextStyle(fontSize: kText, color: k.muted));
    } else if (canAnswer && saved) {
      // Sent but not confirmed: the saved answer is the only one that can go, so it is shown and offered, nothing else.
      answer = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Saved answer: ${_sentLabel(r)}', style: TextStyle(fontSize: kText)),
        Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Not confirmed yet. Check the agent, or try again.', style: TextStyle(fontSize: kSmall, color: k.muted))),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(style: filled, onPressed: _busy ? null : () => _send(r.sent!), child: Text(_busy ? 'Sending…' : 'Send again'))),
        ),
      ]);
    } else if (canAnswer) {
      answer = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (ask.forms.contains('option') && q != null)
          Wrap(spacing: 8, runSpacing: 8, children: [
            // The asker's recommended option is the card's one filled button.
            for (final o in q.options)
              o.recommended
                  ? FilledButton(style: filled, onPressed: _busy ? null : () => _send(optionAnswer(o.id)), child: Text(o.label))
                  : OutlinedButton(style: outlined, onPressed: _busy ? null : () => _send(optionAnswer(o.id)), child: Text(o.label)),
            if (ask.forms.contains('typed-reply'))
              OutlinedButton(style: outlined, onPressed: _busy ? null : () => setState(() => _typing = !_typing), child: const Text('Reply…')),
          ]),
        // Written out too, so the meaning doesn't rest on the fill.
        if (q?.recommended case final rec? when ask.forms.contains('option'))
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Recommended by ${ask.who}: ${rec.label}', style: TextStyle(fontSize: kSmall, color: k.muted))),
        if (_typing || !ask.forms.contains('option'))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(child: TextField(controller: _reply, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Your reply'))),
              const SizedBox(width: 8),
              FilledButton(
                  style: filled,
                  onPressed: _busy ? null : () => _reply.text.trim().isEmpty ? null : _send(typedAnswer(_reply.text)),
                  child: const Text('Send')),
            ]),
          ),
        if (_busy) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Sending…', style: TextStyle(fontSize: kSmall, color: k.muted))),
        if (r?.outcome == AnswerOutcome.notSent)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text('Not sent. Check the connection to this computer, then try again.', style: TextStyle(fontSize: kSmall, color: k.muted))),
        if (r?.outcome == AnswerOutcome.refused)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text('${r!.reason}', style: TextStyle(fontSize: kSmall, color: k.muted))),
      ]);
    }
    return RequestCard(
      title: done ? '${ask.who} asked · Answered' : '${ask.who} asks',
      where: widget.where,
      age: ask.askedAt == null ? null : ago(ask.askedAt),
      done: done || widget.neutral,
      semanticsLabel: '${ask.who} asks: ${q?.text ?? ask.body}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (ask.askedPerson case final to? when widget.answeringAs != null && to != widget.answeringAs)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Asked of $to', style: TextStyle(fontSize: kSmall, color: k.muted))),
        if (ask.body.isNotEmpty && q?.text != ask.body)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(ask.body, style: TextStyle(fontSize: kText, color: k.muted))),
        if (q != null) Text(q.text, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600)),
        // Not answerable here: the options are still listed, so the question reads whole.
        if (!canAnswer && !done && q != null)
          for (final o in q.options)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('· ${o.label}', style: TextStyle(fontSize: kText, color: k.muted))),
        if (widget.unread case final why?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(child: Text(why, style: TextStyle(fontSize: kSmall, color: k.muted))),
              if (widget.onRetry != null) TextButton(onPressed: widget.onRetry, child: const Text('Retry')),
            ]),
          ),
        if (ask.unsupportedReason case final why?)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(why, style: TextStyle(fontSize: kSmall, color: k.faint))),
        if (answer != null) Padding(padding: const EdgeInsets.only(top: 12), child: answer),
        if (widget.onOpen != null) OpenAgent(onPressed: widget.onOpen),
      ]),
    );
  }
}

/// Why this host shows no questions, as one muted line: no person to answer as (with the command that makes one, and
/// Copy), or that a credential couldn't be issued (the reason, which can name an address, is in the debug log).
class CoreAppNote extends StatelessWidget {
  const CoreAppNote(this.app, {super.key, this.host});
  final CoreApp app;
  final String? host;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final noPerson = app.state == CoreAppState.noPerson;
    final text = noPerson ? 'Answering questions here needs a person on this computer' : 'Questions can\'t be answered here right now';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(host == null ? text : '$text ($host)', style: TextStyle(fontSize: kSmall, color: k.muted)),
        if (noPerson)
          Row(children: [
            Expanded(child: SelectableText(registerPersonCommand, style: mono(context, size: 11, color: k.muted))),
            TextButton(onPressed: () => Clipboard.setData(const ClipboardData(text: registerPersonCommand)), child: const Text('Copy')),
          ]),
      ]),
    );
  }
}
