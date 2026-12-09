import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kestrel/l10n/strings.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/contact_attachment.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/chat_attachments.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/voice_message.dart';
import 'package:kestrel/node/voice_attachment.dart';
import 'package:kestrel/storage/message_attachment.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

class FakePlayback implements VoicePlayback {
  final positions = StreamController<Duration>.broadcast();
  final done = StreamController<void>.broadcast();
  int plays = 0;
  int pauses = 0;
  Duration? from;

  @override
  Stream<Duration> get position => positions.stream;

  @override
  Stream<void> get completed => done.stream;

  @override
  Future<void> play(Uint8List wav, {Duration from = Duration.zero}) async {
    plays++;
    this.from = from;
  }

  @override
  Future<void> pause() async => pauses++;

  @override
  Future<void> dispose() async {}
}

void main() {
  final alice = (name: 'Alice', address: 'ab' * 16);

  Uint8List jpeg(int w, int h) =>
      img.encodeJpg(img.Image(width: w, height: h), quality: 50);

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    List<MessageAttachment> files = const [],
    Size size = const Size(420, 860),
    VoicePlayback Function()? playback,
  }) async {
    tester.platformDispatcher.localeTestValue = const Locale('uk');
    tester.platformDispatcher.localesTestValue = [const Locale('uk')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fixtureOverrides(conn: NodeConnection.online),
          messageAttachmentsProvider(1).overrideWith((ref) async => files),
          if (playback != null)
            voicePlaybackProvider.overrideWithValue(playback),
        ],
        child: KestrelApp(
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Widget frame({
    String text = '',
    bool out = true,
    ValueChanged<SharedContact>? openContact,
  }) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 330),
    child: MessageBubbleFrame(
      messageId: 1,
      text: text,
      textBuilder: Text.new,
      out: out,
      openContact: openContact,
    ),
  );

  test('photo bubble size keeps the aspect ratio within limits', () {
    expect(photoBubbleSize(const Size(1280, 640)), const Size(260, 130));
    // tall photos get narrower, never below the minimum width
    expect(photoBubbleSize(const Size(640, 1280)), const Size(170, 340));
    expect(photoBubbleSize(const Size(100, 2000)), const Size(150, 340));
    // a wide strip keeps a minimum height and is cropped
    expect(photoBubbleSize(const Size(3000, 100)), const Size(260, 100));
    expect(
      photoBubbleSize(const Size(1280, 640), desktop: true),
      const Size(340, 170),
    );
  });

  test('photo size is read from the header', () {
    expect(photoSize(jpeg(64, 32)), const Size(64, 32));
    expect(photoSize(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test('byte counts read like people write them', () {
    final s = Strings('uk');
    expect(formatBytes(s, 900), '900 Б');
    expect(formatBytes(s, 1536), '1.5 КБ');
    expect(formatBytes(s, 300 * 1024), '300 КБ');
    expect(formatBytes(Strings('en'), 3 * 1024 * 1024), '3.0 MB');
  });

  testWidgets('a photo fills the bubble and opens full screen', (tester) async {
    await show(
      tester,
      frame(text: 'Підпис'),
      files: [
        MessageAttachment(
          name: 'photo.jpg',
          bytes: jpeg(1280, 640),
          kind: AttachmentKind.photo,
        ),
      ],
    );
    final photo = find.byKey(const ValueKey('chat-photo-1'));
    expect(photo, findsOneWidget);
    expect(tester.getSize(photo), const Size(260, 130));
    expect(find.text('Підпис'), findsOneWidget);
    // the caption sits under the photo, inside the photo's width
    expect(
      tester.getTopLeft(find.text('Підпис')).dy,
      greaterThan(tester.getBottomLeft(photo).dy),
    );

    await tester.tap(photo);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('photo-viewer')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo-save')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('photo-viewer')), findsNothing);
  });

  testWidgets('a contact card hides its text fallback and opens the chat', (
    tester,
  ) async {
    SharedContact? opened;
    await show(
      tester,
      frame(
        text: 'Ось її адреса\n${alice.name}\n${alice.address}',
        out: false,
        openContact: (c) => opened = c,
      ),
      files: [encodeContactAttachment(alice)],
    );
    expect(find.byKey(const ValueKey('contact-card-1')), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('abab…abab'), findsOneWidget);
    expect(find.text('Ось її адреса'), findsOneWidget);
    expect(find.textContaining(alice.address), findsNothing);
    await tester.tap(find.text('Написати'));
    expect(opened, alice);
  });

  testWidgets('a file shows its name and size', (tester) async {
    await show(
      tester,
      frame(),
      files: [MessageAttachment(name: 'map.pdf', bytes: Uint8List(1536))],
    );
    expect(find.text('map.pdf'), findsOneWidget);
    expect(find.text('1.5 КБ'), findsOneWidget);
  });

  testWidgets('a voice message plays in its bubble with a waveform', (
    tester,
  ) async {
    final pcm = ByteData(8000 * 3 * 2);
    for (var i = 0; i < 8000 * 3; i++) {
      pcm.setInt16(i * 2, (math.sin(i / 4) * 9000).round(), Endian.little);
    }
    final voice = encodeVoiceAttachment(pcm.buffer.asUint8List());
    final player = FakePlayback();
    await show(
      tester,
      frame(text: '📎 voice.c2', out: false),
      files: [voice],
      playback: () => player,
    );
    // decoding runs on another isolate
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pump();
    expect(find.text('📎 voice.c2'), findsNothing);
    expect(
      find.byKey(const ValueKey('voice-message-waveform')),
      findsOneWidget,
    );
    expect(find.text('0:03'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.byKey(const ValueKey('voice-play')));
    await tester.pump();
    expect(player.plays, 1);
    expect(find.bySemanticsLabel('Пауза'), findsOneWidget);
    player.positions.add(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('0:02'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.byKey(const ValueKey('voice-play')));
    await tester.pump();
    expect(player.pauses, 1);
    expect(find.bySemanticsLabel('Слухати'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('voice-play')));
    await tester.pump();
    expect(player.from, const Duration(seconds: 1));
    player.done.add(null);
    await tester.pump();
    expect(find.text('0:03'), findsOneWidget);
    expect(find.bySemanticsLabel('Слухати'), findsOneWidget);
  });

  testWidgets('the contact picker searches by name and address', (
    tester,
  ) async {
    await show(
      tester,
      SizedBox(
        height: 500,
        child: Builder(
          builder: (context) => Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => ContactPicker(
                contacts: [alice, (name: 'cd' * 16, address: 'cd' * 16)],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Alice'), findsOneWidget);
    // an unnamed peer shows its short address and a placeholder avatar
    expect(find.text('cdcd…cdcd'), findsNWidgets(2));
    await tester.enterText(find.byType(TextField), 'cdcd');
    await tester.pump();
    expect(find.text('Alice'), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('Нічого не знайдено'), findsOneWidget);
  });

  group('attach sheet', () {
    Future<List<String>> tiles(WidgetTester tester) async {
      await show(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showAttachSheet(context, enabled: true),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return [
        for (final k in ['camera', 'gallery', 'file', 'contact'])
          if (find.byKey(ValueKey('attach-$k')).evaluate().isNotEmpty) k,
      ];
    }

    testWidgets('phones choose camera or gallery', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        expect(await tiles(tester), ['camera', 'gallery', 'file', 'contact']);
        expect(find.text('Камера'), findsOneWidget);
        expect(find.text('Галерея'), findsOneWidget);
        expect(find.text('Скоро'), findsNWidgets(2));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('without a camera there is one photo tile', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        expect(await tiles(tester), ['gallery', 'file', 'contact']);
        expect(find.text('Фото'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
