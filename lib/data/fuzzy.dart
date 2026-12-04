import 'dart:typed_data';

/// A code unit's lower case, one unit in, one out, so indexes stay those of the text (`toLowerCase` of a whole
/// string can change its length, as 'İ' does). ASCII inline; others (É, Č, Š, Ž…) once each, then from [_folded].
int _lower(int c) {
  if (c < 128) return c >= 65 && c <= 90 ? c + 32 : c;
  return _folded[c] ??= switch (String.fromCharCode(c).toLowerCase()) { final l when l.length == 1 => l.codeUnitAt(0), _ => c };
}

final _folded = <int, int>{};

/// U+00C0–U+017F as their base letter: c for č and ć, s for š, d for đ (which has no decomposition); '.' keeps the
/// letter (æ, ß, œ). shortcut: Latin-1 and Latin Extended-A only; add U+1E00 on (Vietnamese) when someone needs it.
const _bases = 'aaaaaa.ceeeeiiiidnooooo.ouuuuy..aaaaaa.ceeeeiiiidnooooo.ouuuuy.y'
    'aaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiii..jjkk.llllllllllnnnnnnn..oooooo..rrrrrrssssssssttttttuuuuuuuuuuuuwwyyyzzzzzzs';

/// What a code unit matches as: its lower case, accent dropped, so c, č, Č and ć all match one another. For comparing
/// only; word starts read the text as it is.
int _key(int c) {
  if (c < 128) return c >= 65 && c <= 90 ? c + 32 : c;
  if (c >= 0xC0 && c < 0x180) {
    final b = _bases.codeUnitAt(c - 0xC0);
    if (b != 0x2E) return b;
  }
  return _lower(c);
}

/// A letter or digit: ASCII ones, and any other character with an upper and a lower case (č, É, Ж), so a letter after
/// 'č' doesn't start a word. Caseless scripts count as separators.
bool _alnum(int c) {
  if (c < 128) return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
  return _cased[c] ??= String.fromCharCode(c).toLowerCase() != String.fromCharCode(c).toUpperCase();
}

final _cased = <int, bool>{};
bool _upper(int c) => _lower(c) != c;

const _none = -1 << 30;

// Scratch rows for the scoring, reused: one ranking scores thousands of lines per keystroke.
var _a = Int32List(64), _b = Int32List(64);
const _hit = 1, _wordStart = 8, _run = 8, _gap = 1;

/// How well [query] fuzzily matches [text]: null unless the query's characters all appear in it in order (case
/// and accents ignored); higher when they run together and start words (after a separator, or a camelCase hump).
/// Runs on every palette line per keystroke, so a miss is found with a plain scan before any scoring.
int? fuzzyScore(String query, String text) {
  final m = query.length, n = text.length;
  if (m == 0) return 0;
  if (m > n) return null;
  var k = 0;
  for (var j = 0; j < n && k < m; j++) {
    if (_key(text.codeUnitAt(j)) == _key(query.codeUnitAt(k))) k++;
  }
  if (k < m) return null;

  // A word starts the text, follows a separator (anything but a letter or digit), or is an upper-case letter after a
  // lower-case one or a digit (camelCase, v2Beta, čokoladaŠuma).
  bool startsWord(int j) {
    if (j == 0) return true;
    final before = text.codeUnitAt(j - 1);
    return !_alnum(before) || (_upper(text.codeUnitAt(j)) && !_upper(before));
  }

  // best[j]: the best score with the query so far ending on text[j].
  if (_a.length < n) {
    _a = Int32List(n * 2);
    _b = Int32List(n * 2);
  }
  var best = _a, next = _b;
  for (var i = 0; i < m; i++) {
    final c = _key(query.codeUnitAt(i));
    var before = _none; // the best of best[0 .. j-2]
    for (var j = 0; j < n; j++) {
      if (i > 0 && j >= 2 && best[j - 2] > before) before = best[j - 2];
      next[j] = _none;
      // Query letter i needs i letters before it and m-i-1 after.
      if (j < i || j > n - m + i || _key(text.codeUnitAt(j)) != c) continue;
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
