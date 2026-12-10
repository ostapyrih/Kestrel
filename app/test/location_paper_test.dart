
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/attachment_fields.dart';
import 'package:kestrel/node/location_fields.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/chat_attachments.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/location_share.dart';
import 'package:kestrel/screens/paper_message.dart';
import 'package:kestrel/storage/chat_target.dart';
import 'package:kestrel/storage/message_attachment.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';

import 'support/fixtures.dart';

String hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final kyiv = GeoFix(
    lat: 50.4501,
    lon: 30.5234,
    accuracy: 12.34,
    altitude: 178.5,
    speed: 1.25,
    bearing: -12.5,
    at: DateTime.fromMillisecondsSinceEpoch(1765370000 * 1000),
  );

  group('Sideband telemetry', () {
    test('matches the Python encoding byte for byte', () {
      // tools: umsgpack.packb({1: t, 2: [struct-packed location fields]})
      final packed = encodeTelemetry(
        kyiv,
        now: DateTime.fromMillisecondsSinceEpoch(1765370005 * 1000),
      );
      expect(
        hex(packed),
        '8201ce693968950297c4040301ceb4c40401d1c008c404000045bac4040000007d'
        'c404fffffb1ec40204d2ce69396890',
      );
    });

    test('decodes back to the same position', () {
      final fix = decodeTelemetry(encodeTelemetry(kyiv))!;
      expect(fix.lat, closeTo(50.4501, 1e-6));
      expect(fix.lon, closeTo(30.5234, 1e-6));
      expect(fix.accuracy, closeTo(12.34, 1e-2));
      expect(fix.altitude, closeTo(178.5, 1e-2));
      expect(fix.bearing, closeTo(-12.5, 1e-2));
      expect(fix.at, kyiv.at);
    });

    test('rejects junk and impossible coordinates', () {
      expect(decodeTelemetry(Uint8List.fromList([1, 2, 3])), isNull);
      final bad = GeoFix(lat: 95, lon: 0, at: kyiv.at);
      expect(decodeTelemetry(encodeTelemetry(bad)), isNull);
    });

    test('travels in the telemetry field and reads back as a location', () {
      final fields = encodeFileAttachments([encodeLocationAttachment(kyiv)]);
      expect(fields[LxmfField.telemetry], isA<Uint8List>());
      final files = readFileAttachments(fields);
      expect(files.single.kind, AttachmentKind.location);
      expect(readLocationAttachment(files.single)!.coords, kyiv.coords);
      expect(attachmentFallbackText(files.single), locationFallbackText(kyiv));
      expect(locationFallbackText(kyiv), contains('openstreetmap.org'));
    });
  });

  final alice = ChatTarget(
    chatId: 1,
    identity: 'B',
    peer: 'ab' * 16,
    name: 'Alice',
  );

  Future<FakeNode> show(
    WidgetTester tester,
    void Function(BuildContext) open, {
    LocationSource? source,
    Size size = const Size(420, 860),
  }) async {
    final node = FakeNode();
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
          ...fixtureOverrides(conn: NodeConnection.online, node: node),
          if (source != null) locationSourceProvider.overrideWithValue(source),
        ],
        child: KestrelApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return node;
  }

  testWidgets('the attach sheet offers location and paper', (tester) async {
    AttachChoice? picked;
    await show(tester, (context) async {
      picked = await showAttachSheet(
        context,
        enabled: true,
        location: true,
        paper: true,
      );
    });
    expect(find.text('Скоро'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('attach-location')));
    await tester.pumpAndSettle();
    expect(picked, AttachChoice.location);
  });

  group('location', () {
    testWidgets('sends the current position once', (tester) async {
      final node = await show(
        tester,
        (c) => openLocationShare(c, target: alice, name: 'Alice'),
        source: () async => kyiv,
      );
      expect(find.textContaining('50.45010'), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('loc-send-once')));
      await tester.pumpAndSettle();
      final (chat, files, caption) = node.sentAttachments.single;
      expect(chat, 1);
      expect(files.single.kind, AttachmentKind.location);
      expect(caption, locationFallbackText(kyiv));
      expect(find.byKey(const ValueKey('loc-pane')), findsNothing);
      expect(node.locationUpdates, isEmpty);
    });

    testWidgets('live sharing moves the bubble until it ends', (
      tester,
    ) async {
      var lat = 50.0;
      final node = await show(
        tester,
        (c) => openLocationShare(c, target: alice, name: 'Alice'),
        source: () async {
          lat += 0.001;
          return GeoFix(lat: lat, lon: 30, at: DateTime.now());
        },
      );
      await tester.ensureVisible(find.byKey(const ValueKey('loc-live-start')));
      await tester.tap(find.byKey(const ValueKey('loc-live-start')));
      await tester.pumpAndSettle();
      expect(node.sentAttachments, hasLength(1));
      await tester.pump(LiveLocations.onlineEvery);
      await tester.pump();
      expect(node.locationUpdates, hasLength(1));
      expect(node.locationUpdates.single.$1, 1);
      await tester.pump(LiveLocations.onlineEvery);
      await tester.pump();
      expect(node.locationUpdates, hasLength(2));
      // 15 minutes is the default length
      for (var i = 0; i < 16; i++) {
        await tester.pump(LiveLocations.onlineEvery);
      }
      final count = node.locationUpdates.length;
      await tester.pump(LiveLocations.onlineEvery * 3);
      expect(node.locationUpdates.length, count);
    });

    testWidgets('desktop takes typed coordinates without a fix', (
      tester,
    ) async {
      final node = await show(
        tester,
        (c) => openLocationShare(c, target: alice, name: 'Alice'),
        source: () async => throw const LocationUnavailable(LocationError.off),
        size: const Size(1280, 860),
      );
      await tester.enterText(find.byKey(const ValueKey('loc-lat')), '49,84');
      await tester.enterText(find.byKey(const ValueKey('loc-lon')), '24.03');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('loc-send-once')));
      await tester.pumpAndSettle();
      final fix = readLocationAttachment(
        node.sentAttachments.single.$2.single,
      )!;
      expect(fix.lat, closeTo(49.84, 1e-6));
      expect(fix.lon, closeTo(24.03, 1e-6));
    });

    testWidgets('a location bubble shows the place and a map link', (
      tester,
    ) async {
      await show(
        tester,
        (c) => showDialog<void>(
          context: c,
          builder: (_) => Center(child: LocationCard(fix: kyiv)),
        ),
      );
      expect(find.text(kyiv.coords), findsOneWidget);
      expect(find.text('Відкрити на карті'), findsOneWidget);
    });
  });

  group('paper', () {
    testWidgets('writes a QR code from the composer text', (tester) async {
      final node = await show(
        tester,
        (c) => openPaperMessage(c, target: alice, name: 'Alice', text: 'hi'),
      );
      expect(find.byKey(const ValueKey('paper-qr')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('paper-make')));
      await tester.pumpAndSettle();
      expect(node.papers.single, ('ab' * 16, 'hi'));
      expect(find.byKey(const ValueKey('paper-qr')), findsOneWidget);
      expect(find.byKey(const ValueKey('paper-copy')), findsOneWidget);
    });

    testWidgets('an unknown key explains why', (tester) async {
      late FakeNode node;
      node = await show(
        tester,
        (c) => openPaperMessage(c, target: alice, name: 'Alice', text: 'hi'),
      );
      node.paperError = PaperRecipientUnknown();
      await tester.tap(find.byKey(const ValueKey('paper-make')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('paper-qr')), findsNothing);
    });

    testWidgets('reads a pasted code', (tester) async {
      final node = await show(
        tester,
        (c) => openPaperMessage(c, target: alice, name: 'Alice', text: ''),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': ' LXM://abc '}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('paper-paste')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('paper-paste')));
      await tester.pumpAndSettle();
      // a code on the clipboard fills the field
      expect(find.text('LXM://abc'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('paper-paste-field')),
        'lxm://abc',
      );
      await tester.tap(find.byKey(const ValueKey('paper-paste-read')));
      await tester.pumpAndSettle();
      expect(node.paperReads, ['lxm://abc']);
    });
  });

  test('paper fits the text budget of one QR', () {
    expect(paperTextBudget, greaterThan(1500));
    expect(paperTextBudget, lessThan(LXMessage.paperMdu));
  });
}
