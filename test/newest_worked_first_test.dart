import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/models.dart';

void main() {
  test('stopped things list newest real work first, no time last, then by name', () {
    final t = DateTime(2026, 12, 24, 12);
    final items = [
      ('b-none', null),
      ('a-none', null),
      ('old', t.subtract(const Duration(days: 2))),
      ('new', t),
    ];
    final got = newestWorkedFirst(items, (i) => i.$2, (i) => i.$1).map((i) => i.$1);
    expect(got, ['new', 'old', 'a-none', 'b-none']);
  });
}
