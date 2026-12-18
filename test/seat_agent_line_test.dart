import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/fleet.dart';
import 'package:pocket_rig/models.dart';
import 'package:pocket_rig/ui/rig_screen.dart';

import 'golden/fixtures.dart';

void main() {
  test('which agent runs a seat: runtime and model, default when none is set, nothing without a runtime', () {
    Seat s(String? runtime, String? model) => Seat(rigId: 'r', logicalId: 'x', runtime: runtime, model: model);
    expect(seatAgentLine(s('claude-code', 'claude-opus-5-5')), 'Opus 5.5');
    expect(seatAgentLine(s('claude-code', null)), 'Claude');
    expect(seatAgentLine(s('codex', 'gpt-5')), 'gpt-5');
    expect(seatAgentLine(s('codex', null)), 'Codex');
    expect(seatAgentLine(s(null, null)), isNull);
  });

  test('the model it last answered with wins over the configured one; default only when neither is known', () {
    Map<String, Object?> node(Object? observed, String? model) => {
          'rigId': 'r', 'logicalId': 'x', 'runtime': 'claude-code', 'model': model, if (observed != null) 'modelObservation': observed,
        };
    Map<String, Object?> obs(String status, String? model) =>
        {'status': status, 'model': model, 'source': 'claude-assistant-response', 'observedAt': '2026-12-18T10:00:00Z', 'generation': 3, 'reason': null};
    expect(seatAgentLine(Seat.fromJson(node(obs('observed', 'claude-opus-5-5'), null))), 'Opus 5.5');
    expect(seatAgentLine(Seat.fromJson(node(obs('observed', 'claude-sonnet-5-5'), 'claude-opus-5-5'))), 'Sonnet 5.5', reason: 'observed beats configured');
    expect(seatAgentLine(Seat.fromJson(node(obs('unknown', null)..['reason'] = 'not-running', 'claude-haiku-5-5'))), 'Haiku 5.5', reason: 'unknown: the configured one');
    expect(seatAgentLine(Seat.fromJson(node(obs('unknown', 'claude-opus-5-5'), null))), 'Claude', reason: 'a model is only read when observed');
    expect(seatAgentLine(Seat.fromJson(node(null, null))), 'Claude');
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
      // At 320 the row's meter leaves no room for name + model whole, so the model is not there (never cut).
      if (w > 320) expect(find.textContaining(RegExp(r'Opus 5\.5|Sonnet 5\.5|gpt-5'), findRichText: true), findsWidgets, reason: 'a muted agent line after the name, on the Agents list');
      expect(tester.takeException(), isNull);
      expect(find.textContaining('impl', findRichText: true), findsWidgets, reason: 'the name stays at $w');
      await open(1);
      if (w > 320) expect(find.textContaining(RegExp(r'Opus 5\.5|Sonnet 5\.5|gpt-5'), findRichText: true), findsWidgets, reason: 'and on the Graph tab');
      expect(tester.takeException(), isNull);
    });
  }
}
