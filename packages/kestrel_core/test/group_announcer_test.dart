import 'dart:typed_data';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import '../../reticulum/test/support/it_support.dart' show until;
import '../../reticulum/test/support/memory_interface.dart';

/// Two devices of one group on a link that delivers announces only: no data
/// packet ever arrives. Presence and the announcer election must still
/// converge, because an announce is flooded and needs no path.
const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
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

    GroupAnnouncer announcer(Reticulum rns, Identity key, GroupState state,
            {bool lora = false}) =>
        GroupAnnouncer(
          rns: rns,
          deviceKey: key,
          state: state,
          internet: () => true,
          lora: () => lora,
          interval: const Duration(milliseconds: 200),
          deadAfter: const Duration(seconds: 2),
          startupGrace: const Duration(milliseconds: 300),
          presenceAnnounceEvery: const Duration(seconds: 1),
          presenceAnnounceRetry: const Duration(milliseconds: 300),
          onRole: (_) {},
        );

    final annA = announcer(a, keyA, stateA, lora: true);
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
    // A advertises its LoRa radio (`lr`), B has none
    expect(annB.heard[idA]!.lora, isTrue);
    expect(annA.heard[idB]!.lora, isFalse);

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

    GroupAnnouncer announcer(Reticulum rns, Identity key, GroupState state,
            {bool lora = false}) =>
        GroupAnnouncer(
          rns: rns,
          deviceKey: key,
          state: state,
          internet: () => true,
          lora: () => lora,
          interval: const Duration(milliseconds: 200),
          deadAfter: const Duration(seconds: 2),
          startupGrace: const Duration(milliseconds: 300),
          presenceAnnounceEvery: const Duration(seconds: 1),
          presenceAnnounceRetry: const Duration(milliseconds: 300),
          onRole: (_) {},
        );

    final annA = announcer(a, keyA, stateA, lora: true);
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

  group('presence announce cadence (E35)', () {
    Future<(GroupAnnouncer, Reticulum)> lonely({required bool net}) async {
      final (ia, _) = MemoryInterface.pair();
      final rns = await Reticulum.start(
          ReticulumConfig(interfaces: [ia], transport: _fast));
      final key = await Identity.generate();
      final other = await Identity.generate();
      final state = GroupState.create(
          GroupDevice.of(key, name: 'A', platform: 'linux'))
        ..devices.merge([GroupDevice.of(other, name: 'B', platform: 'linux')]);
      final ann = GroupAnnouncer(
        rns: rns,
        deviceKey: key,
        state: state,
        internet: () => net,
        interval: const Duration(milliseconds: 200),
        presenceAnnounceRetry: const Duration(milliseconds: 100),
        presenceAnnounceMax: const Duration(milliseconds: 400),
        loraInterval: const Duration(seconds: 3),
        loraAnnounceRetry: const Duration(seconds: 2),
        loraAnnounceEvery: const Duration(seconds: 20),
        onRole: (_) {},
      );
      return (ann, rns);
    }

    test('backs off while alone, capped, and nudge starts over', () async {
      final (ann, rns) = await lonely(net: true);
      addTearDown(rns.stop);
      addTearDown(ann.stop);
      await ann.start();
      // first announce went out: next one waits twice as long
      expect(ann.nextPresenceAnnounceGap, const Duration(milliseconds: 200));
      await until(
        () => ann.nextPresenceAnnounceGap == const Duration(milliseconds: 400),
        timeout: const Duration(seconds: 5),
      );
      // capped
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(ann.nextPresenceAnnounceGap, const Duration(milliseconds: 400));
      await ann.nudge();
      expect(ann.nextPresenceAnnounceGap, const Duration(milliseconds: 100));
    });

    test('LoRa-only uses the slow cadence and advertises its interval',
        () async {
      final (ann, rns) = await lonely(net: false);
      addTearDown(rns.stop);
      expect(ann.effectiveInterval, const Duration(seconds: 3));
      expect(ann.nextPresenceAnnounceGap, const Duration(seconds: 2));
      final body = unpackb(ann.presenceAppData()) as Map;
      expect(body['iv'], 3);
    });
  });

  test('the startup grace follows the injected time source', () async {
    final (ia, _) = MemoryInterface.pair();
    final rns = await Reticulum.start(
        ReticulumConfig(interfaces: [ia], transport: _fast));
    addTearDown(rns.stop);
    final key = await Identity.generate();
    final other = await Identity.generate();
    final state = GroupState.create(
        GroupDevice.of(key, name: 'A', platform: 'linux'))
      ..devices.merge([GroupDevice.of(other, name: 'B', platform: 'linux')]);
    var t = DateTime.utc(2026, 12, 31, 12);
    final ann = GroupAnnouncer(
      rns: rns,
      deviceKey: key,
      state: state,
      internet: () => true,
      // no real tick during the test
      interval: const Duration(hours: 1),
      startupGrace: const Duration(minutes: 1),
      presenceAnnounceRetry: const Duration(hours: 1),
      onRole: (_) {},
      now: () => t,
    );
    addTearDown(ann.stop);
    await ann.start();
    // knows a sibling, heard nobody: waits out the grace
    expect(ann.isAnnouncer, isFalse);
    t = t.add(const Duration(seconds: 30));
    await ann.evaluate();
    expect(ann.isAnnouncer, isFalse);
    // grace (1 min) + rank 0 has passed on the time source, not the wall
    t = t.add(const Duration(seconds: 31));
    await ann.evaluate();
    expect(ann.isAnnouncer, isTrue);
  });

  test('role changes never overlap while onRole is slow', () async {
    // Two devices that both promote before they hear each other, then
    // settle: presence packets and announces arrive while onRole is still
    // running. Each device's role calls must run one at a time, in order.
    final (ia, ib) = MemoryInterface.pair();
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
    )..devices.merge([GroupDevice.of(keyB, name: 'B', platform: 'linux')]);
    final stateB = GroupState.fromMap(stateA.toMap())!;

    final overlaps = <String>[];
    GroupAnnouncer announcer(
        String name, Reticulum rns, Identity key, GroupState state) {
      var inFlight = false;
      return GroupAnnouncer(
        rns: rns,
        deviceKey: key,
        state: state,
        internet: () => true,
        interval: const Duration(milliseconds: 100),
        deadAfter: const Duration(seconds: 2),
        startupGrace: Duration.zero,
        reannounceGap: Duration.zero,
        presenceAnnounceEvery: const Duration(milliseconds: 300),
        presenceAnnounceRetry: const Duration(milliseconds: 100),
        onRole: (on) async {
          if (inFlight) overlaps.add(name);
          inFlight = true;
          await Future<void>.delayed(const Duration(milliseconds: 250));
          inFlight = false;
        },
      );
    }

    final annA = announcer('A', a, keyA, stateA);
    final annB = announcer('B', b, keyB, stateB);
    addTearDown(annA.stop);
    addTearDown(annB.stop);
    await Future.wait([annA.start(), annB.start()]);
    await until(
      () => annA.isAnnouncer != annB.isAnnouncer,
      timeout: const Duration(seconds: 15),
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(overlaps, isEmpty);
    expect(annA.isAnnouncer != annB.isAnnouncer, isTrue);
  });

  test('a sibling without a path does not keep the radio busy', () async {
    // internet up and an RNode attached; the sibling is off (no path)
    final (net, _) = MemoryInterface.pair();
    final radio = _Radio();
    final rns = await Reticulum.start(
        ReticulumConfig(interfaces: [net, radio], transport: _fast));
    addTearDown(rns.stop);
    final key = await Identity.generate();
    final other = await Identity.generate();
    final state = GroupState.create(
        GroupDevice.of(key, name: 'A', platform: 'android'))
      ..devices.merge([GroupDevice.of(other, name: 'B', platform: 'macos')]);
    final ann = GroupAnnouncer(
      rns: rns,
      deviceKey: key,
      state: state,
      internet: () => true,
      lora: () => true,
      interval: const Duration(milliseconds: 100),
      pathRequestGap: const Duration(milliseconds: 200), // radio: 2 s
      presenceAnnounceRetry: const Duration(seconds: 30),
      loraInterval: const Duration(seconds: 30),
      onRole: (_) {},
    );
    addTearDown(ann.stop);
    await ann.start();
    await Future<void>.delayed(const Duration(milliseconds: 1500));

    int data(MemoryInterface i) => i.sent.where(_notAnnounce).length;
    // the internet side keeps trying: presence and path requests
    expect(data(net), greaterThan(8));
    // the radio: no presence while the internet is up, and one path request
    // once the internet had its chance
    final onRadio = radio.sent
        .where(_notAnnounce)
        .map((r) => Packet.tryUnpack(r)!)
        .toList();
    expect(
      onRadio.where((p) => p.destinationType != DestinationType.plain),
      isEmpty,
    );
    expect(onRadio, hasLength(1));
  });
}

/// An RNode-like link: a few kbit/s.
class _Radio extends MemoryInterface {
  _Radio() : super('radio');

  @override
  int get bitrate => 3125;
}
