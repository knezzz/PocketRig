import 'transcript.dart';

/// One image, video or file a chat made or mentions, or a claude.ai artifact it published.
/// [kind] is `image | video | file | artifact`; [ref] is the host path, or the artifact's URL (empty on the Artifact call itself:
/// the cache keeps it pending until its result names the URL). [at] is the
/// log line's time in ms since epoch.
typedef MediaHit = ({String kind, String ref, String? name, String? toolId, int at});

/// What a batch of full log lines says about media. Plain records and lists,
/// so it crosses isolates.
/// A published artifact's link. Kept identical to plugins/artifacts/artifacts.mjs `ARTIFACT_URL`, so the same text counts in both. The chat's count can be higher than the tab's:
/// the cache keeps an earlier session's artifacts, the tab reads only the current transcript.
final artifactUrl = RegExp(r'https://claude\.ai/(?:code/)?artifact/[A-Za-z0-9-]+');

/// Whether a tool call publishes an artifact: the Artifact tool (its other actions list, read or quote templates) and the
/// claude-artifacts server's. Same rule as plugins/artifacts/artifacts.mjs `publishes`.
bool publishesArtifact(String name, Map<String, Object?> input) => name == 'Artifact'
    ? (input['action'] ?? 'publish') == 'publish'
    : RegExp(r'^mcp__claude-artifacts__(publish_files|publish_version|edit_version|create_from_type)$').hasMatch(name);

typedef LogIndex = ({
  List<MediaHit> hits,
  Set<String> errorIds,
});

/// Reads media out of the full lines, before they are slimmed, so clipping
/// never hides a path. A broken line is skipped.
LogIndex indexLogLines(List<String> lines) {
  final hits = <MediaHit>[];
  final errorIds = <String>{};
  for (final line in lines) {
    // A line whose fields have unexpected types is skipped, not fatal to the batch.
    try {
      final j = decodeLogLine(line);
      if (j is! Map) continue;
      if (j['isSidechain'] == true) continue;
      final at = DateTime.tryParse(j['timestamp'] as String? ?? '')?.millisecondsSinceEpoch ?? 0;
      final cwd = j['cwd'] as String?;
      final content = (j['message'] as Map?)?['content'];
      if (content is! List) continue;
      void add(String kind, String ref, {String? name, String? toolId}) =>
          hits.add((kind: kind, ref: ref, name: name, toolId: toolId, at: at));
      void addMedia(String text, String? toolId) {
        for (final p in mediaPathsIn(text, cwd)) {
          add(isVideoPath(p) ? 'video' : 'image', p, toolId: toolId);
        }
      }

      for (final b in content.whereType<Map>()) {
        switch (b['type']) {
          case 'text' when j['type'] == 'assistant' && b['text'] is String:
            addMedia(b['text'] as String, null);
          case 'tool_use':
            final id = b['id'] as String?;
            final input = (b['input'] as Map?)?.cast<String, Object?>() ?? {};
            final call = ToolCall('', null, id: id ?? '', name: '${b['name']}', input: input);
            // A publish: pending until its result names the URL (artifacts.mjs counts only these).
            if (id != null && publishesArtifact('${b['name']}', input)) add('artifact', '', toolId: id);
            if (call.writtenPath case final p?) {
              if (!isImagePath(p) && !isVideoPath(p)) add('file', p, toolId: id);
            }
            for (final s in toolInputStrings(input)) {
              addMedia(s, id);
            }
          case 'tool_result':
            final id = b['tool_use_id'] as String?;
            final text = toolResultText(b['content']);
            if (b['is_error'] == true) {
              if (id != null) errorIds.add(id);
              continue;
            }
            // Like prose, not a tool's own: output (ls, git status) lists files the agent never looked at.
            addMedia(text, null);
            // The URL an Artifact call returned; the cache keeps it only for a pending Artifact call with this id.
            final url = artifactUrl.firstMatch(text)?[0];
            if (id != null && url != null) add('artifact', url, toolId: id);
        }
      }
    } catch (_) {}
  }
  return (hits: hits, errorIds: errorIds);
}

/// [a] then [b], as if their lines had been indexed together.
LogIndex mergeLogIndex(LogIndex a, LogIndex b) => (
      hits: [...a.hits, ...b.hits],
      errorIds: {...a.errorIds, ...b.errorIds},
    );

/// For `compute`: slim the lines for storage and index the media in them.
({List<String> slim, LogIndex index}) slimAndIndex(List<String> lines) {
  final slim = <String>[];
  for (final l in lines) {
    try {
      slim.add(slimLogLine(l));
    } catch (_) {
      slim.add(l);
    }
  }
  return (slim: slim, index: indexLogLines(lines));
}

/// The files a chat's files chip names, newest first, with their line counts: what the session wrote or edited, less images and
/// videos (Output lists those under Images). Every one is a 'file' hit of [indexLogLines] for the same lines.
List<MapEntry<String, (int, int)?>> chipFiles(ChatTranscript t) =>
    t.changedFiles.entries.where((e) => !isImagePath(e.key) && !isVideoPath(e.key)).toList().reversed.toList();
