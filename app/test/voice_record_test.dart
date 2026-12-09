import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/node/voice_attachment.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/voice_record_widgets.dart';
import 'package:kestrel/screens/voice_recorder.dart';
import 'package:kestrel/storage/message_attachment.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

class FakeVoiceInput implements VoiceInput {
  FakeVoiceInput({
    this.permission = true,
    this.microphones = const ['built-in'],
    this.working = const {null, 'built-in'},
  });

  final bool permission;

  /// What [devices] lists.
  final List<String> microphones;

  /// The inputs that start; null is the default one.
  final Set<String?> working;

  /// Each [start], by the input it asked for.
  final starts = <String?>[];
  StreamController<Uint8List>? stream;
  int stops = 0;
  bool disposed = false;

  void speak(Duration length, {int amplitude = 8000}) {
    final samples = voiceSampleRate * length.inMilliseconds ~/ 1000;
    final pcm = ByteData(samples * 2);
    for (var i = 0; i < samples; i++) {
      pcm.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
    }
    stream!.add(pcm.buffer.asUint8List());
  }

  @override
  Future<bool> hasPermission() async => permission;

  @override
  Future<List<String>> devices() async => microphones;

  @override
  Future<Stream<Uint8List>> start({String? device}) async {
    starts.add(device);
    if (!working.contains(device)) {
      throw PlatformException(code: 'record', message: 'No audio input');
    }
    return (stream = StreamController<Uint8List>()).stream;
  }

  @override
  Future<void> stop() async {
    stops++;
    await stream?.close();
  }

  @override
  Future<void> dispose() async => disposed = true;
}

MessageAttachment fakeEncode(Uint8List pcm, {int mode = 4}) =>
    MessageAttachment(
      name: mode == 4 ? 'voice.c2' : 'voice-$mode.c2',
      bytes: Uint8List.fromList([pcm.length ~/ 2 ~/ voiceSampleRate]),
      kind: AttachmentKind.voice,
    );

void main() {
  group('controller', () {
    late FakeVoiceInput input;
    late VoiceRecordController voice;

    setUp(() {
      input = FakeVoiceInput();
      voice = VoiceRecordController(input: () => input, encode: fakeEncode);
    });

    test('records levels and returns the encoded recording', () async {
      await voice.start();
      expect(voice.state, VoiceRecordState.recording);
      input.speak(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(voice.elapsed, const Duration(seconds: 2));
      expect(voice.levels, hasLength(40));
      expect(voice.level, greaterThan(.5));
      final file = await voice.finish();
      expect(file!.bytes, [2]);
      expect(voice.active, isFalse);
      expect(voice.levels, isEmpty);
      expect(input.disposed, isTrue);
    });

    test('drops a slip shorter than half a second', () async {
      await voice.start();
      input.speak(const Duration(milliseconds: 300));
      await pumpEventQueue();
      expect(await voice.finish(), isNull);
      expect(voice.active, isFalse);
    });

    test('silence draws flat bars', () async {
      await voice.start();
      input.speak(const Duration(seconds: 1), amplitude: 0);
      await pumpEventQueue();
      expect(voice.levels, everyElement(0.0));
      await voice.cancel();
    });

    test('stops at the length limit and keeps what fits', () async {
      await voice.start();
      input.speak(const Duration(seconds: maxVoiceSeconds + 2));
      await pumpEventQueue();
      expect(voice.state, VoiceRecordState.full);
      expect(voice.elapsed, const Duration(seconds: maxVoiceSeconds));
      expect(input.stops, 1);
      final file = await voice.finish();
      expect(file!.bytes, [maxVoiceSeconds]);
    });

    test('lock and slide', () async {
      await voice.start();
      voice.setSlide(.4);
      expect(voice.slide, .4);
      voice.lock();
      expect(voice.locked, isTrue);
      expect(voice.slide, 0);
      voice.setSlide(.9);
      expect(voice.slide, 0);
      await voice.cancel();
      expect(voice.locked, isFalse);
    });

    test('no permission: throws and stays idle', () async {
      input = FakeVoiceInput(permission: false);
      await expectLater(voice.start(), throwsA(isA<VoicePermissionDenied>()));
      expect(voice.active, isFalse);
      expect(input.disposed, isTrue);
    });

    test(
      'a default input that will not record falls back to another',
      () async {
        input = FakeVoiceInput(
          microphones: ['virtual', 'built-in'],
          working: {'built-in'},
        );
        await voice.start();
        expect(input.starts, [null, 'virtual', 'built-in']);
        expect(voice.state, VoiceRecordState.recording);
        input.speak(const Duration(seconds: 1));
        await pumpEventQueue();
        expect(await voice.finish(), isNotNull);
      },
    );

    test('no microphone at all says so', () async {
      input = FakeVoiceInput(microphones: [], working: {});
      await expectLater(voice.start(), throwsA(isA<VoiceNoMicrophone>()));
      expect(voice.active, isFalse);
      expect(input.disposed, isTrue);
    });

    test('a microphone that will not start says so', () async {
      input = FakeVoiceInput(working: {});
      await expectLater(voice.start(), throwsA(isA<VoiceMicrophoneFailed>()));
      expect(voice.active, isFalse);
      expect(input.disposed, isTrue);
    });

    test('the system ending the take keeps what was recorded', () async {
      await voice.start();
      input.speak(const Duration(seconds: 1));
      await input.stream!.close();
      await pumpEventQueue();
      expect(voice.state, VoiceRecordState.full);
      expect(await voice.finish(), isNotNull);
    });

    test('a take the system ends without a sound is a failure', () async {
      await voice.start();
      await input.stream!.close();
      await pumpEventQueue();
      await expectLater(voice.finish(), throwsA(isA<VoiceMicrophoneFailed>()));
      expect(voice.active, isFalse);
    });

    test('cancel while starting releases the microphone', () async {
      final starting = voice.start();
      final cancel = voice.cancel();
      await starting;
      await cancel;
      expect(voice.active, isFalse);
      expect(input.disposed, isTrue);
    });

    test('level scale', () {
      expect(voiceLevel(0), 0);
      expect(voiceLevel(1), 1);
      expect(voiceLevel(.003), 0); // about -50 dB
      expect(voiceLevel(.0316), closeTo(.4, .01)); // -30 dB
    });
  });

  group('composer', () {
    late FakeVoiceInput input;

    Future<FakeNode> open(
      WidgetTester tester, {
      FakeVoiceInput? microphone,
    }) async {
      input = microphone ?? FakeVoiceInput();
      final node = FakeNode();
      const locale = Locale('uk');
      tester.platformDispatcher.localeTestValue = locale;
      tester.platformDispatcher.localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.view.physicalSize = const Size(780, 1688);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...fixtureOverrides(conn: NodeConnection.online, node: node),
            voiceRecorderProvider.overrideWithValue(
              () =>
                  VoiceRecordController(input: () => input, encode: fakeEncode),
            ),
          ],
          child: const KestrelApp(home: ChatScreen(chatId: 1)),
        ),
      );
      await tester.pump();
      await tester.pump();
      return node;
    }

    final mic = find.byKey(const ValueKey('composer-voice'));
    final bar = find.byKey(const ValueKey('voice-recording'));
    final field = find.byKey(const ValueKey('composer-input'));

    Future<TestGesture> hold(WidgetTester tester) async {
      final gesture = await tester.startGesture(tester.getCenter(mic));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      return gesture;
    }

    testWidgets('hold records with a live waveform, release sends', (
      tester,
    ) async {
      final node = await open(tester);
      await tester.enterText(field, 'чернетка');
      final gesture = await hold(tester);
      expect(bar, findsOneWidget);
      expect(field, findsNothing);
      expect(find.byKey(const ValueKey('voice-hold-mic')), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-lock')), findsOneWidget);
      expect(find.text('Скасувати'), findsOneWidget);

      input.speak(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('0:03'), findsOneWidget);
      expect(find.byType(VoiceWaveform), findsOneWidget);

      await gesture.up();
      await tester.pump();
      await tester.pump();
      expect(node.sentAttachments, hasLength(1));
      expect(node.sentAttachments.single.$1, 1);
      expect(node.sentAttachments.single.$2.single.kind, AttachmentKind.voice);
      expect(node.sentAttachments.single.$3, '');
      expect(bar, findsNothing);
      expect(find.byKey(const ValueKey('voice-hold-mic')), findsNothing);
      // the typed text waits in the field
      expect(tester.widget<TextField>(field).controller!.text, 'чернетка');
    });

    testWidgets('slide toward the start cancels', (tester) async {
      final node = await open(tester);
      final gesture = await hold(tester);
      input.speak(const Duration(seconds: 2));
      await tester.pump();
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      expect(bar, findsOneWidget);
      // the old distance no longer cancels: a slip is forgiven
      await gesture.moveBy(const Offset(-80, 0));
      await tester.pump();
      expect(bar, findsOneWidget);
      await gesture.moveBy(const Offset(-70, 0));
      await tester.pump();
      await tester.pump();
      expect(bar, findsNothing);
      await gesture.up();
      await tester.pump();
      expect(node.sentAttachments, isEmpty);
      expect(input.disposed, isTrue);
    });

    testWidgets('slide up locks; send and delete buttons take over', (
      tester,
    ) async {
      final node = await open(tester);
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(0, -80));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(bar, findsOneWidget);
      expect(find.byKey(const ValueKey('voice-delete')), findsOneWidget);
      expect(mic, findsNothing);
      expect(node.sentAttachments, isEmpty);

      input.speak(const Duration(seconds: 2));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await tester.pump();
      await tester.pump();
      expect(node.sentAttachments, hasLength(1));
      expect(bar, findsNothing);
      expect(mic, findsOneWidget);
    });

    testWidgets('a tap records hands-free; delete discards', (tester) async {
      final node = await open(tester);
      await tester.tap(mic);
      await tester.pump();
      expect(bar, findsOneWidget);
      expect(find.byKey(const ValueKey('voice-hold-mic')), findsNothing);
      input.speak(const Duration(seconds: 1));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voice-delete')));
      await tester.pump();
      await tester.pump();
      expect(bar, findsNothing);
      expect(node.sentAttachments, isEmpty);
    });

    testWidgets('a microphone that will not start says so', (tester) async {
      final node = await open(tester, microphone: FakeVoiceInput(working: {}));
      final gesture = await hold(tester);
      await tester.pump();
      expect(find.text('Не вдалося увімкнути мікрофон'), findsOneWidget);
      expect(find.text('Не вдалося обробити вкладення'), findsNothing);
      expect(bar, findsNothing);
      await gesture.up();
      await tester.pump();
      expect(node.sentAttachments, isEmpty);
    });

    testWidgets('no microphone says so', (tester) async {
      await open(
        tester,
        microphone: FakeVoiceInput(microphones: [], working: {}),
      );
      final gesture = await hold(tester);
      await tester.pump();
      expect(find.text('Мікрофон не знайдено'), findsOneWidget);
      await gesture.up();
      await tester.pump();
    });

    testWidgets('a hold too short to say anything sends nothing', (
      tester,
    ) async {
      final node = await open(tester);
      final gesture = await hold(tester);
      input.speak(const Duration(milliseconds: 200));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump();
      expect(node.sentAttachments, isEmpty);
      expect(bar, findsNothing);
    });
  });
}
