import '../models.dart' show AttentionItem;

/// One structured question an agent put to the person (OpenRig's Core app job, `GET /api/apps/v1/needs-me`).
class CoreAsk {
  CoreAsk({
    required this.requestId,
    required this.asker,
    required this.body,
    required this.revision,
    required this.episodeKey,
    required this.questions,
    required this.answers,
    required this.forms,
    this.unsupportedReason,
    this.askedPerson,
  });

  /// The person it was addressed to (`askedPerson`, or the feed's `recipient`), when known.
  final String? askedPerson;

  final String requestId;

  /// The asking seat's address (`lead@conveyor`).
  final String asker;
  final String body;

  /// The daemon's opaque `decisionRevision`, sent back with an answer.
  final String? revision;
  final String? episodeKey;
  final List<CoreQuestion> questions;

  /// questionId → the chosen option id, or `{kind: typed-reply, text}`.
  final Map<String, Object?> answers;

  /// What the daemon takes for it: `option`, `typed-reply`. Empty when it can't be answered.
  final List<String> forms;

  /// Why it can't be answered (`request_stale`), shown read-only.
  final String? unsupportedReason;

  /// The first question with no answer yet: the one an answer is bound to.
  CoreQuestion? get next => questions.where((q) => !answers.containsKey(q.id)).firstOrNull;
  bool get answerable => unsupportedReason == null && forms.isNotEmpty && next != null;

  /// What the daemon holds as the answer: each question's option label or the typed words.
  String get answerText => [
        for (final q in questions)
          if (answers[q.id] case final a?)
            a is Map ? '${a['text'] ?? ''}' : (q.options.where((o) => o.id == a).firstOrNull?.label ?? '$a')
      ].join(' · ');

  /// When it was asked, read from the queue item's id (`qitem-<UTC yyyymmddhhmmss>-…`): the answer carries no time.
  DateTime? get askedAt {
    final t = RegExp(r'^qitem-(\d{8})(\d{6})-').firstMatch(requestId);
    final at = t == null ? null : DateTime.tryParse('${t[1]}T${t[2]}Z');
    // The parser rolls an impossible date over (month 13 is next January): read it back, and drop one that moved.
    return at != null && at.toIso8601String().replaceAll(RegExp(r'[-:T]'), '').startsWith('${t![1]}${t[2]}') ? at : null;
  }

  /// The Core app answered with no content for it (`unsupported_request_kind`: a plain ask with no questions; `source_unavailable`): no
  /// body, no asker. Nothing of it may be drawn as the ask, and its code is never text for a person: the host feed's own item stands.
  bool get noContent => asker.isEmpty && body.isEmpty && const {'unsupported_request_kind', 'source_unavailable'}.contains(unsupportedReason);

  /// The seat's name without the rig: `lead`.
  String get who => asker.split('@').first;

  /// [i]'s questions from the attention feed alone, read-only (no answer forms): what the Inbox shows while the Core app
  /// can't read the request itself (no person registered, no credential, an older daemon). Null when it has no questions.
  static CoreAsk? fromAttention(AttentionItem i) => i.requestId == null || i.humanQuestions.isEmpty
      ? null
      : fromJson({
          'requestId': i.requestId,
          'asker': i.asker ?? '',
          'body': i.summary,
          'decisionRevision': i.revision,
          'questions': i.humanQuestions,
          'humanAnswers': i.humanAnswers,
          'askedPerson': i.recipient,
        });

  static CoreAsk? fromJson(Map<String, Object?> j) {
    final id = j['requestId'];
    if (id is! String) return null;
    final ans = j['answer'];
    final qs = j['questions'];
    final answers = j['humanAnswers'];
    return CoreAsk(
      requestId: id,
      asker: j['asker'] is String ? j['asker'] as String : '',
      body: j['body'] is String ? j['body'] as String : '',
      revision: j['decisionRevision'] as String?,
      episodeKey: j['episodeKey'] as String?,
      questions: [
        if (qs is List)
          for (final q in qs.whereType<Map>()) CoreQuestion.fromJson(q.cast<String, Object?>())
      ],
      answers: answers is Map ? answers.cast<String, Object?>() : const {},
      forms: ans is Map && ans['forms'] is List ? [for (final f in ans['forms'] as List) '$f'] : const [],
      unsupportedReason: j['unsupportedReason'] as String?,
      askedPerson: j['askedPerson'] as String?,
    );
  }
}

class CoreQuestion {
  CoreQuestion(this.id, this.text, this.options);
  final String id;
  final String text;
  /// [recommended]: the asker's own pick (`options[].recommended`), shown as the card's one filled button.
  final List<({String id, String label, bool recommended})> options;

  /// The option the asker recommends, if it marked one.
  ({String id, String label, bool recommended})? get recommended => options.where((o) => o.recommended).firstOrNull;

  static CoreQuestion fromJson(Map<String, Object?> j) => CoreQuestion(
        '${j['id']}',
        '${j['question'] ?? ''}',
        [
          if (j['options'] is List)
            for (final o in (j['options'] as List).whereType<Map>())
              (id: '${o['id']}', label: '${o['label'] ?? o['id']}', recommended: o['recommended'] == true)
        ],
      );
}
