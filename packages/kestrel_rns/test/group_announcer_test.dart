import 'dart:typed_data';

import 'package:kestrel_rns/kestrel_rns.dart';
import 'package:test/test.dart';

import 'support/it_support.dart' show until;
import 'support/memory_interface.dart';

/// Two devices of one group on a link that delivers announces only: no data
/// packet ever arrives. Presence and the announcer election must still
/// converge, because an announce is flooded and needs no path.
const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  perHopTimeout: Duration(milliseconds: 300),
);

bool _notAnnounce(Uint8List raw) {
  final p = Packet.tryUnpack(raw);
  return p == null || p.packetType != Packet.typeAnnounce;
}

void main() {
  test('presence and election converge from announces alone', () async {
    final (ia, ib) = MemoryInterface.pair();
    ia.dropFilter = _notAnnounce;
    ib.dropFilter = _notAnnounce;
    final a = await Reticulum.start(
        ReticulumConfig(interfaces: [ia], transport: _fast));
    final b = await Reticulum.start(
        ReticulumConfig(interfaces: [ib], transport: _fast));
    addTearDown(a.stop);
    addTearDown(b.stop);

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();
    final stateA = GroupState.create(
      GroupDevice.of(keyA, name: 'A', platform: 'linux'),
    );
    stateA.devices.merge([
      GroupDevice.of(keyB, name: 'B', platform: 'linux'),
    ]);
    final stateB = GroupState.fromMap(stateA.toMap())!;

    GroupAnnouncer announcer(Reticulum rns, Identity key, GroupState state) =>
        GroupAnnouncer(
          rns: rns,
          deviceKey: key,
          state: state,
          internet: () => true,
          interval: const Duration(milliseconds: 200),
          deadAfter: const Duration(seconds: 2),
          startupGrace: const Duration(milliseconds: 300),
          presenceAnnounceEvery: const Duration(seconds: 1),
          presenceAnnounceRetry: const Duration(milliseconds: 300),
          onRole: (_) {},
        );

    final annA = announcer(a, keyA, stateA);
    final annB = announcer(b, keyB, stateB);
    addTearDown(annA.stop);
    addTearDown(annB.stop);
    await annA.start();
    await annB.start();

    final idA = toHex(keyA.hash);
    final idB = toHex(keyB.hash);

    // Each side learns the other from its announce (data is dropped).
    await until(
      () =>
          annA.heard[idB]?.viaAnnounce == true &&
          annB.heard[idA]?.viaAnnounce == true,
      timeout: const Duration(seconds: 10),
    );

    // Exactly one announcer, and it is the lower device id.
    await until(
      () => annA.isAnnouncer != annB.isAnnouncer,
      timeout: const Duration(seconds: 10),
    );
    expect(annA.isAnnouncer, idA.compareTo(idB) < 0);
    expect(annB.isAnnouncer, idA.compareTo(idB) > 0);

    // The winner stays the winner (no flapping on later announce rounds).
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(annA.isAnnouncer, idA.compareTo(idB) < 0);
    expect(annB.isAnnouncer, idA.compareTo(idB) > 0);
  });

  test('the survivor takes over when the announcer disappears', () async {
    final (ia, ib) = MemoryInterface.pair();
    ia.dropFilter = _notAnnounce;
    ib.dropFilter = _notAnnounce;
    final a = await Reticulum.start(
        ReticulumConfig(interfaces: [ia], transport: _fast));
    final b = await Reticulum.start(
        ReticulumConfig(interfaces: [ib], transport: _fast));
    addTearDown(a.stop);
    addTearDown(b.stop);

    final keyA = await Identity.generate();
    final keyB = await Identity.generate();
    final stateA = GroupState.create(
      GroupDevice.of(keyA, name: 'A', platform: 'linux'),
    );
    stateA.devices.merge([
      GroupDevice.of(keyB, name: 'B', platform: 'linux'),
    ]);
    final stateB = GroupState.fromMap(stateA.toMap())!;

    GroupAnnouncer announcer(Reticulum rns, Identity key, GroupState state) =>
        GroupAnnouncer(
          rns: rns,
          deviceKey: key,
          state: state,
          internet: () => true,
          interval: const Duration(milliseconds: 200),
          deadAfter: const Duration(seconds: 2),
          startupGrace: const Duration(milliseconds: 300),
          presenceAnnounceEvery: const Duration(seconds: 1),
          presenceAnnounceRetry: const Duration(milliseconds: 300),
          onRole: (_) {},
        );

    final annA = announcer(a, keyA, stateA);
    final annB = announcer(b, keyB, stateB);
    addTearDown(annA.stop);
    addTearDown(annB.stop);
    await annA.start();
    await annB.start();

    final idA = toHex(keyA.hash);
    final idB = toHex(keyB.hash);
    await until(
      () => annA.isAnnouncer != annB.isAnnouncer,
      timeout: const Duration(seconds: 10),
    );

    // The elected one vanishes (its node stops).
    final winner = annA.isAnnouncer ? annA : annB;
    final survivor = identical(winner, annA) ? annB : annA;
    expect(winner.isAnnouncer, isTrue);
    if (identical(winner, annA)) {
      await a.stop();
    } else {
      await b.stop();
    }

    await until(
      () => survivor.isAnnouncer,
      timeout: const Duration(seconds: 15),
    );
    expect(survivor.isAnnouncer, isTrue);
    // Sanity: the ids really did differ.
    expect(idA, isNot(idB));
  });
}
