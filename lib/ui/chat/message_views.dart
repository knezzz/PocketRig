import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../../chat/rig_envelope.dart';
import '../../chat/transcript.dart';
import '../../data/host_store.dart' show isDesktop;
import '../common.dart';
import '../info_bar.dart';
import '../kit.dart' show DashedBorder, Panel, RowTile;
import '../open_link.dart';
import '../thinking_dots.dart';
import '../reveal.dart';
import '../theme.dart';
import 'code_view.dart';
import 'media_view.dart';
import 'mermaid_view.dart';

/// Assistant Markdown: prose through flutter_markdown, fenced code through
/// [CodeView], mermaid blocks through [MermaidView].
class AssistantBody extends StatelessWidget {
  const AssistantBody(this.text, {super.key, this.renderMermaid = true, this.keepLineBreaks = false, this.linkShown, this.onLink});
  final String text;

  /// A single newline stays a line break (a message typed by an agent or a person, not prose that wraps).
  final bool keepLineBreaks;

  /// Off in widget tests, where there is no WebView platform.
  final bool renderMermaid;

  /// For a text with links of its own (a Press post): a link it says no to stands as plain text, and a tapped one goes
  /// to [onLink] instead of the browser.
  final bool Function(String href)? linkShown;
  final void Function(String href)? onLink;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final sheet = MarkdownStyleSheet.fromTheme(t).copyWith(
      p: t.textTheme.bodyLarge,
      a: TextStyle(color: t.colorScheme.primary, decoration: TextDecoration.underline),
      // A tighter line box than the prose, so the fill doesn't touch the lines above and below.
      code: TextStyle(
          fontFamily: fontMono, fontSize: kCode, height: 1.2, backgroundColor: t.colorScheme.surfaceContainerHighest),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: t.colorScheme.outline, width: 3)),
      ),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final seg in splitFences(text))
        if (seg.isMermaid && renderMermaid)
          MermaidView(seg.body)
        else if (seg.isCode)
          CodeView(seg.body, language: seg.language)
        else
          MarkdownBody(
            data: seg.body,
            softLineBreak: keepLineBreaks,
            // The Mac: plain text inside the chat's SelectionArea, so one drag crosses blocks, messages and table cells. A phone
            // keeps each block's own selection: a list-wide area would take the swipe between agents.
            selectable: !isDesktop,
            styleSheet: sheet,
            inlineSyntaxes: linkShown == null ? null : [_ShownLinks(linkShown!), _NoMailLinks()],
            // Agent text must not make this device fetch a URL, open a file or decode a data: image on its own: the alt text
            // stands as a link, and a tap opens an http(s) one.
            imageBuilder: (uri, title, alt) {
              final label = (alt == null || alt.isEmpty) ? 'image' : alt;
              final web = uri.scheme == 'https' || uri.scheme == 'http';
              return GestureDetector(
                onTap: web ? () => openLink(context, uri) : null,
                child: Text('[$label]', style: web ? sheet.a : sheet.p),
              );
            },
            onTapLink: (text, href, title) {
              if (onLink != null) {
                if (href != null) onLink!(href);
                return;
              }
              final uri = href == null ? null : Uri.tryParse(href);
              if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
                openLink(context, uri);
              }
            },
          ),
    ]);
  }
}

/// Markdown links, except that one [shown] says no to is only its words.
class _ShownLinks extends md.LinkSyntax {
  _ShownLinks(this.shown);
  final bool Function(String href) shown;

  @override
  md.Element createNode(String destination, String? title, {required List<md.Node> Function() getChildren}) => shown(destination)
      ? super.createNode(destination, title, getChildren: getChildren) as md.Element
      : md.Element('span', getChildren());
}

/// The autolinks a text with links of its own refuses (a bare or bracketed email address, `<mailto:…>` and other
/// schemes, `ftp://…`), as the words they are.
class _NoMailLinks extends md.InlineSyntax {
  static const _email = r'[-_.+a-zA-Z0-9]+@(?:[-_a-zA-Z0-9]+\.)+[-_a-zA-Z0-9]*[a-zA-Z0-9]';
  _NoMailLinks() : super('<((?!https?:)[a-zA-Z][-+.a-zA-Z]+:[^\\s>]*|$_email)>|($_email)|(ftp://[^\\s<]+)');

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Text(match[1] ?? match[0]!));
    return true;
  }
}

class UserBubble extends StatelessWidget {
  const UserBubble(this.text, {super.key, this.pending = false});
  final String text;
  final bool pending;

  /// Another agent's message: drawn as a [SeatMessage] row, not a bubble.
  bool get fromSeat => RigEnvelope.parse(text) != null;

  @override
  Widget build(BuildContext context) {
    final env = RigEnvelope.parse(text);
    if (env != null) return SeatMessage(env, pending: pending);
    final k = Tokens.of(context);
    final (rest, media) = splitUploads(text);
    return MessageCopy(
      text: rest,
      child: Align(
      alignment: Alignment.centerRight,
      // 80% of the chat's own width (a window's width counts the sidebar and the dock).
      child: LayoutBuilder(builder: (context, box) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: box.maxWidth * 0.8),
        child: Opacity(
          opacity: pending ? 0.55 : 1,
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (media.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
                  for (final (i, p) in media.indexed)
                    MediaTile(p,
                        size: media.length == 1 ? 180 : 112,
                        onOpen: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => MediaViewer(paths: media, initial: i)))),
                ]),
              ),
            if (rest.isNotEmpty)
              Container(
                // The Mac's tight chat: 4 apart, 8 x 4 inside.
                margin: EdgeInsets.symmetric(vertical: isDesktop ? 4 : 6),
                padding: isDesktop ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4) : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: k.selected, borderRadius: BorderRadius.circular(kCardRadius)),
                child: isDesktop
                    ? Text(rest, style: Theme.of(context).textTheme.bodyLarge)
                    : SelectableText(rest, style: Theme.of(context).textTheme.bodyLarge),
              )
            else
              SizedBox(height: isDesktop ? 4 : 6),
          ]),
        ),
      )),
    ));
  }
}

/// A message another seat sent with `rig send`: one blue line built like a tool call ("Handoff from dev-build" and the start of its
/// text), folded; a tap opens the whole text under it.
class SeatMessage extends StatefulWidget {
  const SeatMessage(this.env, {super.key, this.pending = false});
  final RigEnvelope env;
  final bool pending;
  @override
  State<SeatMessage> createState() => _SeatMessageState();
}

class _SeatMessageState extends State<SeatMessage> {
  bool _open = false;

  void _toggle() => setState(() => _open = !_open);

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final env = widget.env;
    final title = '${env.isHandoff ? 'Handoff' : 'Message'} from ${env.from.split('@').first}';
    final line = BorderSide(color: Color.alphaBlend(k.accent.withValues(alpha: 0.35), k.surface));
    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        button: true,
        expanded: _open,
        label: '$title, ${env.preview}',
        onTap: _toggle,
        excludeSemantics: true,
        child: InfoBar(
          dense: isDesktop,
          color: Color.alphaBlend(k.accent.withValues(alpha: 0.1), k.surface),
          onTap: _toggle,
          trailing: Icon(_open ? Icons.expand_more : Icons.chevron_right, size: 16, color: k.accent),
          child: Row(children: [
            Icon(Icons.subdirectory_arrow_right, size: 14, color: k.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text.rich(
                TextSpan(style: TextStyle(fontSize: isDesktop ? kSmall : kText, color: k.muted), children: [
                  TextSpan(text: title, style: TextStyle(fontWeight: FontWeight.w600, color: k.accent)),
                  TextSpan(text: '  ${env.preview}'),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ),
      ),
      Reveal(
        open: _open,
        child: MessageCopy(
          text: env.body,
          child: Padding(
            padding: isDesktop ? const EdgeInsets.all(8) : const EdgeInsets.all(12),
            child: isDesktop
                ? Text(env.body, style: Theme.of(context).textTheme.bodyLarge)
                : SelectableText(env.body, style: Theme.of(context).textTheme.bodyLarge),
          ),
        ),
      ),
    ]);
    return Opacity(
      opacity: widget.pending ? 0.55 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        // The tool-call group's own shapes: edge to edge on the Mac, a rounded card on a phone.
        child: isDesktop
            ? DecoratedBox(
                position: DecorationPosition.foreground, // over the line's own tint, which would cover it
                decoration: BoxDecoration(border: Border(top: line, bottom: line)),
                child: ColoredBox(color: k.surface, child: body))
            : Material(
                color: k.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: line),
                clipBehavior: Clip.antiAlias,
                child: body,
              ),
      ),
    );
  }
}

/// The Mac: a message with a Copy for its whole text, in a 32 px gutter at its right (the text never runs under it), shown while
/// the pointer is over the message or the button has keyboard focus (the chat's one SelectionArea does the selecting). A phone's
/// message is left as it is.
class MessageCopy extends StatefulWidget {
  const MessageCopy({super.key, required this.text, required this.child});
  final String text;
  final Widget child;

  @override
  State<MessageCopy> createState() => _MessageCopyState();
}

class _MessageCopyState extends State<MessageCopy> {
  bool _over = false;
  bool _focused = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) toast(context, 'Copied');
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktop || widget.text.isEmpty) return widget.child;
    final shown = _over || _focused;
    return MouseRegion(
      onEnter: (_) => setState(() => _over = true),
      onExit: (_) => setState(() => _over = false),
      child: Stack(children: [
        Padding(padding: const EdgeInsets.only(right: 32), child: widget.child),
        Positioned(
          top: 0,
          right: 0,
          width: 32,
          // Always built, so Tab reaches it; clear until the pointer or focus is on the message.
          child: Opacity(
            opacity: shown ? 1 : 0,
            alwaysIncludeSemantics: true, // clear is not gone: a screen reader finds it
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (f) => setState(() => _focused = f),
              child: Semantics(
                button: true,
                label: 'Copy message',
                onTap: _copy,
                excludeSemantics: true,
                child: IconButton(
                  tooltip: 'Copy message',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: _copy,
                  icon: const Icon(Icons.copy_all),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class NoteLine extends StatelessWidget {
  const NoteLine(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(text,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall),
      );
}

/// Consecutive tool calls in one hairline card. While any run they're listed,
/// with a button below that reveals the finished ones; once all are done the
/// card folds to a count. Tap a call for its input and output. A lone call is
/// just its row.
class ToolGroup extends StatefulWidget {
  const ToolGroup(this.calls, {super.key, this.fetchFull, this.flat = false});
  final List<ToolCall> calls;

  /// Restores a call the cache cut short.
  final Future<void> Function(ToolCall)? fetchFull;

  /// The Mac's chat, edge to edge: a full-width row, the count on the fill, a hairline above and below, no radius or side borders.
  final bool flat;
  @override
  State<ToolGroup> createState() => _ToolGroupState();
}

class _ToolGroupState extends State<ToolGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final calls = widget.calls;
    final running = calls.where((c) => !c.done).toList();
    final finished = calls.length - running.length;
    final failed = calls.where((c) => c.isError).length;
    final shown = _open || calls.length == 1 ? calls : running;
    final title = running.isEmpty
        ? '${calls.length} tool calls'
        : _open
            ? 'Hide $finished finished'
            : 'Show $finished finished';
    final toggle = Semantics(
      button: true,
      expanded: _open,
      label: [title, if (failed > 0) '$failed failed'].join(', '),
      onTap: () => setState(() => _open = !_open),
      excludeSemantics: true,
      child: InfoBar(
        dense: widget.flat,
        color: widget.flat ? k.fill : null,
        onTap: () => setState(() => _open = !_open),
        trailing: Icon(_open ? Icons.expand_more : Icons.chevron_right, size: 16, color: k.muted),
        child: Text.rich(TextSpan(style: TextStyle(fontSize: widget.flat ? kSmall : kText, fontWeight: FontWeight.w600, color: k.ink), children: [
          TextSpan(text: title),
          // Folding must not hide that something failed.
          if (failed > 0) TextSpan(text: ' · $failed failed', style: TextStyle(color: k.removed)),
        ])),
      ),
    );
    final hasToggle = calls.length > 1 && finished > 0;
    final head = toggle;
    Widget rows(List<ToolCall> list, {bool first = true}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < list.length; i++) ...[
            if (i > 0 || !first) Divider(color: k.divider),
            ToolRow(list[i], key: ValueKey(list[i].id), fetchFull: widget.fetchFull),
          ],
        ]);
    // All done: the count, and the calls fold open under it in a Reveal (its clock starts after the heavy frame; AnimatedSize's
    // runs from the frame the rows are built, and a long one ate the 200 ms). Still running: the AnimatedSize as before.
    final doneFold = hasToggle && running.isEmpty;
    final body = doneFold
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, Reveal(open: _open, child: rows(calls, first: false))])
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < shown.length; i++) ...[
              if (i > 0) Divider(color: k.divider),
              ToolRow(shown[i], key: ValueKey(shown[i].id), fetchFull: widget.fetchFull),
            ],
            if (hasToggle && running.isNotEmpty) ...[Divider(color: k.divider), head],
          ]);
    final card = widget.flat
        ? DecoratedBox(
            decoration: BoxDecoration(color: k.surface, border: Border(top: BorderSide(color: k.divider), bottom: BorderSide(color: k.divider))),
            child: body)
        : Material(
            color: k.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: k.border)),
            clipBehavior: Clip.antiAlias,
            child: body,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: doneFold ? card : AnimatedSize(duration: motionOf(context), curve: kEaseOut, alignment: Alignment.topCenter, child: card),
    );
  }
}

/// A tappable row with a fold chevron.
class _FoldRow extends StatelessWidget {
  const _FoldRow({required this.label, required this.expanded, required this.onTap, required this.child});
  final String label;
  final bool expanded;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: expanded,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: RowTile(
          minHeight: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          onTap: onTap,
          trailing: Icon(expanded ? Icons.expand_more : Icons.chevron_right, size: 16, color: Tokens.of(context).muted),
          child: child,
        ),
      );
}

/// READ src/a.ts · 212 lines, or a spinner while it runs.
class _ToolSummary extends StatelessWidget {
  const _ToolSummary(this.call);
  final ToolCall call;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final c = call;
    return Row(children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, maxWidth: 88),
        child: Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Text(c.verb,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: mono(context, size: 11, color: c.isError ? k.removed : k.muted, weight: FontWeight.w500)),
        ),
      ),
      Expanded(
        child: c.done
            ? Text(_shortPath(c.target),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: kText, color: k.ink))
            : ShimmerText(_shortPath(c.target), style: TextStyle(fontSize: kText, color: k.ink)),
      ),
      const SizedBox(width: 8),
      if (!c.done)
        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
      else
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 120),
          child: Text(c.shortResult,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: kSmall, color: c.isError ? k.removed : k.muted)),
        ),
    ]);
  }
}

/// One folded tool call.
class ToolRow extends StatefulWidget {
  const ToolRow(this.call, {super.key, this.fetchFull});
  final ToolCall call;
  final Future<void> Function(ToolCall)? fetchFull;
  @override
  State<ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<ToolRow> {
  bool _open = false;
  bool _fetching = false;

  Future<void> _toggle() async {
    setState(() => _open = !_open);
    final c = widget.call, fetch = widget.fetchFull;
    if (!_open || !c.clipped || fetch == null || _fetching) return;
    setState(() => _fetching = true);
    try {
      await fetch(c);
    } catch (_) {/* stays clipped and says so; opening it again retries */} finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final c = widget.call;
    final body = [
      _inputText(c),
      if (c.result != null && c.result!.isNotEmpty) _clip(c.result!),
      if (c.clipped && !_fetching) '… the rest is on the computer. Close and reopen this to load it.',
    ].where((x) => x.isNotEmpty).join('\n\n');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _FoldRow(
        label: '${c.name} ${c.target}, ${c.shortResult}',
        expanded: _open,
        onTap: _toggle,
        child: _ToolSummary(c),
      ),
      Reveal(
        open: _open && (_fetching || body.isNotEmpty),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_fetching) const LinearProgressIndicator(minHeight: 2),
          if (body.isNotEmpty)
            // A tap anywhere on the output folds it; a long press selects text.
            GestureDetector(
              onTap: _toggle,
              child: Container(
                color: k.termBg,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: SelectableText(body,
                    onTap: _toggle, style: mono(context, size: kCode, color: k.termFg).copyWith(height: 1.5)),
              ),
            ),
        ]),
      ),
    ]);
  }

  static String _clip(String s) => s.length > 20000 ? '${s.substring(0, 20000)}\n…' : s;

  static String _inputText(ToolCall c) => switch (c.name) {
        'Bash' => '\$ ${c.input['command'] ?? ''}',
        'Edit' => '- ${c.input['old_string'] ?? ''}\n+ ${c.input['new_string'] ?? ''}',
        'Write' => '${c.input['content'] ?? ''}'.length > 4000
            ? '${'${c.input['content']}'.substring(0, 4000)}\n…'
            : '${c.input['content'] ?? ''}',
        'Read' => '',
        _ => c.input.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
      };
}

/// "…/lib/ui/chat_screen.dart" for long paths.
String _shortPath(String s) {
  if (!s.startsWith('/') || s.length <= 42) return s;
  final parts = s.split('/');
  return parts.length <= 3 ? s : '…/${parts.sublist(parts.length - 3).join('/')}';
}

/// A file the agent wrote or edited, as a tile; tap opens it read-only.
class ArtifactTile extends StatelessWidget {
  const ArtifactTile({super.key, required this.path, required this.onOpen, this.changes});
  final String path;
  final VoidCallback onOpen;

  /// Lines added and removed.
  final (int, int)? changes;

  static String kindOf(String path) => switch (path.split('.').last.toLowerCase()) {
        'md' || 'markdown' || 'mdx' || 'txt' => 'Document',
        'html' || 'htm' => 'Page',
        'png' || 'jpg' || 'jpeg' || 'gif' || 'svg' || 'webp' => 'Image',
        _ => 'Code',
      };

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    final name = path.split('/').last;
    final ext = name.contains('.') ? '.${name.split('.').last.toLowerCase()}' : '';
    final c = changes;
    return Semantics(
      button: true,
      label: 'Open $name, ${kindOf(path)}${c == null ? '' : ', ${c.$1} lines added, ${c.$2} removed'}',
      onTap: onOpen,
      excludeSemantics: true,
      child: Panel(
        onTap: onOpen,
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: SizedBox(
          width: 148,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Row(children: [
                  // A blank page with a dashed edge and the file's extension.
                  CustomPaint(
                    painter: DashedBorder(k.faint, radius: 4, width: 1, dash: 3, gap: 2),
                    child: SizedBox(
                      width: 28,
                      height: 36,
                      child: Center(
                        child: Text(ext.length > 5 ? '' : ext,
                            style: mono(context, size: 8), maxLines: 1, overflow: TextOverflow.clip),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child:
                        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(name,
                          maxLines: 1,
                          style: TextStyle(fontSize: kSmall, fontWeight: FontWeight.w600, height: 1.3),
                          overflow: TextOverflow.ellipsis),
                      if (c != null && (c.$1 > 0 || c.$2 > 0))
                        DeltaText(c.$2 == 0 ? '+${c.$1}' : '+${c.$1} −${c.$2}')
                      else
                        Text('new · ${kindOf(path)}', style: TextStyle(fontSize: kSmall, color: k.muted, height: 1.3)),
                    ]),
                  ),
                ]),
          ),
        ),
      ),
    );
  }
}

/// Whether chat motion runs: off in tests (see [animateStatusSpinners]) and
/// when the system asks for less motion.
bool chatMotion(BuildContext context) => animateStatusSpinners && !MediaQuery.of(context).disableAnimations;

/// A new row easing into the conversation: it fades in while it grows from
/// nothing, so the messages above glide up instead of jumping.
class Appear extends StatefulWidget {
  const Appear({super.key, required this.animate, required this.child});

  /// False for history: it's simply there.
  final bool animate;
  final Widget child;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  // A new message, tens a day: under 300ms, on the app's ease-out.
  late final _c = AnimationController(vsync: this, duration: kMotion);
  late final _grow = CurvedAnimation(parent: _c, curve: kEaseOut);
  late final _fade = CurvedAnimation(parent: _c, curve: const Interval(0.2, 1, curve: kEaseOut));

  @override
  void initState() {
    super.initState();
    if (widget.animate && animateStatusSpinners) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        chatMotion(context) ? _c.forward() : _c.value = 1;
      });
    } else {
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizeTransition(
        sizeFactor: _grow,
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: _fade,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.15), end: Offset.zero).animate(_grow),
            child: widget.child,
          ),
        ),
      );
}

/// Text with a soft highlight sweeping across it, for what's running now.
class ShimmerText extends StatefulWidget {
  const ShimmerText(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  State<ShimmerText> createState() => _ShimmerTextState();
}

class _ShimmerTextState extends State<ShimmerText> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  void _sync() {
    if (chatMotion(context) && windowActive.value) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    windowActive.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    chatMotion(context) && windowActive.value ? _c.repeat() : _c.stop();
  }

  @override
  void dispose() {
    windowActive.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(widget.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.style);
    if (!_c.isAnimating) return text;
    final base = widget.style.color ?? Tokens.of(context).ink;
    return RepaintBoundary(child: AnimatedBuilder(
      animation: _c,
      builder: (context, child) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) {
          // A bright band travels left to right across dimmed text.
          final x = -0.5 + _c.value * 2;
          return LinearGradient(
            colors: [base.withValues(alpha: 0.45), base, base.withValues(alpha: 0.45)],
            stops: [(x - 0.25).clamp(0.0, 1.0), x.clamp(0.0, 1.0), (x + 0.25).clamp(0.0, 1.0)],
          ).createShader(r);
        },
        child: child,
      ),
      child: text,
    ));
  }
}

/// "Reading router.ts", "Running npm test", "Thinking": what the agent is
/// doing, from the call that's running ([running] null: between calls).
String activityLabel(ToolCall? running) {
  if (running == null) return 'Thinking';
  final what = _shortPath(running.target).split('/').last;
  final verb = switch (running.name) {
    'Read' => 'Reading',
    'Write' || 'Edit' || 'MultiEdit' || 'NotebookEdit' => 'Editing',
    'Bash' || 'BashOutput' => 'Running',
    'Grep' || 'Glob' => 'Searching',
    'WebFetch' => 'Fetching',
    'WebSearch' => 'Searching the web for',
    'Task' || 'Agent' => 'Delegating',
    'TodoWrite' => 'Planning',
    final n => 'Using ${n.split('__').last}',
  };
  return what.isEmpty || running.name == 'TodoWrite' ? verb : '$verb $what';
}

/// The agent at work, under the last message: the thinking dots and what
/// it's doing ("Editing Pricing.svelte…"), shimmering.
/// The reply being written, taken from the agent's terminal: muted italic plain text in a dashed, tinted
/// bubble with a "writing…" label. It reuses the working line's dots as its only motion.
class WritingPreview extends StatelessWidget {
  const WritingPreview(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      liveRegion: true,
      label: 'Writing: $text',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: CustomPaint(
          painter: DashedBorder(k.faint, radius: kRadius),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(color: k.muted.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(kRadius)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                ThinkingDots(color: k.added),
                const SizedBox(width: 8),
                Text('writing…', style: TextStyle(fontSize: kSmall, color: k.muted)),
              ]),
              const SizedBox(height: 6),
              Text(text, style: TextStyle(fontSize: kText, height: 1.4, fontStyle: FontStyle.italic, color: k.muted)),
            ]),
          ),
        ),
      ),
    );
  }
}

class WorkingLine extends StatelessWidget {
  const WorkingLine(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final k = Tokens.of(context);
    return Semantics(
      liveRegion: true,
      label: '$label…',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          ThinkingDots(color: k.added),
          const SizedBox(width: 8),
          Flexible(
            child: AnimatedSwitcher(
              duration: motionOf(context),
              switchInCurve: kEaseOut,
              switchOutCurve: kEaseOut.flipped,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.centerLeft, children: [...previous, if (current != null) current]),
              child: ShimmerText('$label…', key: ValueKey(label), style: TextStyle(fontSize: kText, color: k.muted)),
            ),
          ),
        ]),
      ),
    );
  }
}
