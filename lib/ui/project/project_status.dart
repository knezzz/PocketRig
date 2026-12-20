import '../../api/openrig_client.dart';
import '../../models.dart';
import '../rig/queue_board.dart' show chosenLabel, forYou, personAsk, span, stateLine;

/// The four groups of a project's status page, in the order they are drawn.
enum StatusGroup {
  waiting('Waiting for you'),
  progress('In progress'),
  blocked('Blocked'),
  done('Done today');

  const StatusGroup(this.label);
  final String label;
}

/// One work row of a team in the project.
class StatusRow {
  StatusRow(this.team, this.q, this.group);
  final String team;
  final QueueItem q;
  final StatusGroup group;
}

String seatName(String? session) => session?.split('@').first ?? 'someone';

/// Which group [q] is in at [now], or null when it is in none (an FYI to the person, a handed-off or canceled row, a row closed before
/// today). [yours]: the asks in the person's Needs you feed; null while not known, so no ask is drawn as the person's.
StatusGroup? groupOf(QueueItem q, DateTime now, Set<String>? yours) {
  if (forYou(q, yours)) return StatusGroup.waiting;
  if (personAsk(q) || OpenRigClient.isPerson(q.destinationSession)) return null;
  switch (q.state) {
    case 'pending':
    case 'in-progress':
      return StatusGroup.progress;
    case 'blocked':
      return StatusGroup.blocked;
    case 'done':
    case 'failed':
      final at = q.updated?.toLocal();
      final today = DateTime(now.year, now.month, now.day);
      return at != null && !at.isBefore(today) ? StatusGroup.done : null;
  }
  return null;
}

/// What a blocked row waits on, in words (no reason is invented: the daemon has the gate or the row it waits on), then the row's own
/// body line when it adds something.
String blockedWords(QueueItem q, Map<String, QueueItem> byId) {
  final on = q.blockedOn;
  final String what;
  if (on == null) {
    what = 'Blocked';
  } else if (OpenRigClient.isPerson(on) || q.waitsOnPerson) {
    what = 'Waiting on you';
  } else if (on.contains(':')) {
    what = switch (on.split(':').first) {
      'external' => 'Waiting on an outside event',
      'auth' => 'Waiting on a sign-in',
      'fold' => 'Waiting on review',
      _ => 'Waiting on $on',
    };
  } else {
    what = 'Waiting on ${byId[on]?.summary ?? on}';
  }
  final body = q.body.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).firstOrNull;
  return body == null || body == q.summary || q.summary.startsWith(body) ? what : '$what · $body';
}

/// The words after the team pill.
String rowWords(StatusRow r, Map<String, QueueItem> byId, DateTime now, Set<String>? yours) {
  final q = r.q;
  switch (r.group) {
    case StatusGroup.waiting:
      return '${seatName(q.sourceSession)} asks you';
    case StatusGroup.progress:
      return q.state == 'pending' ? stateLine(q, byId, now, yours).text : seatName(q.destinationSession);
    case StatusGroup.blocked:
      return blockedWords(q, byId);
    case StatusGroup.done:
      if (q.state == 'failed') {
        final why = q.resolution?.split('\n').first.trim();
        return why == null || why.isEmpty ? 'Failed' : 'Failed: $why';
      }
      if (q.humanAnswers.isNotEmpty) {
        final label = chosenLabel(q);
        return label != null ? 'You chose $label' : 'Answered';
      }
      return '${seatName(q.destinationSession)}, done';
  }
}

/// Time in the current state, as the page writes it ("2 min", "1 h", "3 d").
String statusAge(QueueItem q, DateTime now) => span(q.updated, now);

/// The rows of [byTeam] (team name → its rows) with their groups, each group in its order: the open ones oldest first (so a row
/// does not jump as time passes), ties by id; Done today newest first.
List<StatusRow> statusRows(Map<String, List<QueueItem>> byTeam, DateTime now, Set<String>? yours) {
  final rows = [
    for (final MapEntry(:key, :value) in byTeam.entries)
      for (final q in value)
        if (groupOf(q, now, yours) case final g?) StatusRow(key, q, g)
  ];
  int byAge(StatusRow a, StatusRow b) {
    final c = (a.q.updated ?? DateTime(0)).compareTo(b.q.updated ?? DateTime(0));
    return c != 0 ? c : a.q.id.compareTo(b.q.id);
  }

  rows.sort((a, b) {
    if (a.group != b.group) return a.group.index.compareTo(b.group.index);
    return a.group == StatusGroup.done ? byAge(b, a) : byAge(a, b);
  });
  return rows;
}
