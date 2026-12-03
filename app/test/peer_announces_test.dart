import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A busy network announces thousands of peers. Writing them must not wake
/// every database watcher, and screens read a bounded slice.
void main() {
  setUpAll(sqfliteFfiInit);

  test('peer writes wake only peer watchers', () async {
    final adb = await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    final repo = Repo(adb);
    var unscoped = 0;
    var peerRuns = 0;
    final a = repo.watch(() async => ++unscoped).listen((_) {});
    final b = repo
        .watch(() async => ++peerRuns, on: DbTopics.onlyPeers)
        .listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final unscopedBefore = unscoped;
    final peerBefore = peerRuns;
    for (var i = 0; i < 5; i++) {
      await repo.upsertPeer(i.toRadixString(16).padLeft(32, '0'));
    }
    await Future<void>.delayed(Repo.watchCoalesce * 4);
    expect(unscoped, unscopedBefore);
    expect(peerRuns, greaterThan(peerBefore));
    await a.cancel();
    await b.cancel();
  });

  test('peers(limit) returns the most recent ones', () async {
    final adb = await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    final repo = Repo(adb);
    for (var i = 0; i < 40; i++) {
      await repo.upsertPeer(i.toRadixString(16).padLeft(32, '0'));
    }
    expect(await repo.peers(limit: 30), hasLength(30));
    expect(await repo.peers(), hasLength(40));
    final one = await repo.peer(1.toRadixString(16).padLeft(32, '0'));
    expect(one, isNotNull);
    expect(await repo.peer('f' * 32), isNull);
  });

  test('a batch of peers is one write and one notification', () async {
    final adb = await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    final repo = Repo(adb);
    final seen = <Set<String>?>[];
    final sub = adb.changes.listen(seen.add);
    await repo.upsertPeers([
      for (var i = 0; i < 500; i++)
        (
          hash: i.toRadixString(16).padLeft(32, '0'),
          displayName: 'p$i',
          stampCost: null,
          hops: 1,
        ),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(seen, [DbTopics.onlyPeers]);
    expect(await repo.peers(), hasLength(500));
    await sub.cancel();
  });
}
