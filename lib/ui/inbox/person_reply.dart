import 'package:flutter/material.dart';

import '../../api/openrig_client.dart';
import '../../data/person_reply.dart';
import '../../models.dart';
import '../kit.dart' show navMouse;
import '../theme.dart';

/// A reply box on a row addressed to the person: a text field and Send. [send] writes it (see [replyToPerson]); on failure the text
/// stays and the card says so. After it went, the card shows what was sent, and [onSent] asks the screen to re-read so the row leaves.
class PersonReplyBox extends StatefulWidget {
  const PersonReplyBox({super.key, required this.item, required this.send, this.onSent, this.dismiss});
  final AttentionItem item;

  /// Sends [text]; [opId] is the same on every retry of this reply.
  final Future<void> Function(String text, String opId) send;
  final VoidCallback? onSent;

  /// Closes the row with no reply (an update's Dismiss).
  final Future<void> Function()? dismiss;

  @override
  State<PersonReplyBox> createState() => _PersonReplyBoxState();
}

class _PersonReplyBoxState extends State<PersonReplyBox> {
  final _text = TextEditingController();
  final _opId = OpenRigClient.newQitemId();
  bool _busy = false;
  String? _failed;
  ({String text, DateTime at})? _sent;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _go(Future<void> Function() act, {String? sent}) async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await act();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (sent != null) _sent = (text: sent, at: DateTime.now());
      });
      widget.onSent?.call();
    } catch (e) {
      if (!mounted) return;
      // The text stays in the field: nothing the person wrote is lost.
      setState(() {
        _busy = false;
        _failed = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final sent = _sent;
    if (sent != null) {
      final t = sent.at;
      final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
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
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.newline,
                  decoration: const InputDecoration(hintText: 'Your reply'))),
          const SizedBox(width: 8),
          ListenableBuilder(
            listenable: _text,
            builder: (context, _) => FilledButton(
                style: filled,
                onPressed: _busy || _text.text.trim().isEmpty ? null : () => _go(() => widget.send(_text.text.trim(), _opId), sent: _text.text.trim()),
                child: Text(_busy ? 'Sending…' : 'Send')),
          ),
        ]),
      if (widget.dismiss != null)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(style: outlined, onPressed: _busy ? null : () => _go(widget.dismiss!), child: const Text('Dismiss')))),
      if (_failed case final why?)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Not sent: $why Your text is kept; try again.', style: TextStyle(fontSize: kSmall, color: k.removed))),
    ]);
  }
}
