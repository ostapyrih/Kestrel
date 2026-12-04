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

/// Two devices of one group over an in-memory link.
class _Pair {
  late Reticulum rnsA, rnsB;
  late Identity keyA, keyB;
  late LxmRouter routerA, routerB;
  late GroupState stateA, stateB;
  late DeviceSync syncA, syncB;
  final removedA = <String>[];
  final removedB = <String>[];

  String get idA => toHex(keyA.hash);
  String get idB => toHex(keyB.hash);

  Future<void> start() async {
    final (ia, ib) = MemoryInterface.pair();
    rnsA = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _transport),
    );
    rnsB = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _transport),
    );
    keyA = await Identity.generate();
    keyB = await Identity.generate();
    routerA = await LxmRouter.start(rnsA, keyA);
    routerB = await LxmRouter.start(rnsB, keyB);
    final devA = GroupDevice.of(keyA, name: 'A', platform: 'test');
    final devB = GroupDevice.of(keyB, name: 'B', platform: 'test');
    stateA = GroupState.create(devA)..devices.put(devB);
    stateB = GroupState.decode(stateA.encode())!;
    syncA = DeviceSync(
      rns: rnsA,
      router: routerA,
      deviceKey: keyA,
      state: stateA,
      store: KestrelSyncStore(MemoryStorage()),
      onRemoved: (by) async => removedA.add(by),
    );
    syncB = DeviceSync(
      rns: rnsB,
      router: routerB,
      deviceKey: keyB,
      state: stateB,
      store: KestrelSyncStore(MemoryStorage()),
      onRemoved: (by) async => removedB.add(by),
    );
    await syncA.start();
    await syncB.start();
    syncA.rememberSiblings();
    syncB.rememberSiblings();
    await routerA.announce();
    await routerB.announce();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  Future<void> stop() async {
    await syncA.stop();
    await syncB.stop();
    await routerA.stop();
    await routerB.stop();
    await rnsA.stop();
    await rnsB.stop();
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  late _Pair p;
  setUp(() async {
    p = _Pair();
    await p.start();
  });
  tearDown(() => p.stop());

  test('a removed device is told, under the key it still has', () async {
    final epoch = p.stateA.epoch;
    await p.syncA.removeDevice(p.idB);
    await _until(() => p.removedB.isNotEmpty);
    expect(p.removedB, [p.idA]);
    expect(p.stateA.devices.isActive(p.idB), isFalse);
    expect(p.stateA.epoch, isNot(epoch), reason: 'the key rotated');
    expect(p.removedA, isEmpty);
  });

  test('a device that leaves is removed by the one that stays', () async {
    final epoch = p.stateA.epoch;
    expect(await p.syncB.leave(), 1, reason: 'reached the sibling');
    await _until(() => !p.stateA.devices.isActive(p.idB));
    expect(p.stateA.devices.isActive(p.idB), isFalse);
    expect(p.stateA.epoch, isNot(epoch), reason: 'the key rotated');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(p.removedB, isEmpty, reason: 'it left by itself: not told again');
  });

  test('a removed record in the sequence (not targeted) is ignored', () async {
    await p.syncA.publish(SyncKind.removed, {'by': p.idA});
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(p.removedB, isEmpty);
  });
}
