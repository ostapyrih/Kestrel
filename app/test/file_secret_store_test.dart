import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/node/identity_store.dart';

/// Counts reads, like the keychain prompts it stands for.
class _CountingStore extends MemorySecretStore {
  final Map<String, int> reads = {};
  bool deny = false;

  @override
  Future<String?> read(String key) {
    reads[key] = (reads[key] ?? 0) + 1;
    if (deny) throw Exception('user denied access');
    return super.read(key);
  }
}

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('secrets');
    file = File('${dir.path}/${FileSecretStore.fileName}');
  });
  tearDown(() => dir.delete(recursive: true));

  test('round trip, persisted across instances', () async {
    final a = FileSecretStore(file);
    expect(await a.read('k'), isNull);
    await a.write('k', 'v');
    await a.write('empty', '');
    final b = FileSecretStore(file);
    expect(await b.read('k'), 'v');
    expect(await b.read('empty'), '');
  });

  test('file is readable by the owner only', () async {
    await FileSecretStore(file).write('k', 'v');
    final mode = (await file.stat()).mode & 0x1ff;
    expect(mode, 0x180); // 0600
  }, skip: Platform.isWindows ? 'no POSIX file modes' : false);

  test('copies old keychain items once, then never asks again', () async {
    final old = _CountingStore()..data['g'] = 'G';
    final a = FileSecretStore(file, migrateFrom: old);
    expect(await a.read('g'), 'G');
    expect(await a.read('missing'), isNull);
    expect(await a.read('g'), 'G');
    expect(await a.read('missing'), isNull);
    expect(old.reads, {'g': 1, 'missing': 1});

    // next launch: nothing is read from the keychain
    final b = FileSecretStore(file, migrateFrom: old);
    expect(await b.read('g'), 'G');
    expect(await b.read('missing'), isNull);
    expect(old.reads, {'g': 1, 'missing': 1});
  });

  test('concurrent reads ask the keychain once per key', () async {
    final old = _CountingStore()..data['g'] = 'G';
    final a = FileSecretStore(file, migrateFrom: old);
    final r = await Future.wait([a.read('g'), a.read('g'), a.read('g')]);
    expect(r, ['G', 'G', 'G']);
    expect(old.reads['g'], 1);
  });

  test('a denied keychain read is retried, never replaced', () async {
    final old = _CountingStore()
      ..data['g'] = 'G'
      ..deny = true;
    await expectLater(
      FileSecretStore(file, migrateFrom: old).read('g'),
      throwsException,
    );
    old.deny = false;
    expect(await FileSecretStore(file, migrateFrom: old).read('g'), 'G');
  });

  test('a written key is not looked up in the keychain', () async {
    final old = _CountingStore()..data['g'] = 'old';
    final a = FileSecretStore(file, migrateFrom: old);
    await a.write('g', 'new');
    expect(await FileSecretStore(file, migrateFrom: old).read('g'), 'new');
    expect(old.reads, isEmpty);
  });

  test('identity survives the move from the keychain', () async {
    final old = MemorySecretStore();
    final id = await IdentityStore(old).loadOrCreate();
    final moved = await IdentityStore(FileSecretStore(file, migrateFrom: old))
        .loadOrCreate();
    expect(moved.hash, id.hash);
  });
}
