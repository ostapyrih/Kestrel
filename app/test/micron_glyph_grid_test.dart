import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/nomadnet/micron/micron_glyphs.dart';
import 'package:kestrel/nomadnet/micron/micron_layout.dart';
import 'package:kestrel/nomadnet/micron/micron_parser.dart';
import 'package:kestrel/nomadnet/micron/micron_view.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader(micronFontFamily);
    for (final f in ['Regular', 'Bold']) {
      final bytes = File('assets/fonts/JetBrainsMono-$f.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
    // The test engine has no system fonts: a glyph missing from JetBrains
    // Mono would draw its 600-unit tofu. A proportional fallback (Inter has
    // arrows, shapes and symbols, none 600 units wide) brings the drift seen
    // on real devices.
    final fallback = FontLoader(micronFontFallback.first);
    final inter = File('assets/fonts/inter/Inter-Regular.ttf')
        .readAsBytesSync();
    fallback.addFont(Future.value(ByteData.view(inter.buffer)));
    await fallback.load();
  });

  const style = TextStyle(
    fontFamily: micronFontFamily,
    fontFamilyFallback: micronFontFallback,
    fontSize: 14,
  );

  testWidgets('ASCII and glyphs of the page font need no correction', (
    _,
  ) async {
    expect(micronGridRuns('hello', style, TextScaler.noScaling), isNull);
    // box drawing and blocks are in JetBrains Mono
    expect(micronGridRuns('┌─┐█▓', style, TextScaler.noScaling), isNull);
  });

  testWidgets('glyphs from a fallback font get their own spaced run', (
    _,
  ) async {
    final runs = micronGridRuns('ab★★c', style, TextScaler.noScaling)!;
    expect(runs.first, ('ab', null));
    // a run of equally wide glyphs stays one span
    expect(runs[1].$1, '★★');
    expect(runs[1].$2, isNotNull);
    expect(runs.last, ('c', null));
  });

  testWidgets('glyphs missing from the page font keep the column grid', (
    tester,
  ) async {
    // Braille, arrows, geometric shapes and symbols are not in JetBrains
    // Mono; each must still advance exactly one cell, like ASCII does.
    const lines = ['xxxxxxxx|', '⣿⣀⠿⡇⢸⣿⣿⣿|', '→←↗▶◆●☀★|', 'ab⣿c→d▲e|'];
    final doc = parseMicron(lines.join('\n'));
    final key = GlobalKey<MicronViewState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MicronView(key: key, document: doc, onLink: (_, _) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cw = key.currentState!.effectiveFontSize * micronCharEm;
    final paragraphs = tester
        .renderObjectList<RenderParagraph>(find.byType(RichText))
        .toList();
    for (final line in lines) {
      final p = paragraphs.firstWhere(
        (p) => p.text.toPlainText() == line,
        orElse: () => throw StateError('no paragraph for $line'),
      );
      final bar = line.indexOf('|');
      final x = p.getOffsetForCaret(TextPosition(offset: bar), Rect.zero).dx;
      expect(x, closeTo(8 * cw, 0.5), reason: line);
    }
  });
}
