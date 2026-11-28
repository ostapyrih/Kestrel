import 'dart:async';

import 'package:kestrel_rns/kestrel_rns.dart';
import 'package:test/test.dart';

import 'support/memory_interface.dart';

const _transport = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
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
}
