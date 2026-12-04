import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/nomadnet/micron/micron_view.dart';
import 'package:kestrel/nomadnet/nomad_providers.dart';
import 'package:kestrel/nomadnet/nomad_screen.dart';
import 'package:kestrel/nomadnet/nomad_service.dart';
import 'package:kestrel/nomadnet/nomad_store.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/main.dart';
import 'package:reticulum/reticulum.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixtures.dart';
import 'support/nomad_fakes.dart';

const hA = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const hB = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase adb;
  late NomadStore store;
  late List<FakeFetch> requests;
  late NomadService service;

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(420, 860),
    Widget home = const NomadScreen(),
    Locale locale = const Locale('uk'),
  }) async {
    tester.platformDispatcher.localeTestValue = locale;
    tester.platformDispatcher.localesTestValue = [locale];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.runAsync(() async {
      adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      store = NomadStore(adb);
      requests = [];
      await store.upsertAnnounced(hA, name: 'Alpha Node', hops: 3, nowMs: 1000);
      await store.upsertAnnounced(
        hB,
        name: 'Beta Node',
        hops: 1,
        lora: true,
        nowMs: 2000,
      );
      service = NomadService(
        node: FakeNode(),
        store: store,
        saver: FakeSaver(),
        fetchOverride: (h, path, {data, identify = false}) {
          final f = FakeFetch(path, data, identify);
          requests.add(f);
          return f;
        },
      );
    });
    addTearDown(() => tester.runAsync(adb.close));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fixtureOverrides(conn: NodeConnection.online),
          nomadServiceProvider.overrideWithValue(service),
        ],
        child: KestrelApp(home: home),
      ),
    );
    await settle(tester);
  }

  Future<void> openNodes(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('nn-seg-1')));
    await settle(tester);
    await tester.pumpAndSettle();
  }

  Future<void> openPage(WidgetTester tester, String name, String markup) async {
    await tester.tap(find.text(name));
    await settle(tester);
    requests.last.respond(markup);
    await settle(tester);
    await tester.pumpAndSettle();
  }

  testWidgets('node list: sorted by last announce, search, favourites', (
    tester,
  ) async {
    await show(tester);
    expect(find.text('Вузли · 2'), findsOneWidget);
    await openNodes(tester);
    // the list replaces the page under the same bar, no new screen
    expect(find.byKey(const ValueKey('nn-nodes-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('nn-seg-0')), findsOneWidget);
    final tiles = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey &&
          '${(w.key! as ValueKey).value}'.startsWith('nn-node-'),
    );
    expect(tiles, findsNWidgets(2));
    // Beta was heard over LoRa: tagged; Alpha is not
    expect(find.byKey(ValueKey('nn-lora-$hB')), findsOneWidget);
    expect(find.byKey(ValueKey('nn-lora-$hA')), findsNothing);
    // Beta announced later -> first
    expect(
      tester.getTopLeft(find.text('Beta Node')).dy,
      lessThan(tester.getTopLeft(find.text('Alpha Node')).dy),
    );
    await tester.enterText(find.byKey(const ValueKey('nn-search')), 'alp');
    await tester.pump();
    expect(find.text('Beta Node'), findsNothing);
    expect(find.text('Alpha Node'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('nn-search')), '');
    await tester.pump();

    // star Alpha: it moves to the top
    await tester.tap(find.byKey(const ValueKey('nn-star-$hA')));
    await settle(tester);
    expect(
      tester.getTopLeft(find.text('Alpha Node')).dy,
      lessThan(tester.getTopLeft(find.text('Beta Node')).dy),
    );
    expect((await tester.runAsync(() => store.node(hA)))!.favourite, isTrue);
  });

  testWidgets('sort by name', (tester) async {
    await show(tester);
    await openNodes(tester);
    await tester.tap(find.byKey(const ValueKey('nn-sort-1')));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Alpha Node')).dy,
      lessThan(tester.getTopLeft(find.text('Beta Node')).dy),
    );
  });

  testWidgets('narrow: tapping a node opens the browser and shows the page', (
    tester,
  ) async {
    await show(tester);
    expect(find.byKey(const ValueKey('nn-open-nodes')), findsOneWidget);
    await openNodes(tester);
    await tester.tap(find.text('Beta Node'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.byKey(const ValueKey('nn-nodes-list')),
      findsNothing,
      reason: 'back on the page',
    );
    expect(requests.single.path, '/page/index.mu');
    expect(find.byKey(const ValueKey('nn-progress')), findsOneWidget);
    requests.single.progressC.add(
      const NomadProgress(NomadPhase.connecting, hops: 1),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('nn-status')), findsOneWidget);
    expect(find.textContaining('Зʼєднання'), findsWidgets);
    expect(find.textContaining('1 стрибок'), findsWidgets);
    requests.single.respond('>Welcome\n`[Next`:/page/n.mu]');
    await settle(tester);
    expect(find.byType(MicronView), findsOneWidget);
    expect(find.text('Welcome'), findsWidgets);
    expect(find.byKey(const ValueKey('nn-progress')), findsNothing);
    // the address pill names the node and the path
    expect(find.textContaining('Beta Node', findRichText: true), findsWidgets);
  });

  testWidgets('failure banner with retry', (tester) async {
    await show(tester);
    await openNodes(tester);
    await tester.tap(find.text('Beta Node'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 600));
    requests.single.fail(NomadFailure.noPath);
    await settle(tester);
    expect(find.byKey(const ValueKey('nn-failure')), findsOneWidget);
    expect(find.textContaining('Шлях до вузла не знайдено'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nn-retry')));
    await settle(tester);
    expect(requests.length, 2);
  });

  testWidgets('address pill: malformed address is reported, valid one loads', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('nn-address-pill')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('nn-address')), 'zzz');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await settle(tester);
    expect(find.textContaining('Некоректна адреса'), findsOneWidget);
    expect(requests, isEmpty);
    await tester.tap(find.byKey(const ValueKey('nn-address-pill')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('nn-address')),
      '$hA:/page/x.mu',
    );
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await settle(tester);
    expect(requests.single.path, '/page/x.mu');
  });

  testWidgets('English strings', (tester) async {
    await show(tester, locale: const Locale('en'));
    expect(find.text('Page'), findsOneWidget);
    expect(find.text('Nodes · 2'), findsOneWidget);
    expect(find.text('Bookmarks'), findsOneWidget);
  });

  testWidgets('bookmarks and history page: open, clear history', (
    tester,
  ) async {
    await show(tester);
    await tester.runAsync(() async {
      await store.addBookmark('$hA:/page/a.mu', 'Alpha home');
      await store.addHistory('$hB:/page/b.mu', 'Beta page');
    });
    await tester.tap(find.byKey(const ValueKey('nn-seg-2')));
    await settle(tester);
    await tester.pumpAndSettle();
    // in place, under the same bar: no new screen
    expect(find.byKey(const ValueKey('nn-bookmarks-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('nn-seg-0')), findsOneWidget);
    expect(find.text('Закладки й історія'), findsNothing);
    expect(find.text('Alpha home'), findsOneWidget);
    expect(find.text('Alpha Node : /page/a.mu'), findsOneWidget);
    expect(find.text('Beta page'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nn-clear-history')));
    await settle(tester);
    expect(find.text('Beta page'), findsNothing);
    await tester.tap(find.text('Alpha home'));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('nn-bookmarks-list')), findsNothing);
    expect(requests.single.path, '/page/a.mu');
  });

  testWidgets('identify asks first, then the node sees the address', (
    tester,
  ) async {
    await show(tester, size: const Size(1200, 800));
    await openPage(tester, 'Beta Node', '>T');
    await tester.tap(find.byKey(const ValueKey('nn-identify')));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Представитись вузлу «Beta Node»?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nn-identify-cancel')));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => store.node(hB)))!.identify, isFalse);
    await tester.tap(find.byKey(const ValueKey('nn-identify')));
    await settle(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nn-identify-ok')));
    await settle(tester);
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => store.node(hB)))!.identify, isTrue);
    expect(find.text('Представлено'), findsOneWidget);
    // the same button turns it off, without asking
    await tester.tap(find.byKey(const ValueKey('nn-identify')));
    await settle(tester);
    await tester.pumpAndSettle();
    expect((await tester.runAsync(() => store.node(hB)))!.identify, isFalse);
  });

  testWidgets('wide: list and browser side by side, no route push', (
    tester,
  ) async {
    await show(tester, size: const Size(1200, 800));
    expect(find.byType(NodeListPane), findsOneWidget);
    expect(find.byType(BrowserPane), findsOneWidget);
    expect(find.text('Браузер'), findsOneWidget);
    expect(
      find.text('Оберіть вузол зі списку або введіть адресу'),
      findsOneWidget,
    );
    await openPage(tester, 'Beta Node', '>Hello\nbody');
    expect(find.byType(NodeListPane), findsOneWidget);
    expect(find.byType(MicronView), findsOneWidget);
    // back is disabled on the first page
    final back = tester.widget<InkWell>(find.byKey(const ValueKey('nn-back')));
    expect(back.onTap, isNull);
    // the address shows the node name and the path
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('nn-address')),
    );
    expect(field.controller!.text, 'Beta Node : /page/index.mu');
  });

  testWidgets('wide: history is grouped by day with the sync footer', (
    tester,
  ) async {
    await show(tester, size: const Size(1200, 800));
    await openPage(tester, 'Beta Node', '>Hello');
    await tester.tap(find.byKey(const ValueKey('nn-tab-2')));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.text('Сьогодні'), findsOneWidget);
    expect(find.text('Hello'), findsWidgets);
    expect(find.text('Beta Node : /page/index.mu'), findsWidgets);
    expect(
      find.text('Зберігається 500 останніх, синхронізується між пристроями'),
      findsOneWidget,
    );
  });

  testWidgets('the Browser tab opens the pages screen', (tester) async {
    await show(tester, home: const HomeShell());
    expect(find.byType(NomadScreen), findsNothing);
    await tester.tap(find.byKey(const ValueKey('tab-browser')));
    await settle(tester);
    expect(find.byType(NomadScreen), findsOneWidget);
  });

  testWidgets('copy address puts the URL on the clipboard', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(tester, size: const Size(1200, 800));
    await openPage(tester, 'Beta Node', '>T');
    await tester.tap(find.byKey(const ValueKey('nn-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Копіювати адресу'));
    await tester.pumpAndSettle();
    expect(copied, '$hB:/page/index.mu');
  });

  testWidgets('menu: wrap long lines and zoom are saved per node', (
    tester,
  ) async {
    await show(tester, size: const Size(1200, 800));
    await openPage(tester, 'Beta Node', '>T');
    Future<void> pick(String text) async {
      await tester.tap(find.byKey(const ValueKey('nn-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await settle(tester);
    }

    expect(tester.widget<MicronView>(find.byType(MicronView)).wrapAll, isFalse);
    await pick('Переносити довгі рядки');
    expect(tester.widget<MicronView>(find.byType(MicronView)).wrapAll, isTrue);
    await pick('Збільшити текст');
    expect(
      tester.widget<MicronView>(find.byType(MicronView)).zoom,
      greaterThan(1),
    );
    final row = await tester.runAsync(() => store.node(hB));
    expect(row!.wrapAll, isTrue);
    expect(row.fontScale, greaterThan(1));
    await pick('Підібрати за шириною');
    expect(tester.widget<MicronView>(find.byType(MicronView)).zoom, 1);
  });
}

/// Lets async work (sqlite on a real isolate, streams) finish.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}
