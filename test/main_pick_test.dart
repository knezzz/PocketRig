import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/models.dart';

void main() {
  tearDown(mainPicks.clear);

  List<Seat> team() => [
        for (final n in ['lead', 'dev'])
          Seat(rigId: 'r1', logicalId: n, runtime: 'claude-code', sessionName: '$n@t')
            ..hostId = 'h'
            ..teamSessions = {'lead@t', 'dev@t'},
      ]..first.isRepresentative = true;

  test('the pick wins over the representative; reset and a vanished agent fall back to it', () {
    final s = team();
    expect(s.map((x) => x.isMain), [true, false]);
    mainPicks[mainPickKey('h', 'r1')] = 'dev@t';
    expect(s.map((x) => x.isMain), [false, true]);
    mainPicks[mainPickKey('h', 'r1')] = 'gone@t';
    expect(s.map((x) => x.isMain), [true, false], reason: 'the picked agent left: the default shows, no dead entry');
    mainPicks[mainPickKey('other', 'r1')] = 'dev@t';
    expect(s.map((x) => x.isMain), [true, false], reason: 'a pick is per computer and team');
  });

  test('the pick is kept across a restart and reset by null', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final a = HostStore();
    await a.load();
    await a.setMainPick('h', 'r1', 'dev@t');
    mainPicks.clear();
    await HostStore().load();
    expect(mainPicks[mainPickKey('h', 'r1')], 'dev@t');
    await a.setMainPick('h', 'r1', null);
    mainPicks.clear();
    await HostStore().load();
    expect(mainPicks, isEmpty);
  });
}
