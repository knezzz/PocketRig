import 'needs_you.dart' show isNotice;
import '../api/openrig_client.dart';
import '../models.dart';

/// What the person can say back to an open row addressed to them, from its kind: `answer` (an ask), `resolve` (a row parked on them)
/// or `update` (an informational row, replied to with a new row to its sender). Null: the daemon offers nothing the app can write
/// (an approve verb here is a plain ask with no questions: the daemon's answer verb takes the person's words on it too), so there is no reply box.
/// The daemon verb that closes [i] with no reply (POST /api/mission-control/action): `dismiss` closes only an update; a notice (a
/// human-answer record, a missed call) is acknowledged with `approve`. An ask (verb `answer`) is canceled with `drop`, which does not tell
/// the agent: [dismissItem] types that line to it. A `resolve` row is a seat's own blocked task parked on the person: `drop` would cancel
/// the task, so it has no Dismiss (it is answered).
String? dismissVerb(AttentionItem i) =>
    i.kind == 'update' || i.id.startsWith('queue-update:') ? 'dismiss' : isNotice(i) ? 'approve' : i.answerVerb == 'answer' && i.queueId != null ? 'drop' : null;

/// What the asking agent is told when its question is dismissed, one line.
String dismissedLine(AttentionItem i) {
  final what = i.summary.replaceAll(RegExp(r'\s+'), ' ').trim();
  return 'The person dismissed your question${what.isEmpty ? '' : ' "${what.length > 60 ? '${what.substring(0, 60)}…' : what}"'}; carry on without an answer.';
}

/// Closes [i] with [dismissVerb]. An ask is dropped first, then the asking agent is told (the transport send, the same as typing to it):
/// if that send fails the question stays dropped and the error says the agent was not told.
Future<void> dismissItem(OpenRigClient api, AttentionItem i, String person) async {
  final verb = dismissVerb(i)!;
  if (verb == 'drop') {
    // A runner's permission ask is allowed or denied; dropping it would type a line into a seat that shows a permission dialog.
    final QueueItem? row;
    try {
      row = await api.queueItem(i.queueId!);
    } catch (e) {
      throw OpenRigException('Not dismissed: could not check the request first. $e');
    }
    if (row == null || row.tags.contains('runner-permission')) {
      throw OpenRigException(row == null ? 'Not dismissed: the request is not there any more.' : 'Not dismissed: this is a permission request; choose Allow or Deny.');
    }
  }
  await api.closeRow(verb, i.queueId!, person, revision: verb == 'drop' ? null : i.revision);
  if (verb != 'drop' || i.asker == null) return;
  try {
    await api.send(i.asker!, dismissedLine(i));
  } catch (e) {
    throw OpenRigException('Dismissed, but ${i.asker!.split('@').first} was not told: $e');
  }
}

String? replyKind(AttentionItem i) {
  if (i.queueId == null) return null;
  if (i.kind == 'update') return i.asker == null ? null : 'update';
  return switch (i.answerVerb) { 'answer' || 'approve' => 'answer', 'resolve' => 'resolve', _ => null };
}

/// The words reached [to] (their row is written) but the answer on the original row did not go: nothing more may be written for these
/// words except the same row again and then the answer. [cause] is the failure of that answer.
class AlreadyForwarded implements Exception {
  AlreadyForwarded(this.to, this.cause);
  final String to;
  final OpenRigException cause;
  @override
  String toString() => cause.message;
}

/// Writes [text] as the person's reply to [i], through the daemon's HTTP API and never into a terminal. Throws [OpenRigException] when
/// it did not go (the caller keeps the text). [opId] is made once per reply and reused by a retry (see [OpenRigClient.replyOnRow]); for
/// an update it is the new row's id, so a repeat adds no second row.
///
/// - ask or row parked on the person: POST /api/mission-control/action `answer` / `resolve`, as the app's claimed person with the primary user's authority (the daemon's audit records the unnamed primary user, asked = the person), with [revision], the row's revision as it was when the person began typing;
///   the daemon returns the reply to the asking seat's queue (or unparks it) and nudges it itself.
/// - update (no route replies to one): a new queue row from the person to the seat that sent it (POST /api/queue/create), then the
///   update is dismissed (POST /api/mission-control/action `dismiss`), so it leaves Needs you only once the reply exists.
///
/// [forwardTo]: another agent that needs the words instead of the sender. A new queue row from the person to it carries them (id
/// [opId], so a retry adds no second row), then the original is answered (or, for an update, dismissed) with "Sent to <agent>: <text>"
/// under the same revision guard, so the sender sees where it went and the row never stays open. If the row was written and the answer
/// failed, the retry sends the same row id again and then answers.
Future<void> replyToPerson(OpenRigClient api, AttentionItem i, String text, String opId, {String? revision, String? forwardTo}) async {
  final kind = replyKind(i);
  final id = i.queueId;
  if (kind == null || id == null) throw OpenRigException('This row can\'t be replied to from here.');
  final person = i.recipient ?? await api.defaultPerson();
  if (person == null) throw OpenRigException('No person is registered on this computer to reply as.');
  if (kind == 'update') {
    await api.queueCreate(id: opId, destination: forwardTo ?? i.asker!, body: forwardTo == null ? text : _forwarded(person, i, id, text), sender: person);
    try {
      await api.dismissUpdate(id, person);
    } on OpenRigException catch (e) {
      if (forwardTo != null) throw AlreadyForwarded(forwardTo, e);
      rethrow;
    }
    return;
  }
  if (forwardTo != null) {
    await api.queueCreate(id: opId, destination: forwardTo, body: _forwarded(person, i, id, text), sender: person);
    text = 'Sent to ${forwardTo.split('@').first}: $text';
  }
  try {
    await api.replyOnRow(kind, id, person, text, revision: revision, operationId: opId);
  } on OpenRigException catch (e) {
    if (forwardTo != null) throw AlreadyForwarded(forwardTo, e);
    rethrow;
  }
}

/// The row for another agent: its first line becomes the summary, so it says whose words they are and what they answer.
String _forwarded(String person, AttentionItem i, String id, String text) =>
    'From ${person.split('@').first}, re "${i.summary}" ($id):\n\n$text';

/// The other agents in the team of [asker] (session names), for the reply's "To:" picker; empty when the feed doesn't place the asker.
List<String> seatsBeside(Iterable<RigWithSeats> rigs, String? asker) {
  for (final r in rigs) {
    if (r.seats.any((s) => s.sessionName == asker)) {
      return [for (final s in r.seats) if (s.sessionName != null && s.sessionName != asker) s.sessionName!];
    }
  }
  return const [];
}
