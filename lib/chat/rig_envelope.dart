/// A user turn another seat sent with `rig send`:
///
///   From: seat@rig / To: seat@rig / Sent: 12-28 13:52Z · gen abc / --- / body / --- / ↩ Reply: rig send ...
///
/// [parse] returns null unless every part is there, so a partial one stays a plain bubble and no text is dropped.
class RigEnvelope {
  const RigEnvelope(this.from, this.body);
  final String from;
  final String body;

  static final _shape = RegExp(
    r'^From: (\S+)[ \t]*\nTo: [^\n]+\nSent: [^\n]+\n---[ \t]*\n([\s\S]*?)\n---[ \t]*\n↩ Reply: [^\n]*$',
  );

  static RigEnvelope? parse(String text) {
    final m = _shape.firstMatch(text.trim());
    if (m == null) return null;
    final body = m[2]!.trim();
    return body.isEmpty ? null : RigEnvelope(m[1]!, body);
  }
}
