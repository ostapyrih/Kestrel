import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/call/call_audio.dart';
import 'package:kestrel/call/call_profile.dart';
import 'package:kestrel/call/call_screen.dart';
import 'package:kestrel/call/call_service.dart';
import 'package:kestrel/call/lxst_codec2.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:reticulum/reticulum.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/memory_interface.dart';

const _fast = TransportConfig(
  stampAnnounces: false,
  stampPathRequests: false,
  stampLinkRequests: false,
  perHopTimeout: Duration(milliseconds: 300),
);

class FakeAudio implements CallAudio {
  final played = <Int16List>[];
  final tones = <CallTone>[];
  void Function(Int16List)? mic;
  bool closed = false;
  bool permission = true;
  int? bufferMs;

  @override
  Future<bool> hasPermission() async => permission;
  @override
  Future<void> open() async {}
  @override
  Future<void> startMic({
    required bool speaker,
    required void Function(Int16List pcm) onMic,
  }) async => mic = onMic;
  @override
  Future<void> setSpeaker(bool on) async {}
  @override
  void startPlayback({required int bufferMs}) => this.bufferMs = bufferMs;
  @override
  void play(Int16List pcm) => played.add(pcm);
  @override
  Future<void> tone(CallTone tone) async => tones.add(tone);
  @override
  Future<void> close() async => closed = true;
}

Int16List _sine(int samples) => Int16List.fromList([
  for (var i = 0; i < samples; i++)
    (math.sin(2 * math.pi * 440 * i / callSampleRate) * 8000).round(),
]);

Future<T> _until<T>(Stream<T> s, bool Function(T) f) =>
    s.firstWhere(f).timeout(const Duration(seconds: 10));

void main() {
  setUpAll(sqfliteFfiInit);

  late Reticulum a, b;
  late Telephone pa, pb;
  late CallService ca, cb;
  late FakeAudio audioA, audioB;
  late String addrB;

  Future<Repo> repo() async {
    final dir = Directory.systemTemp.createTempSync('kestrel_call_');
    final adb = await AppDatabase.open(
      '${dir.path}/t.db',
      factory: databaseFactoryFfi,
    );
    addTearDown(() async {
      await adb.close();
      dir.deleteSync(recursive: true);
    });
    return Repo(adb);
  }

  setUp(() async {
    final (ia, ib) = MemoryInterface.pair();
    a = await Reticulum.start(
      ReticulumConfig(interfaces: [ia], transport: _fast),
    );
    b = await Reticulum.start(
      ReticulumConfig(interfaces: [ib], transport: _fast),
    );
    final idA = await Identity.generate();
    final idB = await Identity.generate();
    pa = Telephone(
      a.transport,
      idA,
      chooseProfile: (l, r) => chooseCallProfile(l.attachedInterface, r),
    );
    pb = Telephone(
      b.transport,
      idB,
      chooseProfile: (l, r) => chooseCallProfile(l.attachedInterface, r),
    );
    audioA = FakeAudio();
    audioB = FakeAudio();
    ca = CallService(
      repo: await repo(),
      telephone: () => pa,
      telephoneChanges: const Stream.empty(),
      audio: () => audioA,
      endedLinger: const Duration(milliseconds: 50),
    );
    cb = CallService(
      repo: await repo(),
      telephone: () => pb,
      telephoneChanges: const Stream.empty(),
      audio: () => audioB,
      endedLinger: const Duration(milliseconds: 50),
    );
    // A knows B's LXMF key (from an announce) and B's phone path
    final lxmfB = await b.createDestination(idB, 'lxmf', ['delivery']);
    addrB = toHex(lxmfB.hash);
    final heard = a.announces.where((e) => true).take(2).toList();
    await b.announce(lxmfB);
    await pb.announce();
    await heard.timeout(const Duration(seconds: 5));
  });

  tearDown(() async {
    await ca.close();
    await cb.close();
    await pa.close();
    await pb.close();
    await a.stop();
    await b.stop();
  });

  test('a call rings, connects and carries Codec2 voice both ways', () async {
    final ringingB = _until(cb.views, (v) => v?.phase == CallPhase.incoming);
    final ringingA = _until(ca.views, (v) => v?.phase == CallPhase.ringing);
    expect(await ca.call(addrB, name: 'Bo'), isNull);
    expect(ca.view!.name, 'Bo');
    final incoming = await ringingB;
    expect(incoming!.outgoing, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(audioB.tones, contains(CallTone.ringing));
    await ringingA;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(audioA.tones, contains(CallTone.ringback));

    final upA = _until(ca.views, (v) => v?.phase == CallPhase.established);
    await cb.answer();
    final v = await upA;
    // fast link: Codec2 3200 with 200 ms frames, two frames of buffer
    expect(v!.codec2Rate, 3200);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(audioA.bufferMs, 400);
    expect(audioA.mic, isNotNull);
    expect(audioB.mic, isNotNull);

    // 400 ms of A's voice = two 200 ms frames at B
    audioA.mic!(_sine(3200));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioB.played.length, 2);
    expect(audioB.played.first.length, 1600);

    audioB.mic!(_sine(1600));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioA.played.length, 1);

    // muted: nothing goes out
    ca.toggleMute();
    expect(ca.view!.muted, isTrue);
    audioA.mic!(_sine(3200));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioB.played.length, 2);

    final endB = _until(cb.views, (v) => v?.phase == CallPhase.idle);
    await ca.hangup();
    expect((await endB)!.ended, CallEndReason.remoteHangup);
    expect(audioA.closed, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(audioB.closed, isTrue);
    // the "ended" screen goes away by itself
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(ca.view, isNull);
    expect(cb.view, isNull);
  });

  test('declining plays the busy tone to the caller', () async {
    final ringingB = _until(cb.views, (v) => v?.phase == CallPhase.incoming);
    final ringingA = _until(ca.views, (v) => v?.phase == CallPhase.ringing);
    await ca.call(addrB);
    await ringingB;
    await ringingA;
    final endA = _until(ca.views, (v) => v?.phase == CallPhase.idle);
    await cb.hangup();
    expect((await endA)!.ended, CallEndReason.rejected);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(audioA.tones, contains(CallTone.busy));
  });

  test('an unknown key cannot be called; a second call is refused', () async {
    expect(await ca.call('00' * 16), CallStartError.unknownKey);
    await ca.call(addrB);
    expect(await ca.call(addrB), CallStartError.busy);
  });

  test('a refused microphone is shown and the call still connects', () async {
    audioA.permission = false;
    await ca.call(addrB);
    expect(ca.view!.noMicrophone, isTrue);
  });

  group('profiles', () {
    test('Codec2 by link speed, never above what the caller asked', () {
      expect(chooseCallProfile(null, null), LxstProfile.bandwidthLow);
      expect(
        chooseCallProfile(null, LxstProfile.qualityMedium),
        LxstProfile.bandwidthLow,
      );
      expect(
        chooseCallProfile(null, LxstProfile.bandwidthUltraLow),
        LxstProfile.bandwidthUltraLow,
      );
      final slow = MemoryInterface('slow', bitrate: 11000);
      expect(chooseCallProfile(slow, null), LxstProfile.bandwidthUltraLow);
      expect(
        chooseCallProfile(slow, LxstProfile.bandwidthLow),
        LxstProfile.bandwidthUltraLow,
      );
      final mid = MemoryInterface('mid', bitrate: 50000);
      expect(chooseCallProfile(mid, null), LxstProfile.bandwidthVeryLow);
    });
  });

  test('Codec2 stream round trip in every LXST mode', () {
    for (final rate in codec2Layouts.keys) {
      final enc = Codec2Stream(rate);
      final rx = Codec2Receiver();
      final payload = enc.encode(_sine(3200));
      expect(payload[0], LxstCodec2Mode.headers[rate], reason: '$rate');
      final pcm = rx.decode(payload)!;
      expect(pcm.length, 3200, reason: '$rate');
      enc.close();
      rx.close();
    }
  });

  test('tones and durations', () {
    final wav = callToneWav(CallTone.ringback);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    // 1 s on + 4 s off at 8 kHz, 16 bit
    expect(wav.length, 44 + 5 * callSampleRate * 2);
    expect(formatCallDuration(const Duration(seconds: 42)), '0:42');
    expect(
      formatCallDuration(const Duration(minutes: 61, seconds: 5)),
      '1:01:05',
    );
  });
}
