import 'dart:async';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:test/test.dart';

import 'support/memory_interface.dart';

const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
  perHopTimeout: Duration(milliseconds: 300),
);

class _Phones {
  _Phones(this.a, this.b, this.ia, this.ib, this.pa, this.pb);
  final Reticulum a;
  final Reticulum b;
  final MemoryInterface ia;
  final MemoryInterface ib;
  final Telephone pa;
  final Telephone pb;
}

Future<_Phones> _phones({
  int? Function(Link, int?)? chooseA,
  int? Function(Link, int?)? chooseB,
  Duration ringTime = const Duration(seconds: 60),
}) async {
  final (ia, ib) = MemoryInterface.pair();
  final a = await Reticulum.start(
    ReticulumConfig(interfaces: [ia], transport: _fast),
  );
  final b = await Reticulum.start(
    ReticulumConfig(interfaces: [ib], transport: _fast),
  );
  final pa = Telephone(
    a.transport,
    await Identity.generate(),
    chooseProfile: chooseA,
    ringTime: ringTime,
  );
  final pb = Telephone(
    b.transport,
    await Identity.generate(),
    chooseProfile: chooseB,
    ringTime: ringTime,
  );
  // A learns B's phone from its announce
  final heard = a.announces.first;
  await pb.announce();
  await heard.timeout(const Duration(seconds: 5));
  addTearDown(() async {
    await pa.close();
    await pb.close();
    await a.stop();
    await b.stop();
  });
  return _Phones(a, b, ia, ib, pa, pb);
}

Future<T> _next<T>(Stream<T> s, bool Function(T) test) =>
    s.firstWhere(test).timeout(const Duration(seconds: 10));

void main() {
  test('telephony destination hash is lxst.telephony of the identity',
      () async {
    final id = await Identity.generate();
    expect(
      Telephone.destinationHashFor(id),
      Destination.hashFor(id, 'lxst', ['telephony']),
    );
  });

  test('call, ring, answer, frames both ways, hang up', () async {
    final p = await _phones();
    final ringing = _next(p.pb.changes, (c) => c?.phase == CallPhase.incoming);
    await p.pa.dial(p.pb.identity, profile: LxstProfile.bandwidthLow);
    final incoming = await ringing;
    expect(incoming!.remote!.hash, p.pa.identity.hash);
    expect(incoming.outgoing, isFalse);
    await _next(p.pa.changes, (c) => c?.phase == CallPhase.ringing);
    // the caller's preferred profile reaches the callee before answering
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(p.pb.call!.profile, LxstProfile.bandwidthLow);

    final up = _next(p.pa.changes, (c) => c?.phase == CallPhase.established);
    expect(await p.pb.answer(), isTrue);
    await up;
    expect(p.pb.call!.phase, CallPhase.established);

    final atB = p.pb.frames.first.timeout(const Duration(seconds: 5));
    final atA = p.pa.frames.first.timeout(const Duration(seconds: 5));
    expect(
      await p.pa.sendFrame(LxstCodec.codec2, [0x06, 1, 2, 3]),
      isTrue,
    );
    await p.pb.sendFrame(LxstCodec.codec2, [0x06, 9]);
    final fb = await atB;
    expect(fb.codec, LxstCodec.codec2);
    expect(fb.payload, [0x06, 1, 2, 3]);
    expect((await atA).payload, [0x06, 9]);

    final endedB = _next(p.pb.ended, (_) => true);
    await p.pa.hangup();
    final (_, reason) = await endedB;
    expect(reason, CallEndReason.remoteHangup);
    expect(p.pa.call, isNull);
    expect(p.pb.call, isNull);
  });

  test('callee overrides the profile when answering', () async {
    final p = await _phones(
      chooseB: (link, requested) => LxstProfile.bandwidthUltraLow,
    );
    final ringing = _next(p.pb.changes, (c) => c?.phase == CallPhase.incoming);
    await p.pa.dial(p.pb.identity, profile: LxstProfile.qualityMedium);
    await ringing;
    await _next(p.pa.changes, (c) => c?.phase == CallPhase.ringing);
    final up = _next(p.pa.changes, (c) => c?.phase == CallPhase.established);
    await p.pb.answer();
    final c = await up;
    expect(c!.profile, LxstProfile.bandwidthUltraLow);
    expect(p.pb.call!.profile, LxstProfile.bandwidthUltraLow);
  });

  test('declining sends rejected to the caller', () async {
    final p = await _phones();
    final ringing = _next(p.pb.changes, (c) => c?.phase == CallPhase.incoming);
    final ended = _next(p.pa.ended, (_) => true);
    await p.pa.dial(p.pb.identity);
    await ringing;
    await _next(p.pa.changes, (c) => c?.phase == CallPhase.ringing);
    await p.pb.hangup();
    final (_, reason) = await ended;
    expect(reason, CallEndReason.rejected);
  });

  test('a busy phone answers busy', () async {
    final p = await _phones();
    p.pb.externallyBusy = true;
    final ended = _next(p.pa.ended, (_) => true);
    await p.pa.dial(p.pb.identity);
    final (_, reason) = await ended;
    expect(reason, CallEndReason.busy);
  });

  test('a refused caller hears busy', () async {
    final p = await _phones();
    p.pb.allowCaller = (_) => false;
    final ended = _next(p.pa.ended, (_) => true);
    await p.pa.dial(p.pb.identity);
    final (_, reason) = await ended;
    expect(reason, CallEndReason.busy);
  });

  test('unanswered ring times out on both sides', () async {
    final p = await _phones(ringTime: const Duration(milliseconds: 800));
    final endedA = _next(p.pa.ended, (_) => true);
    final endedB = _next(p.pb.ended, (_) => true);
    await p.pa.dial(p.pb.identity);
    final (_, rb) = await endedB;
    expect(rb, CallEndReason.noAnswer);
    final (_, ra) = await endedA;
    expect(ra, CallEndReason.remoteHangup);
  });

  test('no path: the call fails as unreachable', () async {
    final (ia, _) = MemoryInterface.pair();
    final a = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _fast),
    );
    final pa = Telephone(
      a.transport,
      await Identity.generate(),
      pathTimeout: const Duration(milliseconds: 500),
    );
    addTearDown(() async {
      await pa.close();
      await a.stop();
    });
    final failed = _next(pa.dialFailed, (_) => true);
    await pa.dial(await Identity.generate());
    final (_, reason) = await failed;
    expect(reason, CallEndReason.unreachable);
    expect(pa.busy, isFalse);
  });

  test('frames are msgpack {1: codec byte + payload}', () async {
    final p = await _phones();
    final ringing = _next(p.pb.changes, (c) => c?.phase == CallPhase.incoming);
    await p.pa.dial(p.pb.identity);
    await ringing;
    await _next(p.pa.changes, (c) => c?.phase == CallPhase.ringing);
    final up = _next(p.pa.changes, (c) => c?.phase == CallPhase.established);
    await p.pb.answer();
    await up;
    // decrypt what B receives by listening below the telephone
    final got = Completer<Uint8List>();
    final link = p.pb.call!.link;
    final prev = link.onPacket;
    link.onPacket = (data, pkt) {
      final m = unpackb(data);
      if (m is Map && m.containsKey(1) && !got.isCompleted) got.complete(data);
      prev?.call(data, pkt);
    };
    await p.pa.sendFrame(LxstCodec.codec2, [0x00, 0xAA]);
    final raw = await got.future.timeout(const Duration(seconds: 5));
    expect(unpackb(raw), {
      1: [LxstCodec.codec2, 0x00, 0xAA],
    });
  });
}
