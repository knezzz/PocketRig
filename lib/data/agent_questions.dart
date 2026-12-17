import '../api/openrig_client.dart';
import 'core_ask.dart';

/// Where an ask stands: waiting on the person, or one of the three ways it closed.
enum AskState { open, answered, withdrawn, closed }

/// One answer row the daemon returned to an ask (`GET /api/queue/<id>` → `answers[]`): who, when, and the words.
typedef AskAnswer = ({String by, DateTime? at, String text});

/// One decision an agent sent the person through the queue (the Questions tab): a row from the agent to a person's address
/// that isn't an FYI (`humanIntent` `update`). Permission prompts and AskUserQuestion menus are not these.
class AgentAsk {
  AgentAsk({
    required this.id,
    required this.state,
    required this.summary,
    required this.body,
    required this.asker,
    required this.askedOf,
    required this.askedAt,
    required this.updatedAt,
    required this.questions,
    required this.answers,
    this.decided,
    this.tags = const [],
  });

  final String id;

  /// The daemon's state: pending, in-progress, blocked (open); done, canceled, expired, handed-off (closed).
  final String state;
  final String summary;
  final String body;

  /// The asking seat (`lead@conveyor`), and the person asked (`person@external`).
  final String asker;
  final String askedOf;
  final DateTime? askedAt;
  final DateTime? updatedAt;
  final List<CoreQuestion> questions;

  /// Question id → the chosen option id, or `{kind: typed-reply, text}`.
  final Map<String, Object?> answers;

  /// Set when the person's mode decided it for them (`delegatedDecision`): by whom, in which mode, and the labels chosen.
  final ({String by, String mode, String chose})? decided;

  /// The row's tags (a runner's permission ask has `runner-permission`: approved or denied, never replied to).
  final List<String> tags;

  /// Whether [row] (a queue list row) is an ask to a person: to a person's address, and not an FYI.
  static bool isAsk(Map<String, Object?> row) =>
      OpenRigClient.isPerson(row['destinationSession'] as String?) && row['humanIntent'] != 'update';

  /// [row] as an ask; null when it isn't one ([isAsk]).
  static AgentAsk? fromRow(Map<String, Object?> row) {
    if (!isAsk(row)) return null;
    final qs = row['humanQuestions'], ans = row['humanAnswers'], d = row['delegatedDecision'];
    ({String by, String mode, String chose})? decided;
    if (d is Map) {
      final chose = [
        if (d['choices'] is List)
          for (final c in (d['choices'] as List).whereType<Map>())
            [
              if (c['options'] is List)
                for (final o in (c['options'] as List).whereType<Map>())
                  if (o['id'] == c['chosen']) '${o['label'] ?? o['id']}'
            ].firstOrNull ?? '${c['chosen']}'
      ].join(', ');
      decided = (by: '${d['decidedBy'] ?? ''}', mode: '${d['modeName'] ?? ''}', chose: chose);
    }
    return AgentAsk(
      id: '${row['qitemId']}',
      state: '${row['state'] ?? ''}',
      summary: '${row['summary'] ?? ''}',
      body: '${row['body'] ?? ''}',
      asker: '${row['sourceSession'] ?? ''}',
      askedOf: '${row['destinationSession'] ?? ''}',
      askedAt: DateTime.tryParse('${row['tsCreated'] ?? ''}'),
      updatedAt: DateTime.tryParse('${row['tsUpdated'] ?? ''}'),
      questions: [
        if (qs is List)
          for (final q in qs.whereType<Map>()) CoreQuestion.fromJson(q.cast<String, Object?>())
      ],
      answers: ans is Map ? ans.cast<String, Object?>() : const {},
      decided: decided,
      tags: [if (row['tags'] is List) for (final t in row['tags'] as List) '$t'],
    );
  }

  /// Open while pending, in progress or blocked. Closed: answered when it has answers or a decision made for the person;
  /// else withdrawn when the agent canceled or handed it off, else closed with no answer this computer knows of.
  AskState get status => switch (state) {
        'pending' || 'in-progress' || 'blocked' => AskState.open,
        _ when decided != null || answers.isNotEmpty => AskState.answered,
        'canceled' || 'handed-off' => AskState.withdrawn,
        _ => AskState.closed,
      };

  /// What was chosen for each answered question, in order: an option's label, or the typed words in quotes.
  List<String> get choices => [
        for (final q in questions)
          if (answers[q.id] case final a?)
            a is Map ? '"${a['text'] ?? ''}"' : (q.options.where((o) => o.id == a).firstOrNull?.label ?? '$a')
      ];

  /// The folded row's second line. [by] is who answered, when the detail read says ([answer]); [me] is the person this app
  /// answers as. Who answered is named only when known: a seat or another app user can fill the answers too.
  String line2({String? by, String? me, AskAnswer? replied}) {
    // A reply in words on a row with no questions is recorded as an answer row, not on this one: 'Replied · 14:02 · the words'.
    if (replied != null && status != AskState.open && answers.isEmpty && decided == null) {
      final at = replied.at?.toLocal();
      return ['Replied', if (at != null) '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}', replied.text].join(' · ');
    }
    switch (status) {
      case AskState.open:
        return questions.length > 1 ? '${questions.length} questions' : (questions.firstOrNull?.text ?? summary);
      case AskState.withdrawn:
        return 'Withdrawn before an answer';
      case AskState.closed:
        return 'Closed. No answer recorded on this computer';
      case AskState.answered:
        if (decided case final d?) return 'Decided for you by ${_name(d.by)} in ${d.mode}: ${d.chose}';
        final who = by == null ? null : _who(by, me);
        final typed = questions.length == 1 && answers[questions.first.id] is Map;
        if (typed) return who == null ? 'Replied: ${choices.first}' : '$who replied: ${choices.first}';
        final chose = who == null ? 'Chose ${choices.join(', ')}' : '$who chose ${choices.join(', ')}';
        return questions.length > 1 ? '${questions.length} questions. $chose' : chose;
    }
  }

  /// "You" for the person this app answers as; else their name.
  static String _who(String address, String? me) => address == me ? 'You' : _name(address);

  /// An address's name: `sam@external` → sam, `lead@conveyor` → lead.
  static String _name(String address) => address.split('@').first;

  /// "Answered by you, Dec 13 at 19:02, 17 min after it asked", or who withdrew or closed it and when: the unfolded row's last
  /// line. [answer] is the first answer row the detail read returned; [closedBy] and [closedAt] the closing transition's.
  String whenLine({AskAnswer? answer, String? me, String? closedBy, DateTime? closedAt}) {
    final at = answer?.at ?? closedAt ?? updatedAt;
    final when = at == null ? '' : ', ${_date(at.toLocal())}';
    final after = at != null && askedAt != null && status == AskState.answered ? ', ${_span(at.difference(askedAt!))} after it asked' : '';
    return switch (status) {
      AskState.answered when decided != null => 'Decided for you by ${_name(decided!.by)} in ${decided!.mode}$when$after',
      AskState.answered when answer == null => 'Answered$when$after',
      AskState.answered => 'Answered by ${_who(answer!.by, me).replaceFirst('You', 'you')}$when$after',
      AskState.withdrawn => 'Withdrawn$when',
      AskState.closed => 'Closed${closedBy == null ? '' : ' by ${_name(closedBy)}'}$when',
      AskState.open => 'Asked$when',
    };
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String _date(DateTime t) =>
      '${_months[t.month - 1]} ${t.day} at ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  static String _span(Duration d) => d.inMinutes < 60
      ? '${d.inMinutes} min'
      : d.inHours < 48
          ? '${d.inHours} h'
          : '${d.inDays} days';
}

/// The asks [rows] holds, newest first; open ones before closed ones ([AgentAsk.status]).
List<AgentAsk> asksOf(Iterable<Map<String, Object?>> rows) {
  final asks = [for (final r in rows) if (AgentAsk.fromRow(r) case final a?) a];
  int at(AgentAsk a) => (a.askedAt ?? DateTime(0)).millisecondsSinceEpoch;
  return [
    ...asks.where((a) => a.status == AskState.open).toList()..sort((a, b) => at(b).compareTo(at(a))),
    ...asks.where((a) => a.status != AskState.open).toList()..sort((a, b) => at(b).compareTo(at(a))),
  ];
}

/// The answer rows in a `GET /api/queue/<id>` reply, oldest first.
List<AskAnswer> answersOf(Object? detail) => [
      if (detail is Map && detail['answers'] is List)
        for (final a in (detail['answers'] as List).whereType<Map>())
          (by: '${a['by'] ?? ''}', at: DateTime.tryParse('${a['at'] ?? ''}'), text: '${a['text'] ?? ''}')
    ];
