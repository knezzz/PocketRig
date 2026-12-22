import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';

void main() {
  test('a Claude model id reads as its name whatever runtime the seat carries; another runtime\'s id stays', () {
    Seat seat({String? runtime, String? model}) => Seat(rigId: 'r', logicalId: 'a', runtime: runtime, model: model);
    expect(seatModelLabel(seat(runtime: 'claude-code', model: 'claude-opus-5-5')), 'Opus 5.5');
    expect(seatModelLabel(seat(model: 'claude-opus-5-5')), 'Opus 5.5', reason: 'no runtime word: not the raw id');
    expect(seatModelLabel(seat(model: 'claude-sonnet-5-5'), short: true), 'Sonnet');
    expect(seatModelLabel(seat(runtime: 'codex', model: 'gpt-5')), 'gpt-5');
  });
}
