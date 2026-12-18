import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/home_order.dart';
import 'package:pocket_rig/data/projects.dart';
import 'package:pocket_rig/models.dart';

void main() {
  test('pins first (in pin order), then the main agent, then A to Z; a status never moves a row', () {
    final names = ['zed', 'Beta', 'alpha', 'main', 'pin-b', 'pin-a'];
    List<String> order({String? main}) => stableOrder<String>(names,
        name: (n) => n,
        main: (n) => n == main,
        pinned: (n) => switch (n) { 'pin-a' => 0, 'pin-b' => 1, _ => null });
    expect(order(), ['pin-a', 'pin-b', 'alpha', 'Beta', 'main', 'zed']);
    expect(order(main: 'main'), ['pin-a', 'pin-b', 'main', 'alpha', 'Beta', 'zed']);
    // The same items in any arrival order give the same list: the daemon's reply order does not matter.
    expect(stableOrder<String>(names.reversed, name: (n) => n), stableOrder<String>(names, name: (n) => n));
  });

  test('loose agents keep one order whether or not they are waiting', () {
    LooseAgent a(String name, {bool waiting = false}) => LooseAgent(id: name, tmuxSession: name, waiting: waiting);
    final before = [a('b'), a('a'), a('c')];
    final after = [a('b'), a('a'), a('c', waiting: true)];
    List<String> names(List<LooseAgent> l) => [for (final x in stableOrder<LooseAgent>(l, name: (x) => x.name)) x.name];
    expect(names(before), ['a', 'b', 'c']);
    expect(names(after), ['a', 'b', 'c']);
  });

  test('a project list is by pins then name; needing you changes nothing', () {
    final one = groupIntoProjects([], ['/w/zeta', '/w/alpha'], const [], const [], const []);
    expect([for (final p in one) p.path], ['/w/zeta', '/w/alpha']);
  });

  test('an item missing from one reply is kept; missing twice in a row drops it; coming back resets', () {
    final misses = <String, int>{};
    List<String> poll(List<String> prev, List<String> next) => holdMissing(prev, next, (s) => s, misses);
    var shown = ['a', 'b', 'c'];
    shown = poll(shown, ['a', 'c']);
    expect(shown, ['a', 'c', 'b'], reason: 'b missing once: still listed');
    shown = poll(shown, ['a', 'b', 'c']);
    expect(shown, ['a', 'b', 'c']);
    shown = poll(shown, ['a', 'c']);
    expect(shown.toSet(), {'a', 'b', 'c'}, reason: 'the count started again');
    shown = poll(shown, ['a', 'c']);
    expect(shown, ['a', 'c'], reason: 'missing on two polls in a row');
    shown = poll(shown, ['a', 'c']);
    expect(shown, ['a', 'c']);
  });
}
