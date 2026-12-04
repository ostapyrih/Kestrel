import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/nomadnet/nomad_providers.dart';
import 'package:kestrel/nomadnet/nomad_screen.dart';
import 'package:kestrel/nomadnet/nomad_service.dart';
import 'package:kestrel/nomadnet/nomad_store.dart';
import 'package:kestrel/storage/database.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixtures.dart';
import 'support/nomad_fakes.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  /// While a page connects the progress bar runs every frame. It must not
  /// repaint the rest of the window (on an old Mac that, with the glass blur,
  /// kept the CPU at 100%).
  testWidgets('connecting repaints only the progress bar', (tester) async {
    tester.view.physicalSize = const Size(1300, 860) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    late AppDatabase adb;
    late NomadService service;
    await tester.runAsync(() async {
      adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      final store = NomadStore(adb);
      for (var i = 0; i < 40; i++) {
        await store.upsertAnnounced(
          i.toRadixString(16).padLeft(32, 'a'),
          name: 'Node $i',
          hops: 2,
          nowMs: 1000 + i,
        );
      }
      service = NomadService(
        node: FakeNode(),
        store: store,
        saver: FakeSaver(),
        fetchOverride: (h, p, {data, identify = false}) =>
            FakeFetch(p, data, identify),
      );
    });
    addTearDown(() => tester.runAsync(adb.close));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fixtureOverrides(conn: NodeConnection.online),
          nomadServiceProvider.overrideWithValue(service),
        ],
        child: const KestrelApp(home: NomadScreen()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('Node 39'));
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.byKey(const ValueKey('nn-progress')), findsOneWidget);
    // past the tap's ink splash
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // only the bar itself repaints: no text of the page or the lists
    final texts = <String>[];
    debugProfilePaintsEnabled = true;
    debugOnProfilePaint = (r) {
      if (r is RenderParagraph) texts.add(r.text.toPlainText());
    };
    try {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugProfilePaintsEnabled = false;
      debugOnProfilePaint = null;
    }
    expect(texts, isEmpty);
  });
}
