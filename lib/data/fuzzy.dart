import 'dart:typed_data';

/// ASCII-only lowering: one code unit in, one out, so indexes into the lowered text stay those of the text
/// (`toLowerCase` can change a string's length, as 'İ' does).
int _lower(int c) => c >= 65 && c <= 90 ? c + 32 : c;
bool _alnum(int c) => (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c > 127;
bool _upper(int c) => c >= 65 && c <= 90;
bool _lowerCase(int c) => c >= 97 && c <= 122;

const _none = -1 << 30;

// Scratch rows for the scoring, reused: one ranking scores thousands of lines per keystroke.
var _a = Int32List(64), _b = Int32List(64);
const _hit = 1, _wordStart = 8, _run = 8, _gap = 1;

/// How well [query] fuzzily matches [text]: null unless the query's characters all appear in it in order (case
/// ignored); higher when they run together and start words (after a separator, or a camelCase hump).
/// Runs on every palette line per keystroke, so a miss is found with a plain scan before any scoring.
int? fuzzyScore(String query, String text) {
  final m = query.length, n = text.length;
  if (m == 0) return 0;
  if (m > n) return null;
  var k = 0;
  for (var j = 0; j < n && k < m; j++) {
    if (_lower(text.codeUnitAt(j)) == _lower(query.codeUnitAt(k))) k++;
  }
  if (k < m) return null;

  bool startsWord(int j) {
    if (j == 0) return true;
    final before = text.codeUnitAt(j - 1);
    return !_alnum(before) || (_upper(text.codeUnitAt(j)) && _lowerCase(before));
  }

  // best[j]: the best score with the query so far ending on text[j].
  if (_a.length < n) {
    _a = Int32List(n * 2);
    _b = Int32List(n * 2);
  }
  var best = _a, next = _b;
  for (var i = 0; i < m; i++) {
    final c = _lower(query.codeUnitAt(i));
    var before = _none; // the best of best[0 .. j-2]
    for (var j = 0; j < n; j++) {
      if (i > 0 && j >= 2 && best[j - 2] > before) before = best[j - 2];
      next[j] = _none;
      // Query letter i needs i letters before it and m-i-1 after.
      if (j < i || j > n - m + i || _lower(text.codeUnitAt(j)) != c) continue;
      final hit = _hit + (startsWord(j) ? _wordStart : 0);
      if (i == 0) {
        next[j] = hit - (j > 0 ? 1 : 0);
        continue;
      }
      final run = j > 0 && best[j - 1] != _none ? best[j - 1] + _run : _none;
      final gap = before == _none ? _none : before - _gap;
      final from = run > gap ? run : gap;
      if (from != _none) next[j] = from + hit;
    }
    final t = best;
    best = next;
    next = t;
  }
  var top = _none;
  for (var j = 0; j < n; j++) {
    if (best[j] > top) top = best[j];
  }
  return top == _none ? null : top;
}
