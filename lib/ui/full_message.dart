import 'package:flutter/material.dart';

import '../api/openrig_client.dart';
import 'chat/message_views.dart' show AssistantBody;
import 'theme.dart';

/// A queue row's whole message as the daemon holds it: its summary (not cut), its body and its evidence. The one read every place that
/// shows an ask, an update or a task in full uses (the Questions tab, the graph panel, the task sheet); null when it can't be read.
typedef QueueMessage = ({String summary, String body, String? evidence});

Future<QueueMessage?> readQueueMessage(OpenRigClient api, String id) async {
  final d = await api.queueDetail(id);
  if (d is! Map) return null;
  final evidence = d['evidenceRef'];
  return (
    summary: '${d['summary'] ?? ''}',
    body: '${d['body'] ?? ''}',
    evidence: evidence is String && evidence.isNotEmpty ? evidence : null,
  );
}

/// The body of a message, as Markdown (the chat's renderer: headings, lists, code), in whatever scrolls around it.
class MessageText extends StatelessWidget {
  const MessageText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // The app's body size and ink (the line a card showed before), not the chat's larger prose: the theme's own style with those
    // changed, so the font family stays the app's.
    return Theme(
      data: t.copyWith(textTheme: t.textTheme.copyWith(bodyLarge: t.textTheme.bodyLarge?.copyWith(fontSize: kText, height: 1.45, color: Tokens.of(context).ink))),
      child: AssistantBody(text, renderMermaid: false, keepLineBreaks: true),
    );
  }
}

/// A queue row's message in full, for a place that has only the row's cut summary (an attention item): the summary as the title, the
/// whole body under it as Markdown, the evidence line. Reads the row once ([readQueueMessage]); until it lands, or if it fails, the
/// summary stands. [onRead] runs when the body arrives (the place grew).
class QueueMessageView extends StatefulWidget {
  const QueueMessageView({super.key, required this.api, required this.id, required this.summary, this.onRead});
  final OpenRigClient api;
  final String? id;
  final String summary;
  final VoidCallback? onRead;

  @override
  State<QueueMessageView> createState() => _QueueMessageViewState();
}

class _QueueMessageViewState extends State<QueueMessageView> {
  QueueMessage? _m;

  @override
  void initState() {
    super.initState();
    final id = widget.id;
    if (id == null) return;
    readQueueMessage(widget.api, id).then((m) {
      if (mounted && m != null && m.body.isNotEmpty) {
        setState(() => _m = m);
        widget.onRead?.call();
      }
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final m = _m;
    final title = m != null && m.summary.isNotEmpty ? m.summary : widget.summary;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (m != null && title.isNotEmpty && title != m.body) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(title, style: TextStyle(fontSize: kText, fontWeight: FontWeight.w600, color: k.ink))),
      MessageText(m?.body ?? widget.summary),
      if (m?.evidence case final e?) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText('Evidence: $e', style: TextStyle(fontSize: kSmall, color: k.muted))),
    ]);
  }
}
