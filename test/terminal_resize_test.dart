import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/terminal/terminal_link.dart';
import 'package:pocket_rig/terminal/transport.dart';
import 'package:xterm/xterm.dart';

import 'golden/fixtures.dart';

/// The window follows the terminal's size once it has held still: a panel or the sidebar animating the terminal's width must not
/// reflow tmux every frame.
void main() {
  Future<(List<String>, Terminal, TerminalLink)> link() async {
    final resizes = <String>[];
    debugOpenTerminal = (h, t) async => _Recording(resizes);
    final terminal = Terminal(maxLines: 100);
    final l = (await connectTerminal(homelab, SeatTarget('conveyor', seatFromFixture('r-conveyor', 'lead')), terminal,
        onInput: (_) {}, alive: () => true, onError: (_) {}))!;
    return (resizes, terminal, l);
  }

  testWidgets('many size changes in a row (an animation) send one resize, the last, once the size has settled', (tester) async {
    final (resizes, terminal, l) = (await tester.runAsync(link))!;
    expect(resizes, hasLength(1), reason: 'the first size goes at once');
    resizes.clear();
    for (var w = 120; w >= 100; w -= 4) {
      terminal.resize(w, 30); // a frame of the animation
      await tester.pump(const Duration(milliseconds: 16)); // the test clock, not the real one: no load can stretch it
    }
    expect(resizes, isEmpty, reason: 'nothing while it is still moving');
    await tester.pump(TerminalLink.resizeSettle + const Duration(milliseconds: 60));
    expect(resizes, ['100x30'], reason: 'one resize with the final size: none is lost');
    await tester.runAsync(l.close);
  });

  testWidgets('a size change that stays is sent after the settle time, and closing cancels a pending one', (tester) async {
    final (resizes, terminal, l) = (await tester.runAsync(link))!;
    resizes.clear();
    terminal.resize(90, 20);
    await tester.pump(TerminalLink.resizeSettle + const Duration(milliseconds: 60));
    expect(resizes, ['90x20']);
    terminal.resize(70, 20);
    await tester.runAsync(l.close);
    await tester.pump(TerminalLink.resizeSettle + const Duration(milliseconds: 60));
    expect(resizes, ['90x20'], reason: 'a closed link sends nothing');
    terminal.resize(60, 20); // a late size change after the close (a dispose, a reconnect) starts no timer either
    await tester.pump(TerminalLink.resizeSettle + const Duration(milliseconds: 60));
    expect(resizes, ['90x20'], reason: 'nothing after the close');
  });
}

class _Recording extends FakeTerminal {
  _Recording(this.resizes) : super('view');
  final List<String> resizes;
  @override
  void resize(int cols, int rows) => resizes.add('${cols}x$rows');
}
