import 'dart:async';
import 'dart:typed_data';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import '../../reticulum/test/support/memory_interface.dart';

const _transport = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
);

void main() {
  test('two devices direct sync publishes and receives messages', () async {
    final (ia, ib) = MemoryInterface.pair();
    final rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    final rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();

    final routerA = await LxmRouter.start(rnsA, keyA);
    final routerB = await LxmRouter.start(rnsB, keyB);

    final devA = GroupDevice.of(keyA, name: 'deviceA', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'deviceB', platform: 'test');

    final stateA = GroupState.create(devA)..devices.put(devB);
    final stateB = GroupState.create(devA)..devices.put(devB);
    final sharedKey = stateA.currentKey;
    stateB.chain[1] = sharedKey;

    final receivedRecordsB = <SyncRecord>[];
    final syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
      onRecord: (r) async {
        receivedRecordsB.add(r);
      },
    );

    addTearDown(() async {
      await syncA.stop();
      await syncB.stop();
      await routerA.stop();
      await routerB.stop();
      await rnsA.stop();
      await rnsB.stop();
    });

    await syncA.start();
    await syncB.start();

    syncA.rememberSiblings();
    syncB.rememberSiblings();

    await routerA.announce();
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(rnsA.transport.hasPath(devB.lxmfAddress), isTrue);
    expect(rnsB.transport.hasPath(devA.lxmfAddress), isTrue);

    final seq = await syncA.publish(SyncKind.messages, {'text': 'hello world'});
    expect(seq, 1);

    for (var i = 0; i < 50; i++) {
      if (receivedRecordsB.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    expect(receivedRecordsB, isNotEmpty);
    expect(receivedRecordsB.first.kind, SyncKind.messages);
    expect((receivedRecordsB.first.data as Map)['text'], 'hello world');
  });

  test('a large targeted record goes directly (attachment bytes)', () async {
    final (ia, ib) = MemoryInterface.pair();
    final rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    final rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();

    final routerA = await LxmRouter.start(rnsA, keyA);
    final routerB = await LxmRouter.start(rnsB, keyB);

    final devA = GroupDevice.of(keyA, name: 'deviceA', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'deviceB', platform: 'test');

    final stateA = GroupState.create(devA)..devices.put(devB);
    final stateB = GroupState.create(devA)..devices.put(devB);
    final sharedKey = stateA.currentKey;
    stateB.chain[1] = sharedKey;

    final receivedRecordsB = <SyncRecord>[];
    final syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
      onRecord: (r) async {
        receivedRecordsB.add(r);
      },
    );

    addTearDown(() async {
      await syncA.stop();
      await syncB.stop();
      await routerA.stop();
      await routerB.stop();
      await rnsA.stop();
      await rnsB.stop();
    });

    await syncA.start();
    await syncB.start();

    syncA.rememberSiblings();
    syncB.rememberSiblings();

    await routerA.announce();
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(rnsA.transport.hasPath(devB.lxmfAddress), isTrue);
    expect(rnsB.transport.hasPath(devA.lxmfAddress), isTrue);

    final bytes =
        Uint8List.fromList(List.generate(200 * 1024, (i) => i & 0xff));
    await syncA.publishTargeted(
      SyncKind.attachment,
      {'hash': 'ab' * 32, 'pos': 0, 'b': bytes},
      [devB.id],
      fallback: false,
    );
    for (var i = 0; i < 200; i++) {
      if (receivedRecordsB.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(receivedRecordsB, hasLength(1));
    final r = receivedRecordsB.single;
    expect(r.kind, SyncKind.attachment);
    expect(r.seq, 0, reason: 'outside the sequence');
    expect((r.data! as Map)['b'], bytes);
  });

  test('missed records are pulled in one batch after a head', () async {
    final (ia, ib) = MemoryInterface.pair();
    final rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    final rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();

    final routerA = await LxmRouter.start(rnsA, keyA);
    final routerB = await LxmRouter.start(rnsB, keyB);

    final devA = GroupDevice.of(keyA, name: 'deviceA', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'deviceB', platform: 'test');

    final stateA = GroupState.create(devA)..devices.put(devB);
    final stateB = GroupState.create(devA)..devices.put(devB);
    final sharedKey = stateA.currentKey;
    stateB.chain[1] = sharedKey;

    final receivedRecordsB = <SyncRecord>[];
    final syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
      onRecord: (r) async {
        receivedRecordsB.add(r);
      },
    );

    addTearDown(() async {
      await syncA.stop();
      await syncB.stop();
      await routerA.stop();
      await routerB.stop();
      await rnsA.stop();
      await rnsB.stop();
    });

    await syncA.start();
    await syncB.start();

    syncA.rememberSiblings();
    syncB.rememberSiblings();

    await routerA.announce();
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(rnsA.transport.hasPath(devB.lxmfAddress), isTrue);
    expect(rnsB.transport.hasPath(devA.lxmfAddress), isTrue);

    // Three records B never receives (sent to nobody), then A's head.
    for (var i = 1; i <= 3; i++) {
      await syncA.publish(SyncKind.messages, {'text': 'm$i'}, to: const []);
    }
    expect(receivedRecordsB, isEmpty);
    await syncA.announceHead();

    for (var i = 0; i < 100; i++) {
      if (receivedRecordsB.length >= 3) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(
      [for (final r in receivedRecordsB) (r.data as Map)['text']],
      ['m1', 'm2', 'm3'],
    );
    expect([for (final r in receivedRecordsB) r.seq], [1, 2, 3]);
  });

  test('a message behind a lost record is applied at once, the gap later',
      () async {
    final (ia, ib) = MemoryInterface.pair();
    final rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    final rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();

    final routerA = await LxmRouter.start(rnsA, keyA);
    final routerB = await LxmRouter.start(rnsB, keyB);

    final devA = GroupDevice.of(keyA, name: 'deviceA', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'deviceB', platform: 'test');

    final stateA = GroupState.create(devA)..devices.put(devB);
    final stateB = GroupState.create(devA)..devices.put(devB);
    final sharedKey = stateA.currentKey;
    stateB.chain[1] = sharedKey;

    final receivedRecordsB = <SyncRecord>[];
    final syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
      onRecord: (r) async {
        receivedRecordsB.add(r);
      },
    );

    addTearDown(() async {
      await syncA.stop();
      await syncB.stop();
      await routerA.stop();
      await routerB.stop();
      await rnsA.stop();
      await rnsB.stop();
    });

    await syncA.start();
    await syncB.start();

    syncA.rememberSiblings();
    syncB.rememberSiblings();

    await routerA.announce();
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(rnsA.transport.hasPath(devB.lxmfAddress), isTrue);
    expect(rnsB.transport.hasPath(devA.lxmfAddress), isTrue);

    // seq 1 is lost (sent to nobody); seq 2, a message, reaches B.
    await syncA.publish(SyncKind.read, {'peer': 'x'}, to: const []);
    await syncA.publish(SyncKind.messages, {'text': 'late'});

    for (var i = 0; i < 100; i++) {
      if (receivedRecordsB.length >= 2) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // the message first (not held back by the gap), then the pulled seq 1,
    // and the message is not applied a second time
    expect([for (final r in receivedRecordsB) r.seq], [2, 1]);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(receivedRecordsB, hasLength(2));
  });

  test('sync without pre-existing path recovers and delivers', () async {
    final (ia, ib) = MemoryInterface.pair();
    final rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    final rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();

    final routerA = await LxmRouter.start(rnsA, keyA);
    final routerB = await LxmRouter.start(rnsB, keyB);

    final devA = GroupDevice.of(keyA, name: 'deviceA', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'deviceB', platform: 'test');

    final stateA = GroupState.create(devA)..devices.put(devB);
    final stateB = GroupState.create(devA)..devices.put(devB);
    final sharedKey = stateA.currentKey;
    stateB.chain[1] = sharedKey;

    final receivedRecordsB = <SyncRecord>[];
    final syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
      onRecord: (r) async {
        receivedRecordsB.add(r);
      },
    );

    addTearDown(() async {
      await syncA.stop();
      await syncB.stop();
      await routerA.stop();
      await routerB.stop();
      await rnsA.stop();
      await rnsB.stop();
    });

    await syncA.start();
    await syncB.start();

    syncA.rememberSiblings();
    syncB.rememberSiblings();

    expect(rnsA.transport.hasPath(devB.lxmfAddress), isFalse);

    // Device A publishes a message
    final seq = await syncA.publish(SyncKind.messages, {'text': 'no path yet'});
    expect(seq, 1);

    await Future<void>.delayed(const Duration(milliseconds: 100));

    // Now B announces
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    // Wait for B to receive
    for (var i = 0; i < 40; i++) {
      if (receivedRecordsB.isNotEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    expect(receivedRecordsB, isNotEmpty);
  });

  testBackfill();
}

class _TestSource implements BackfillSource {
  @override
  Future<BackfillBatch> read(String? phase, int cursor) async {
    if (phase == null || phase == 'items') {
      if (cursor == 0) {
        return BackfillBatch(
          phase: 'items',
          items: ['item1', 'item2'],
          nextPhase: 'items',
          nextCursor: 2,
          total: 3,
        );
      } else {
        return BackfillBatch(
          phase: 'items',
          items: ['item3'],
          nextPhase: null,
          nextCursor: 3,
          total: 3,
        );
      }
    }
    return BackfillBatch(phase: phase, items: const []);
  }
}

class _TestSink implements BackfillSink {
  final items = <Object?>[];
  @override
  Future<void> apply(String phase, List<Object?> newItems) async {
    items.addAll(newItems);
  }
}

void testBackfill() {
  test('two devices backfill end to end', () async {
    final (ia, ib) = MemoryInterface.pair();
    final rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    final rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();

    final routerA = await LxmRouter.start(rnsA, keyA);
    final routerB = await LxmRouter.start(rnsB, keyB);

    final devA = GroupDevice.of(keyA, name: 'deviceA', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'deviceB', platform: 'test');

    final stateA = GroupState.create(devA)..devices.put(devB);
    final stateB = GroupState.create(devA)..devices.put(devB);
    final sharedKey = stateA.currentKey;
    stateB.chain[1] = sharedKey;

    final syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
    );
    final syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
    );

    final sinkB = _TestSink();
    final backfillA = DeviceBackfill(
      sync: syncA,
      storage: MemoryStorage(),
      source: _TestSource(),
    );
    final backfillB = DeviceBackfill(
      sync: syncB,
      storage: MemoryStorage(),
      sink: sinkB,
      retry: const Duration(milliseconds: 500),
    );

    addTearDown(() async {
      await backfillA.stop();
      await backfillB.stop();
      await syncA.stop();
      await syncB.stop();
      await routerA.stop();
      await routerB.stop();
      await rnsA.stop();
      await rnsB.stop();
    });

    await syncA.start();
    await syncB.start();
    await backfillA.init();
    await backfillB.init();

    syncA.rememberSiblings();
    syncB.rememberSiblings();

    await routerA.announce();
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    await backfillB.start(from: devA.id);

    for (var i = 0; i < 50; i++) {
      if (backfillB.progress.done) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    expect(backfillB.progress.done, isTrue);
    expect(sinkB.items, ['item1', 'item2', 'item3']);
    // the finished pull is remembered: A is not pulled from again
    expect(backfillB.pulledFrom, {devA.id});
    expect(backfillB.nextPull(prefer: devA.id), isNull);
    expect(await backfillB.pullNext(), isFalse);
  });
}
