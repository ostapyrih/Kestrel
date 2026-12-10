import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/call/call_audio.dart';
import 'package:kestrel/call/call_codec.dart';
import 'package:kestrel/call/call_profile.dart';
import 'package:kestrel/call/call_screen.dart';
import 'package:kestrel/call/call_service.dart';
import 'package:kestrel/call/lxst_codec2.dart';
import 'package:kestrel/call/system_call_ui.dart';
import 'package:kestrel/call/lxst_opus.dart';
import 'package:kestrel/call/resample.dart';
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

class FakeSystemUi implements SystemCallUi {
  final log = <String>[];
  final _events = StreamController<SystemCallEvent>.broadcast();
  bool rings = false;
  bool session = false;
  String? id;

  void emit(SystemCallEvent e) => _events.add(e);

  @override
  bool get ringsItself => rings;
  @override
  bool get ownsAudioSession => session;
  @override
  Stream<SystemCallEvent> get events => _events.stream;
  @override
  Future<void> incoming({
    required String id,
    required String name,
    required String handle,
    required Duration ringTime,
  }) async {
    this.id = id;
    log.add('incoming $name $handle');
  }

  @override
  Future<void> outgoing({
    required String id,
    required String name,
    required String handle,
  }) async {
    this.id = id;
    log.add('outgoing $name $handle');
  }

  @override
  Future<void> connected(String id, {required bool outgoing}) async =>
      log.add('connected ${id == this.id} $outgoing');
  @override
  Future<void> ended(String id) async => log.add('ended ${id == this.id}');
  @override
  Future<void> muted(String id, {required bool muted}) async =>
      log.add('muted $muted');
}

Int16List _sine(int samples, {int rate = callAudioRate, double hz = 440}) =>
    Int16List.fromList([
      for (var i = 0; i < samples; i++)
        (math.sin(2 * math.pi * hz * i / rate) * 8000).round(),
    ]);

double _rms(Int16List pcm) {
  var sum = 0.0;
  for (final s in pcm) {
    sum += s * s;
  }
  return math.sqrt(sum / pcm.length);
}

Future<T> _until<T>(Stream<T> s, bool Function(T) f) =>
    s.firstWhere(f).timeout(const Duration(seconds: 10));

/// Ends a call still ringing so nothing touches the databases after the
/// test closed them.
Future<void> _settle(CallService a, CallService b) async {
  await Future<void>.delayed(const Duration(milliseconds: 200));
  await a.hangup();
  await Future<void>.delayed(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Reticulum a, b;
  late Telephone pa, pb;
  late CallService ca, cb;
  late FakeAudio audioA, audioB;
  late FakeSystemUi uiA, uiB;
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
    uiA = FakeSystemUi();
    uiB = FakeSystemUi();
    ca = CallService(
      repo: await repo(),
      telephone: () => pa,
      telephoneChanges: const Stream.empty(),
      audio: () => audioA,
      system: uiA,
      sessionWait: const Duration(milliseconds: 500),
      endedLinger: const Duration(milliseconds: 50),
    );
    cb = CallService(
      repo: await repo(),
      telephone: () => pb,
      telephoneChanges: const Stream.empty(),
      audio: () => audioB,
      system: uiB,
      sessionWait: const Duration(milliseconds: 500),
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

  test('a call rings, connects and carries Opus voice both ways', () async {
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
    // fast link: Opus 16k with 60 ms frames, five frames of buffer
    expect(v!.profile, LxstProfile.qualityHigh);
    expect(v.codecLabel, 'Opus 16k');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(audioA.bufferMs, 300);
    expect(audioA.mic, isNotNull);
    expect(audioB.mic, isNotNull);

    // 400 ms of A's voice = six whole 60 ms frames at B
    audioA.mic!(_sine(19200));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioB.played.length, 6);
    expect(audioB.played.first.length, 2880);

    audioB.mic!(_sine(2880));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioA.played.length, 1);

    // muted: nothing goes out
    ca.toggleMute();
    expect(ca.view!.muted, isTrue);
    audioA.mic!(_sine(19200));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioB.played.length, 6);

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

  test('CallKit / Telecom: the system screen rings, answers, mutes and '
      'hangs up', () async {
    uiB
      ..rings = true
      ..session = true;
    final ringingB = _until(cb.views, (v) => v?.phase == CallPhase.incoming);
    await ca.call(addrB, name: 'Bo');
    expect(uiA.log, ['outgoing Bo $addrB']);
    await ringingB;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(uiB.log.single, startsWith('incoming '));
    expect(uiB.id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-')));
    // the system plays the ringtone, not the app
    expect(audioB.tones, isNot(contains(CallTone.ringing)));

    // answered on the lock screen
    final upA = _until(ca.views, (v) => v?.phase == CallPhase.established);
    final upB = _until(cb.views, (v) => v?.phase == CallPhase.established);
    uiB.emit(SystemCallAnswered(uiB.id!));
    await upA;
    await upB;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(uiB.log, contains('connected true false'));
    expect(uiA.log, contains('connected true true'));
    // iOS: the microphone waits for CallKit's audio session
    expect(audioB.mic, isNull);
    uiB.emit(const SystemCallAudioSession(active: true));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(audioB.mic, isNotNull);

    // a second answer (CallKit echoes the in-app answer) is ignored
    uiB.emit(SystemCallAnswered(uiB.id!));
    // events for another call are ignored
    uiB.emit(const SystemCallEnded('00000000-0000-4000-8000-000000000000'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(cb.view!.phase, CallPhase.established);

    uiB.emit(SystemCallMuted(uiB.id!, muted: true));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cb.view!.muted, isTrue);
    ca.toggleMute();
    expect(uiA.log, contains('muted true'));

    final endA = _until(ca.views, (v) => v?.phase == CallPhase.idle);
    uiB.emit(SystemCallEnded(uiB.id!));
    expect((await endA)!.ended, CallEndReason.remoteHangup);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(uiA.log.last, 'ended true');
    expect(uiB.log.last, 'ended true');
  });

  test('switching to Codec2 mid-call carries Codec2 voice', () async {
    final upA = _until(ca.views, (v) => v?.phase == CallPhase.established);
    await ca.call(addrB);
    await _until(cb.views, (v) => v?.phase == CallPhase.incoming);
    await cb.answer();
    await upA;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final switchedB = _until(
      cb.views,
      (v) => v?.profile == LxstProfile.bandwidthLow,
    );
    await pa.switchProfile(LxstProfile.bandwidthLow);
    await switchedB;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ca.view!.codecLabel, 'Codec2 3200');

    // 400 ms = two 200 ms Codec2 frames, played at 48 kHz
    audioA.mic!(_sine(19200));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioB.played.length, 2);
    expect(audioB.played.first.length, 9600);
    audioB.mic!(_sine(9600));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(audioA.played.length, 1);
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
    await _settle(ca, cb);
  });

  test('a refused microphone is shown and the call still connects', () async {
    audioA.permission = false;
    await ca.call(addrB);
    expect(ca.view!.noMicrophone, isTrue);
    await _settle(ca, cb);
  });

  group('profiles', () {
    test('Opus on the internet, Codec2 on radio, never above the ask', () {
      expect(chooseCallProfile(null, null), LxstProfile.qualityHigh);
      // the Python default (Opus 8k) and Opus up to 32k are taken
      expect(
        chooseCallProfile(null, LxstProfile.qualityMedium),
        LxstProfile.qualityMedium,
      );
      expect(
        chooseCallProfile(null, LxstProfile.latencyLow),
        LxstProfile.latencyLow,
      );
      expect(
        chooseCallProfile(null, LxstProfile.qualityMax),
        LxstProfile.qualityMax,
      );
      expect(
        chooseCallProfile(null, LxstProfile.streamHigh),
        LxstProfile.qualityHigh,
      );
      expect(
        chooseCallProfile(null, LxstProfile.bandwidthLow),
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
      expect(
        chooseCallProfile(slow, LxstProfile.qualityMedium),
        LxstProfile.bandwidthUltraLow,
      );
      final mid = MemoryInterface('mid', bitrate: 50000);
      expect(chooseCallProfile(mid, null), LxstProfile.bandwidthVeryLow);
      expect(
        chooseCallProfile(mid, LxstProfile.qualityHigh),
        LxstProfile.bandwidthVeryLow,
      );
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

  test('Opus round trip in every Opus profile, at the Python size cap', () {
    for (final p in LxstProfile.all) {
      if (LxstProfile.codec2Rate(p) != null) continue;
      final enc = CallEncoder(p);
      final dec = CallDecoder();
      final frameMs = LxstProfile.frameMs(p);
      final cap = opusMaxBytes(opusSettings(p)!.bitrate, frameMs);
      final input = _sine(callAudioRate);
      final out = <int>[];
      for (
        var i = 0;
        i + enc.frameSamples <= input.length;
        i += enc.frameSamples
      ) {
        final (codec, payload) = enc.encode(
          Int16List.sublistView(input, i, i + enc.frameSamples),
        )!;
        expect(codec, LxstCodec.opus);
        expect(payload.length, lessThanOrEqualTo(cap), reason: '$p');
        final pcm = dec.decode(LxstFrame(codec, payload))!;
        expect(pcm.length, enc.frameSamples, reason: '$p');
        out.addAll(pcm);
      }
      // the tone comes through (past the codec's start-up)
      final tail = Int16List.fromList(out.sublist(out.length ~/ 2));
      expect(_rms(tail), greaterThan(_rms(input) * 0.4), reason: '$p');
      enc.close();
      dec.close();
    }
  });

  test('resampling keeps speech-band tones and drops what aliases', () {
    final down = Decimator(6);
    final up = Interpolator(6);
    // 1 kHz passes down to 8 kHz and back
    final tone = _sine(48000, hz: 1000);
    final low = down.process(tone);
    expect(low.length, 8000);
    expect(_rms(Int16List.sublistView(low, 100)), closeTo(_rms(tone), 300));
    final back = up.process(low);
    expect(back.length, 48000);
    expect(_rms(Int16List.sublistView(back, 1000)), closeTo(_rms(tone), 400));
    // 10 kHz would fold to 2 kHz: it is filtered out
    final high = Decimator(6).process(_sine(48000, hz: 10000));
    expect(_rms(Int16List.sublistView(high, 100)), lessThan(100));
    // chunked input gives the same result
    final d2 = Decimator(6);
    final parts = [
      ...d2.process(Int16List.sublistView(tone, 0, 1234)),
      ...d2.process(Int16List.sublistView(tone, 1234)),
    ];
    expect(parts, low);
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
