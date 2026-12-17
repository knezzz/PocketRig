import '../api/openrig_client.dart';
import '../models.dart';

/// What the person can say back to an open row addressed to them, from its kind: `answer` (an ask), `resolve` (a row parked on them)
/// or `update` (an informational row, replied to with a new row to its sender). Null: the daemon offers nothing the app can write
/// (an approve verb here is a plain ask with no questions: the daemon's answer verb takes the person's words on it too), so there is no reply box.
String? replyKind(AttentionItem i) {
  if (i.queueId == null) return null;
  if (i.kind == 'update') return i.asker == null ? null : 'update';
  return switch (i.answerVerb) { 'answer' || 'approve' => 'answer', 'resolve' => 'resolve', _ => null };
}

/// Writes [text] as the person's reply to [i], through the daemon's HTTP API and never into a terminal. Throws [OpenRigException] when
/// it did not go (the caller keeps the text). [opId] is made once per reply and reused by a retry (see [OpenRigClient.replyOnRow]); for
/// an update it is the new row's id, so a repeat adds no second row.
///
/// - ask or row parked on the person: POST /api/mission-control/action `answer` / `resolve`, as the app's claimed person with the primary user's authority (the daemon's audit records the unnamed primary user, asked = the person), with [revision], the row's revision as it was when the person began typing;
///   the daemon returns the reply to the asking seat's queue (or unparks it) and nudges it itself.
/// - update (no route replies to one): a new queue row from the person to the seat that sent it (POST /api/queue/create), then the
///   update is dismissed (POST /api/mission-control/action `dismiss`), so it leaves Needs you only once the reply exists.
Future<void> replyToPerson(OpenRigClient api, AttentionItem i, String text, String opId, {String? revision}) async {
  final kind = replyKind(i);
  final id = i.queueId;
  if (kind == null || id == null) throw OpenRigException('This row can\'t be replied to from here.');
  final person = i.recipient ?? await api.defaultPerson();
  if (person == null) throw OpenRigException('No person is registered on this computer to reply as.');
  if (kind == 'update') {
    await api.queueCreate(id: opId, destination: i.asker!, body: text, sender: person);
    await api.dismissUpdate(id, person);
    return;
  }
  await api.replyOnRow(kind, id, person, text, revision: revision, operationId: opId);
}
