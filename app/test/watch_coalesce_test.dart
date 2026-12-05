import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/storage/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Lists that follow announces must not rebuild for each one: announce
/// writes are coalesced longer, user changes still show at once, and an
/// unchanged list is not emitted again.
void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase adb;
  setUp(() async {
    adb = await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() => adb.close());

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  test('a burst of announces runs the query once per coalesce', () async {
    var runs = 0;
    final sub = adb
        .watch(
          () async => [++runs],
          on: DbTopics.onlyNomad,
          coalesce: const Duration(milliseconds: 600),
        )
        .listen((_) {});
    await wait(50);
    expect(runs, 1);
    for (var i = 0; i < 10; i++) {
      adb.notify(DbTopics.nomadAnnounce);
      await wait(20);
    }
    await wait(250);
    expect(runs, 1, reason: 'still within the announce coalesce');
    await wait(500);
    expect(runs, 2);
    await sub.cancel();
  });

  test('a user change does not wait behind announces', () async {
    var runs = 0;
    final sub = adb
        .watch(
          () async => [++runs],
          on: DbTopics.onlyNomad,
          coalesce: const Duration(seconds: 5),
        )
        .listen((_) {});
    await wait(50);
    adb.notify(DbTopics.nomadAnnounce);
    await wait(10);
    adb.notify(DbTopics.onlyNomad);
    await wait(AppDatabase.watchCoalesce.inMilliseconds + 150);
    expect(runs, 2);
    await sub.cancel();
  });

  test('an equal list is not emitted again', () async {
    final seen = <List<int>>[];
    final sub = adb
        .watch(() async => [1, 2], on: DbTopics.onlyNomad)
        .listen(seen.add);
    await wait(50);
    adb.notify(DbTopics.onlyNomad);
    await wait(AppDatabase.watchCoalesce.inMilliseconds + 150);
    expect(seen, hasLength(1));
    await sub.cancel();
  });

  test('announce writes do not wake unscoped watchers', () async {
    var runs = 0;
    final sub = adb.watch(() async => ++runs).listen((_) {});
    await wait(50);
    adb.notify(DbTopics.heardAnnounce);
    await wait(AppDatabase.watchCoalesce.inMilliseconds + 150);
    expect(runs, 1);
    await sub.cancel();
  });

  test(
    'a paused listener gets no backlog: one fresh query on resume',
    () async {
      var runs = 0;
      final got = <List<int>>[];
      final sub = adb
          .watch(
            () async => [++runs],
            on: DbTopics.onlyNomad,
            coalesce: const Duration(milliseconds: 30),
          )
          .listen(got.add);
      await wait(50);
      expect(got, [
        [1],
      ]);
      sub.pause(); // e.g. the window went to the tray
      for (var i = 0; i < 20; i++) {
        adb.notify(DbTopics.onlyNomad);
        await wait(AppDatabase.watchCoalesce.inMilliseconds + 30);
      }
      expect(runs, 1, reason: 'no queries while paused');
      sub.resume();
      await wait(50);
      expect(runs, 2);
      expect(got, [
        [1],
        [2],
      ], reason: 'the latest state, not twenty queued ones');
      await sub.cancel();
    },
  );

  test('a change pending when paused is not lost', () async {
    var runs = 0;
    final sub = adb
        .watch(() async => [++runs], on: DbTopics.onlyNomad)
        .listen((_) {});
    await wait(50);
    adb.notify(DbTopics.onlyNomad);
    sub.pause(); // before the coalesce timer fired
    await wait(AppDatabase.watchCoalesce.inMilliseconds + 50);
    expect(runs, 1);
    sub.resume();
    await wait(50);
    expect(runs, 2);
    await sub.cancel();
  });
}
