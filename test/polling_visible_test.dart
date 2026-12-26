import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/ui/common.dart';

import 'golden/fixtures.dart';

class _Probe extends StatefulWidget {
  const _Probe(this.loads);
  final List<int> loads;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with Polling {
  @override
  Future<void> load() async => widget.loads.add(DateTime.now().millisecondsSinceEpoch);

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('a screen under a hidden tab reads nothing, then once when it shows; a shown one polls as before', (tester) async {
    final store = await installFakes();
    final loads = <int>[];
    Widget tree(bool shown) => AppScope(store: store, child: MaterialApp(home: TickerMode(enabled: shown, child: _Probe(loads))));
    await tester.pumpWidget(tree(false));
    await tester.pump(const Duration(seconds: 12));
    expect(loads, isEmpty, reason: 'neither the first read nor the 5 s polls happen while hidden');
    await tester.pumpWidget(tree(true));
    await tester.pump();
    await tester.pump();
    expect(loads.length, 1, reason: 'the read it missed is made when it shows');
    await tester.pumpWidget(tree(false));
    await tester.pumpWidget(tree(true));
    await tester.pump();
    await tester.pump();
    expect(loads.length, 1, reason: 'hiding and showing again with nothing missed reads nothing');
    await tester.pump(const Duration(seconds: 11));
    expect(loads.length, greaterThanOrEqualTo(3), reason: 'shown: the 5 s poll runs');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
