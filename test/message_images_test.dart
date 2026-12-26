import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart' show isDesktop;
import 'package:pocket_rig/ui/full_message.dart';
import 'package:pocket_rig/ui/theme.dart' show buildTheme, Tokens;

void main() {
  testWidgets('agent text loads no image by itself: http, file and data images draw their alt text', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Tokens.dark, Brightness.dark),
      home: const Scaffold(
        body: MessageText('![remote](https://example.com/a.png)\n\n![local](file:///etc/hosts)\n\n![inline](data:image/png;base64,AAAA)'),
      ),
    ));
    expect(find.byType(Image), findsNothing);
    for (final alt in ['[remote]', '[local]', '[inline]']) {
      expect(find.text(alt, findRichText: true), findsOneWidget);
    }
  });

  testWidgets('on the Mac the message is one selection area', (tester) async {
    isDesktop = true;
    addTearDown(() => isDesktop = false);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Tokens.dark, Brightness.dark), home: const Scaffold(body: MessageText('# a\n\nb'))));
    expect(find.byType(SelectionArea), findsOneWidget);
  });
}
