import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/data/fleet.dart' show RigView, fleet;
import 'package:pocket_rig/main.dart';
import 'package:pocket_rig/models.dart';

/// A keychain that refuses reads while [locked], as iOS does before the phone is unlocked (errSecInteractionNotAllowed).
class _Locked extends Fake implements FlutterSecureStorage {
  _Locked(this.data);
  final Map<String, String> data;
  bool locked = true;
  Object? failWith;
  int writes = 0;
  int reads = 0;

  @override
  Future<String?> read({required String key, IOSOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, MacOsOptions? mOptions, WindowsOptions? wOptions}) async {
    reads++;
    if (failWith != null) throw failWith!;
    if (locked) throw PlatformException(code: 'Unexpected security result code', message: 'Code: -25308', details: -25308);
    return data[key];
  }

  @override
  Future<void> write({required String key, required String? value, IOSOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, MacOsOptions? mOptions, WindowsOptions? wOptions}) async {
    writes++;
    data[key] = value!;
  }
}

void main() {
  final lab = Host(id: 'a', name: 'lab', address: 'lab.ts.net', sshUser: 'me', privateKeyPem: 'PEM');

  test('a read refused while locked does not throw or save an empty list; the next try shows the saved computers', () async {
    final kc = _Locked({'pocketrig.hosts.v1': jsonEncode([lab.toJson()])});
    final store = HostStore(storage: kc);
    await store.load();
    expect(store.hosts, isEmpty);
    expect(store.loaded, isFalse);
    await expectLater(store.save(), throwsA(isA<StateError>()));
    expect(kc.writes, 0, reason: 'an unread list must not overwrite the saved one');

    kc.locked = false; // the person unlocks and the app comes back to the front
    await store.reloadIfNeeded();
    expect(store.loaded, isTrue);
    expect([for (final h in store.hosts) h.name], ['lab']);
    store.dispose();
  });

  test('a loaded store does not read again on resume', () async {
    final kc = _Locked({})..locked = false;
    final store = HostStore(storage: kc);
    await store.load();
    kc.locked = true;
    await store.reloadIfNeeded();
    expect(store.loaded, isTrue);
    store.dispose();
  });

  test('a change made while the list is unread is refused with a message, and nothing is written', () async {
    final kc = _Locked({'pocketrig.hosts.v1': jsonEncode([lab.toJson()])});
    final store = HostStore(storage: kc);
    await store.load();
    await expectLater(store.upsert(Host(id: 'b', name: 'new', address: 'x', sshUser: 'me', privateKeyPem: 'P')), throwsA(isA<StateError>()));
    await store.setMainPick('h', 'r', 's');
    await store.setRigViews({'k': 'all'});
    expect(kc.writes, 0);
    expect(store.all, isEmpty, reason: 'the refused host was not kept in memory either');
    store.dispose();
  });

  test('a damaged list or any keychain error but the locked phone is surfaced in loadError, not retried, and a resume does not read again', () async {
    final kc = _Locked({})..locked = false;
    kc.failWith = const FormatException('bad json');
    final store = HostStore(storage: kc);
    await store.load();
    expect(store.loaded, isFalse);
    expect(store.loadError, isA<FormatException>());
    expect(store.retryScheduled, isFalse);
    kc.failWith = PlatformException(code: 'x', details: -128); // the Mac's Deny on the keychain dialog
    await store.load();
    expect(store.retryScheduled, isFalse, reason: 'another keychain error would raise the dialog every 5 s');
    final reads = kc.reads;
    await store.reloadIfNeeded(); // the Mac fires resume on every window focus
    expect(kc.reads, reads, reason: 'a resume must not read again after a Deny');
    kc.failWith = PlatformException(code: 'x', details: -25308);
    await store.load();
    expect(store.retryScheduled, isTrue, reason: 'the locked phone is retried');
    store.dispose();
  });

  testWidgets('a late load brings the saved Details/Tiles picks in, so the first pick does not overwrite them', (tester) async {
    final kc = _Locked({'pocketrig.hosts.v1': '[]', 'pocketrig.rigViews.v1': jsonEncode({'t': 'all'})});
    final store = HostStore(storage: kc);
    await tester.runAsync(store.load);
    await tester.pumpWidget(PocketRigApp(store: store, deepLinks: false));
    expect(fleet.viewOf('t', true, start: RigView.collapsed), RigView.collapsed);
    kc.locked = false;
    await tester.runAsync(store.reloadIfNeeded);
    await tester.pump();
    expect(fleet.viewOf('t', true, start: RigView.collapsed), RigView.all);
    await tester.pumpWidget(const SizedBox());
    store.dispose();
  });
}
