import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig_screen.dart';

import 'golden/fixtures.dart';

void main() {
  test('which agent runs a seat: runtime and model, default when none is set, nothing without a runtime', () {
    Seat s(String? runtime, String? model) => Seat(rigId: 'r', logicalId: 'x', runtime: runtime, model: model);
    expect(seatAgentLine(s('claude-code', 'claude-opus-5-5')), 'Claude · Opus 5.5');
    expect(seatAgentLine(s('claude-code', null)), 'Claude · default');
    expect(seatAgentLine(s('codex', 'gpt-5')), 'Codex · gpt-5');
    expect(seatAgentLine(s('codex', null)), 'Codex · default');
    expect(seatAgentLine(s(null, null)), isNull);
  });

  for (final w in [390.0, 320.0]) {
    testWidgets('the rig page lists which agent runs each seat, on the row and on the graph card, at $w, without overflow', (tester) async {
      final store = await installFakes();
      tester.view.physicalSize = Size(w, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await fleet.feedFor(homelab).refresh();
      final rig = fleet.feedFor(homelab).rigs.map((r) => r.rig).firstWhere((r) => r.name == 'conveyor');
      Future<void> open(int tab) async {
        await tester.pumpWidget(MaterialApp(home: phone(store, RigScreen(rig: rig, projectName: 'app', initialTab: tab))));
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      await open(0);
      expect(find.textContaining(RegExp(r'(Claude|Codex) · '), findRichText: true), findsWidgets, reason: 'a muted agent line after the name, on the Agents list');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('impl', findRichText: true), findsWidgets, reason: 'the name stays at $w');
      await open(1);
      expect(find.textContaining(RegExp(r'(Claude|Codex) · '), findRichText: true), findsWidgets, reason: 'and on the Graph tab');
      expect(tester.takeException(), isNull);
    });
  }
}
