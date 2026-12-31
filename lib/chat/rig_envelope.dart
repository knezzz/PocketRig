/// A user turn another seat sent with `rig send`:
///
///   From: seat@rig / To: seat@rig[, ...] / Sent: 12-28 13:52Z · gen abc / --- / body / --- / ↩ Reply: rig send ...
///
/// The one parser: the chat card ([parse], strict) and the rig messages list ([parse] with strict: false) both use it.
class RigEnvelope {
  const RigEnvelope({required this.from, required this.to, required this.sent, required this.body});
  final String from;

  /// The raw To line (a fan-out send lists several, comma separated).
  final String to;
  final String sent;
  final String body;

  /// How `rig queue handoff` opens its message, before the row's own summary.
  static final _handoff = RegExp(r'^Queue handoff: \S+ - (?:check your queue\. )?(?:Summary: )?');
  bool get isHandoff => _handoff.hasMatch(body);

  /// The first line, without the handoff's fixed opening words.
  String get preview => body.replaceFirst(_handoff, '').split('\n').first;

  static final _head = RegExp(r'From: (\S+)[ \t]*\nTo: ([^\n]+)\nSent: ([^\n]*)\n---[ \t]*\n');

  /// Strict (the chat): the whole turn is the envelope, from its From line to its closing ↩ line (Reply or a daemon footer), with a body;
  /// anything else is null, so the turn stays a plain bubble and no text is dropped. Not strict (the messages list):
  /// the envelope may start anywhere in the text, and the Reply line may be missing.
  static RigEnvelope? parse(String text, {bool strict = true}) {
    if (strict) text = text.trim();
    // Strict looks at the start only: the chat asks this of every message each time its list is built.
    final m = strict ? _head.matchAsPrefix(text) as RegExpMatch? : _head.firstMatch(text);
    if (m == null) return null;
    var body = text.substring(m.end);
    // The last one: a body may quote another delivered message, reply line and all.
    final reply = body.lastIndexOf('\n---\n↩ ');
    if (strict && (reply < 0 || body.indexOf('\n', reply + 5) >= 0)) return null;
    if (reply >= 0) body = body.substring(0, reply);
    body = body.replaceAll(RegExp(r'\s*</pasted_content[^>]*>\s*$'), '').trim();
    if (strict && body.isEmpty) return null;
    return RigEnvelope(from: m[1]!, to: m[2]!, sent: m[3]!, body: body);
  }
}
