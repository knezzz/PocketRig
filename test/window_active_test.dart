import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/main.dart' show watchWindowActive;
import 'package:pocket_rig/ui/theme.dart';

void main() {
  testWidgets('the Mac window reports its key status on the channel and windowActive follows (the app and the demo both call watchWindowActive)',
      (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    watchWindowActive();
    addTearDown(() => windowActive.value = true);
    Future<void> send(bool active) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'dev.pocketrig/window', const StandardMethodCodec().encodeMethodCall(MethodCall('active', active)), (_) {});
    await send(false);
    expect(windowActive.value, isFalse);
    await send(true);
    expect(windowActive.value, isTrue);
  });
}
