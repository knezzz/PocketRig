import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Whether the phone graph's hint ('Tap a seat…') has been shown: once ever, kept in a small file next to the app's other data
/// (where there is no such folder, as in tests, for the run only).
bool _seen = false;
bool _loaded = false;

Future<File?> _file() async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return null; // tests keep it in memory
  try {
    return File('${(await getApplicationSupportDirectory()).path}/graph-hint-seen');
  } catch (_) {
    return null;
  }
}

/// True once the hint has been shown, now or in an earlier run.
Future<bool> graphHintSeen() async {
  if (!_loaded) {
    _loaded = true;
    try {
      final f = await _file();
      if (f != null && await f.exists()) _seen = true;
    } catch (_) {}
  }
  return _seen;
}

Future<void> markGraphHintSeen() async {
  _seen = true;
  try {
    await (await _file())?.writeAsString('1');
  } catch (_) {}
}

/// For tests: the hint has not been shown yet.
void forgetGraphHint() {
  _seen = false;
  _loaded = true;
}
