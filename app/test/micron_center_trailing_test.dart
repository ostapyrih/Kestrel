import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
  });

  for (final (tag, align) in [('c', 'centred'), ('r', 'right-aligned')]) {
    testWidgets('$align art keeps trailing spaces in the grid', (tester) async {
      tester.view.physicalSize = const Size(600, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      // Same width in columns; the first row ends in (coloured) spaces.
      final doc = parseMicron(
        '`$tag\n'
        '`B44f/|__  `b\n'
        '`B44f/|__|/`b\n',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MicronView(document: doc, onLink: (_, _) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final paras = tester
          .renderObjectList<RenderParagraph>(find.byType(RichText))
          .where((p) => p.text.toPlainText().startsWith('/'))
          .toList();
      expect(paras, hasLength(2));
      double left(RenderParagraph p) => p
          .localToGlobal(
            p
                .getBoxesForSelection(
                  const TextSelection(baseOffset: 0, extentOffset: 1),
                )
                .first
                .toRect()
                .topLeft,
          )
          .dx;
      expect(left(paras[0]), closeTo(left(paras[1]), 0.5));
    });
  }
}
