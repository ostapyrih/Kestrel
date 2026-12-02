import 'dart:async';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import '../../reticulum/test/support/memory_interface.dart';

const _transport = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
);

class _Sink implements BackfillSink {
  @override
  Future<void> apply(String phase, List<Object?> items) async {}
}

void main() {
  test('a failed request is visible and retried', () async {
    final (interface, _) = MemoryInterface.pair();
    final rns = await Reticulum.start(
      ReticulumConfig(interfaces: [interface], transport: _transport),
    );
    final ownKey = await Identity.generate();
    final siblingKey = await Identity.generate();
    final router = await LxmRouter.start(rns, ownKey);
    final own = GroupDevice.of(
      ownKey,
      name: 'own',
      platform: 'test',
    );
    final sibling = GroupDevice.of(
      siblingKey,
      name: 'sibling',
      platform: 'test',
    );
    final state = GroupState.create(own)..devices.put(sibling);
    state.chain.clear();
    final sync = DeviceSync(
      rns: rns,
      router: router,
      deviceKey: ownKey,
      state: state,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final backfill = DeviceBackfill(
      sync: sync,
      storage: MemoryStorage(),
      sink: _Sink(),
      retry: const Duration(milliseconds: 10),
    );

    addTearDown(() async {
      await backfill.stop();
      await sync.stop();
      await router.stop();
      await rns.stop();
    });

    await backfill.init();
    await backfill.start(from: sibling.id);
    await backfill.flush();

    expect(backfill.progress.active, isTrue);
    expect(backfill.progress.issue, BackfillIssue.requestFailed);

    await Future<void>.delayed(const Duration(milliseconds: 30));
    await backfill.flush();

    expect(backfill.progress.retries, greaterThan(0));
    expect(backfill.progress.active, isTrue);
    expect(backfill.progress.issue, BackfillIssue.requestFailed);
  });

  test('prefers online siblings when picking backfill source', () async {
    final (interface, _) = MemoryInterface.pair();
    final rns = await Reticulum.start(
      ReticulumConfig(interfaces: [interface], transport: _transport),
    );
    final ownKey = await Identity.generate();
    final key1 = await Identity.generate();
    final key2 = await Identity.generate();
    final router = await LxmRouter.start(rns, ownKey);
    final own = GroupDevice.of(ownKey, name: 'own', platform: 'test');
    final d1 = GroupDevice.of(key1, name: 'd1', platform: 'test');
    final d2 = GroupDevice.of(key2, name: 'd2', platform: 'test');
    final sorted = [d1, d2]..sort((a, b) => a.id.compareTo(b.id));
    final offlineFirst = sorted.first;
    final onlineSecond = sorted.last;
    final state = GroupState.create(own)
      ..devices.put(d1)
      ..devices.put(d2);
    final sync = DeviceSync(
      rns: rns,
      router: router,
      deviceKey: ownKey,
      state: state,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final storage = MemoryStorage();
    final backfill = DeviceBackfill(
      sync: sync,
      storage: storage,
      sink: _Sink(),
      isOnline: (id) => id == onlineSecond.id,
    );

    addTearDown(() async {
      await backfill.stop();
      await sync.stop();
      await router.stop();
      await rns.stop();
    });

    await backfill.init();
    await backfill.start();
    await backfill.flush();

    final saved = await storage.read('sync/backfill');
    expect(saved?['from'], onlineSecond.id);
    expect(backfill.progress.active, isTrue);
    expect(offlineFirst.id, isNot(onlineSecond.id));
  });

  test('stops immediately with noSibling when no sibling is online', () async {
    final (interface, _) = MemoryInterface.pair();
    final rns = await Reticulum.start(
      ReticulumConfig(interfaces: [interface], transport: _transport),
    );
    final ownKey = await Identity.generate();
    final siblingKey = await Identity.generate();
    final router = await LxmRouter.start(rns, ownKey);
    final own = GroupDevice.of(ownKey, name: 'own', platform: 'test');
    final sibling =
        GroupDevice.of(siblingKey, name: 'sibling', platform: 'test');
    final state = GroupState.create(own)..devices.put(sibling);
    final sync = DeviceSync(
      rns: rns,
      router: router,
      deviceKey: ownKey,
      state: state,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final backfill = DeviceBackfill(
      sync: sync,
      storage: MemoryStorage(),
      sink: _Sink(),
      isOnline: (_) => false,
    );

    addTearDown(() async {
      await backfill.stop();
      await sync.stop();
      await router.stop();
      await rns.stop();
    });

    await backfill.init();
    await backfill.start();
    await backfill.flush();

    expect(backfill.progress.active, isFalse);
    expect(backfill.progress.issue, BackfillIssue.noSibling);
  });

  test('a run that stopped by itself resumes later, a cancelled one does not',
      () async {
    final (interface, _) = MemoryInterface.pair();
    final rns = await Reticulum.start(
      ReticulumConfig(interfaces: [interface], transport: _transport),
    );
    final ownKey = await Identity.generate();
    final siblingKey = await Identity.generate();
    final router = await LxmRouter.start(rns, ownKey);
    final own = GroupDevice.of(ownKey, name: 'own', platform: 'test');
    final sibling =
        GroupDevice.of(siblingKey, name: 'sibling', platform: 'test');
    final state = GroupState.create(own)..devices.put(sibling);
    final sync = DeviceSync(
      rns: rns,
      router: router,
      deviceKey: ownKey,
      state: state,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final storage = MemoryStorage();
    DeviceBackfill make() => DeviceBackfill(
          sync: sync,
          storage: storage,
          sink: _Sink(),
          isOnline: (_) => false,
        );
    final backfill = make();
    addTearDown(() async {
      await backfill.stop();
      await sync.stop();
      await router.stop();
      await rns.stop();
    });

    await backfill.init();
    await backfill.start();
    await backfill.flush();
    expect(backfill.progress.issue, BackfillIssue.noSibling);
    expect(backfill.resumable, isTrue);

    // survives an app restart (same storage)
    final again = make();
    await again.init();
    expect(again.resumable, isTrue);
    await again.stop();

    await backfill.cancel();
    expect(backfill.resumable, isFalse);
    final third = make();
    await third.init();
    expect(third.resumable, isFalse);
    await third.stop();
  });
}
