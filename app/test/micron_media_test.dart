import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/nomadnet/micron/micron_parser.dart';
import 'package:kestrel/nomadnet/micron/micron_view.dart';
import 'package:material_ui/material_ui.dart';

/// A 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Taps the link [label] (the page uses tap recognizers on text spans).
void tapLink(WidgetTester tester, String label) {
  for (final t in tester.widgetList<Text>(find.byType(Text))) {
    final root = t.textSpan;
    if (root is! TextSpan) continue;
    for (final c in root.children ?? const <InlineSpan>[]) {
      if (c is TextSpan && c.text == label) {
        (c.recognizer! as dynamic).onTap!();
        return;
      }
    }
  }
  fail('link $label not found');
}

void main() {
  group('parser', () {
    test('an image line becomes an image block', () {
      final b = parseMicron('`(A map`w=40`h=10`a=c`:/media/map.webp)').blocks;
      expect(b.single.kind, MicronBlockKind.image);
      expect(b.single.image!.alt, 'A map');
      expect(b.single.image!.url, ':/media/map.webp');
      expect(b.single.image!.width, 40);
      expect(b.single.image!.height, 10);
      expect(b.single.align, MicronAlign.center);
    });

    test('a partial line becomes a partial block', () {
      final p = parseMicron('`{:/page/clock.mu`30`pid=clock|name}')
          .blocks
          .single
          .partial!;
      expect(p.url, ':/page/clock.mu');
      expect(p.refreshSeconds, 30);
      expect(p.id, 'clock');
      expect(p.fields, ['pid=clock', 'name']);
    });

    test('refresh under a second means never; a bad one drops it', () {
      expect(
        parseMicron('`{:/p.mu`0.5}').blocks.single.partial!.refreshSeconds,
        isNull,
      );
      expect(parseMicron('`{:/p.mu`soon}').blocks, isEmpty);
      expect(parseMicron('`{:/p.mu').blocks, isEmpty);
    });
  });

  Future<void> show(
    WidgetTester tester,
    String markup, {
    MicronImageLoader? loadImage,
    bool auto = true,
    MicronPartialLoader? loadPartial,
    List<String>? links,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MicronView(
            document: parseMicron(markup),
            onLink: (t, _) => links?.add(t),
            loadImage: loadImage,
            autoLoadImages: auto,
            loadPartial: loadPartial,
          ),
        ),
      ),
    );
  }

  testWidgets('an image loads and is drawn', (tester) async {
    final asked = <String>[];
    await show(
      tester,
      '`(map`:/media/m.png)',
      loadImage: (u) async {
        asked.add(u);
        return Uint8List.fromList(_png);
      },
    );
    await tester.pumpAndSettle();
    expect(asked, [':/media/m.png']);
    expect(
      find.byWidgetPredicate((w) => w is Image, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('on a slow link an image waits for a tap', (tester) async {
    var asked = 0;
    await show(
      tester,
      '`(map`:/media/m.png)',
      auto: false,
      loadImage: (u) async {
        asked++;
        return Uint8List.fromList(_png);
      },
    );
    await tester.pump();
    expect(asked, 0);
    expect(find.text('[▸ map]'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('micron-image-load')));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(
      find.byWidgetPredicate((w) => w is Image, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('an image that fails shows NomadNet\'s error line', (
    tester,
  ) async {
    await show(
      tester,
      '`(map`:/media/m.png)',
      loadImage: (u) async => throw Exception('no'),
    );
    await tester.pumpAndSettle();
    expect(find.text('[⚠ Error loading image: map]'), findsOneWidget);
  });

  testWidgets('a partial shows ⧖, then its page; p: links reload it', (
    tester,
  ) async {
    final calls = <(String, Map<String, String>?)>[];
    final pending = <Completer<String>>[];
    final links = <String>[];
    await show(
      tester,
      'Clock:\n`{:/page/clock.mu`0`pid=clock}\n`[Refresh`p:clock]\n`[Away`:/x.mu]',
      links: links,
      loadPartial: (u, d) {
        calls.add((u, d));
        final c = Completer<String>();
        pending.add(c);
        return c.future;
      },
    );
    await tester.pump();
    expect(find.text('⧖'), findsOneWidget);
    expect(calls.single.$1, ':/page/clock.mu');
    expect(calls.single.$2, {'var_pid': 'clock'});
    pending.last.complete('`!12:00`!');
    await tester.pumpAndSettle();
    expect(find.textContaining('12:00', findRichText: true), findsOneWidget);

    tapLink(tester, 'Away');
    await tester.pump();
    expect(links, [':/x.mu']);
    links.clear();
    tapLink(tester, 'Refresh');
    await tester.pump();
    expect(calls, hasLength(2), reason: 'p:clock reloaded the partial');
    expect(links, isEmpty, reason: 'p: links do not navigate');
    pending.last.complete('12:01');
    await tester.pumpAndSettle();
    expect(find.textContaining('12:01', findRichText: true), findsOneWidget);
  });

  testWidgets('a partial refreshes on its own', (tester) async {
    var n = 0;
    await show(
      tester,
      '`{:/page/clock.mu`5}',
      loadPartial: (u, d) async => 'tick ${++n}',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('tick 1', findRichText: true), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('tick 2', findRichText: true), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a partial that fails says so', (tester) async {
    await show(
      tester,
      '`{:/page/clock.mu}',
      loadPartial: (u, d) async => throw Exception('x'),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not load partial :/page/clock.mu: The resource transfer failed',
      ),
      findsOneWidget,
    );
  });
}
