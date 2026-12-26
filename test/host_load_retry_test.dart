import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_rig/data/host_store.dart';
import 'package:pocket_rig/models.dart';

/// A keychain that refuses reads while [locked], as iOS does before the phone is unlocked (errSecInteractionNotAllowed).
class _Locked extends Fake implements FlutterSecureStorage {
  _Locked(this.data);
  final Map<String, String> data;
  bool locked = true;
  int writes = 0;

  @override
  Future<String?> read({required String key, IOSOptions? iOptions, AndroidOptions? aOptions, LinuxOptions? lOptions, WebOptions? webOptions, MacOsOptions? mOptions, WindowsOptions? wOptions}) async {
    if (locked) throw PlatformException(code: 'Unexpected security result code', message: 'Code: -25308');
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
    await store.save();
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
}
