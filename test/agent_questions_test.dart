import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/agent_questions.dart';

// The Questions tab's rows, from /api/queue/list rows: which rows are asks, how each closed, and the folded row's line.

Map<String, Object?> _row(String id,
        {String state = 'pending',
        String to = 'person@external',
        String? intent,
        List<Map<String, Object?>>? questions,
        Map<String, Object?> answers = const {},
        Map<String, Object?>? decided,
        String at = '2026-12-13T18:45:00.000Z'}) =>
    {
      'qitemId': id,
      'state': state,
      'sourceSession': 'lead@conveyor',
      'destinationSession': to,
      'humanIntent': intent,
      'summary': 'Ask $id',
      'body': 'Which card for the staging tests?',
      'tsCreated': at,
      'tsUpdated': '2026-12-13T19:02:00.000Z',
      'humanQuestions': questions ?? [_q('card')],
      'humanAnswers': answers,
      'delegatedDecision': decided,
    };

Map<String, Object?> _q(String id, {String text = 'Which card?'}) => {
      'id': id,
      'question': text,
      'options': [
        {'id': 'sandbox', 'label': 'Use the sandbox key', 'recommended': true},
        {'id': 'live', 'label': 'Use the live key'},
      ]
    };

AgentAsk _ask(Map<String, Object?> row) => AgentAsk.fromRow(row)!;

void main() {
  test('an ask is a row to a person that is not an FYI; a row to a seat or an update is not', () {
    expect(AgentAsk.isAsk(_row('a')), isTrue);
    expect(AgentAsk.isAsk(_row('b', to: 'human@kernel')), isTrue);
    expect(AgentAsk.isAsk(_row('c', intent: 'decision')), isTrue);
    expect(AgentAsk.isAsk(_row('d', intent: 'update')), isFalse, reason: 'an FYI is no question');
    expect(AgentAsk.isAsk(_row('e', to: 'impl@conveyor')), isFalse, reason: 'work between seats');
  });

  test('open, answered, withdrawn, closed with no answer: from the state and what the row holds', () {
    for (final s in ['pending', 'in-progress', 'blocked']) {
      expect(_ask(_row('o', state: s)).status, AskState.open, reason: s);
    }
    expect(_ask(_row('a', state: 'done', answers: {'card': 'sandbox'})).status, AskState.answered);
    expect(_ask(_row('w', state: 'canceled')).status, AskState.withdrawn);
    expect(_ask(_row('h', state: 'handed-off')).status, AskState.withdrawn);
    expect(_ask(_row('c', state: 'done')).status, AskState.closed, reason: 'done with no answer this computer holds');
    expect(_ask(_row('x', state: 'expired')).status, AskState.closed);
    // An open ask with the first of two questions answered is still open.
    expect(_ask(_row('p', questions: [_q('a'), _q('b')], answers: {'a': 'sandbox'})).status, AskState.open);
  });

  test('the folded line: you or someone else chose, replied, several questions, decided for you, withdrawn, closed', () {
    const me = 'person@external';
    final chose = _ask(_row('1', state: 'done', answers: {'card': 'sandbox'}));
    expect(chose.line2(me: me), 'Chose Use the sandbox key', reason: 'who answered is unknown until the detail read');
    expect(chose.line2(by: me, me: me), 'You chose Use the sandbox key');
    expect(chose.line2(by: 'sam@external', me: me), 'sam chose Use the sandbox key', reason: 'the answer row names sam');
    expect(chose.line2(), 'Chose Use the sandbox key', reason: 'no one assumed: a seat or another app user can answer too');

    final typed = _ask(_row('2', state: 'done', answers: {
      'card': {'kind': 'typed-reply', 'text': 'maxRetries, default 3'}
    }));
    expect(typed.line2(me: me), 'Replied: "maxRetries, default 3"');

    final two = _ask(_row('3',
        state: 'done',
        questions: [_q('a'), _q('b')],
        answers: {'a': 'sandbox', 'b': 'live'}));
    expect(two.line2(me: me), '2 questions. Chose Use the sandbox key, Use the live key');

    final decided = _ask(_row('4', state: 'done', decided: {
      'decidedBy': 'lead@conveyor',
      'modeName': 'Auto',
      'choices': [
        {
          'options': [
            {'id': 'sandbox', 'label': 'Use the sandbox key'}
          ],
          'chosen': 'sandbox'
        }
      ]
    }));
    expect(decided.status, AskState.answered);
    expect(decided.line2(me: me), 'Decided for you by lead in Auto: Use the sandbox key');

    expect(_ask(_row('5', state: 'canceled')).line2(me: me), 'Withdrawn before an answer');
    expect(_ask(_row('6', state: 'done')).line2(me: me), 'Closed. No answer recorded on this computer');
  });

  test('the unfolded when-line: who answered, when, and how long after it asked', () {
    final a = _ask(_row('1', state: 'done', answers: {'card': 'sandbox'}));
    final at = DateTime.utc(2026, 12, 13, 19, 2);
    final local = at.toLocal();
    final hm = '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    expect(a.whenLine(answer: (by: 'person@external', at: at, text: 'Use the sandbox key'), me: 'person@external'),
        'Answered by you, Dec ${local.day} at $hm, 17 min after it asked');
    expect(a.whenLine(answer: (by: 'sam@external', at: at, text: ''), me: 'person@external'), startsWith('Answered by sam, '));
    expect(_ask(_row('2', state: 'canceled')).whenLine(closedAt: at), startsWith('Withdrawn, Dec '));
  });

  test('asksOf: open ones first, then closed, each newest first; non-asks dropped', () {
    final asks = asksOf([
      _row('old-open', at: '2026-12-11T10:00:00Z'),
      _row('new-done', state: 'done', answers: {'card': 'live'}, at: '2026-12-13T10:00:00Z'),
      _row('new-open', at: '2026-12-12T10:00:00Z'),
      _row('old-done', state: 'canceled', at: '2026-12-10T10:00:00Z'),
      _row('fyi', intent: 'update'),
    ]);
    expect([for (final a in asks) a.id], ['new-open', 'old-open', 'new-done', 'old-done']);
  });

  test('answersOf reads the detail\'s answer rows', () {
    final a = answersOf({
      'answers': [
        {'by': 'person@external', 'at': '2026-12-13T19:02:00Z', 'text': 'Use the sandbox key'}
      ]
    });
    expect(a.single.by, 'person@external');
    expect(a.single.at, DateTime.utc(2026, 12, 13, 19, 2));
    expect(answersOf(null), isEmpty);
  });
}
