import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/heard.dart';
import 'package:kestrel/node/heard_providers.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/nomadnet/nomad_providers.dart';
import 'package:kestrel/nomadnet/nomad_service.dart';
import 'package:kestrel/nomadnet/nomad_store.dart';
import 'package:kestrel/providers.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/screens/nodes_screen.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart' show shortHash;
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixtures.dart';
import 'support/nomad_fakes.dart';

const _person = 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1';
const _page = 'b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2';
const _hub = 'c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3';
const _mail = 'd4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4';
const _hub2 = 'e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase adb;
  late NomadService nomad;
  late ProviderContainer container;

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(420, 860),
    FakeNode? node,
  }) async {
    tester.platformDispatcher.localeTestValue = const Locale('uk');
    tester.platformDispatcher.localesTestValue = [const Locale('uk')];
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
      final now = DateTime.now().millisecondsSinceEpoch;
      await HeardStore(adb).record([
        HeardEntry(
          hash: _person,
          kind: HeardKind.person,
          name: 'Оксана',
          hops: 2,
          at: now - 60000,
          lora: true,
          rssi: -97,
          snr: 6,
        ),
        HeardEntry(
          hash: _page,
          kind: HeardKind.page,
          name: 'Міська дошка',
          hops: 3,
          at: now - 4 * 60000,
        ),
        HeardEntry(
          hash: _hub,
          kind: HeardKind.hub,
          name: 'Київ RRC',
          hops: 2,
          at: now - 5 * 60000,
        ),
        HeardEntry(
          hash: _hub2,
          kind: HeardKind.hub,
          name: 'Київ RRC',
          hops: 4,
          at: now - 7 * 60000,
        ),
        HeardEntry(
          hash: _mail,
          kind: HeardKind.prop,
          name: 'Київ-пошта',
          hops: 2,
          at: now - 6 * 60000,
        ),
      ]);
      nomad = NomadService(
        node: FakeNode(),
        store: NomadStore(adb),
        saver: FakeSaver(),
        fetchOverride: (h, path, {data, identify = false}) =>
            FakeFetch(path, data, identify),
      );
    });
    addTearDown(() => tester.runAsync(adb.close));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fixtureOverrides(conn: NodeConnection.online, node: node),
          heardStoreProvider.overrideWithValue(HeardStore(adb)),
          nomadServiceProvider.overrideWithValue(nomad),
        ],
        child: const KestrelApp(home: NodesScreen()),
      ),
    );
    container = ProviderScope.containerOf(
      tester.element(find.byType(NodesScreen)),
    );
    await _settle(tester);
  }

  Finder rows() => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey &&
        '${(w.key! as ValueKey).value}'.startsWith('nodes-row-'),
  );

  testWidgets('phone: everything heard, filters, the LoRa tag', (tester) async {
    await show(tester);
    expect(rows(), findsNWidgets(5));
    expect(find.textContaining('5 вузлів чути'), findsOneWidget);
    // newest first, the kind and hops under the name
    expect(
      tester.getTopLeft(find.text('Оксана')).dy,
      lessThan(tester.getTopLeft(find.text('Міська дошка')).dy),
    );
    expect(find.textContaining('людина · 2 стрибки · 1 хв тому'), findsOne);
    expect(find.textContaining('сторінка · 3 стрибки'), findsOne);
    // two hubs with one name: both show their short address
    expect(find.textContaining('хаб кімнат · ${shortHash(_hub)}'), findsOne);
    expect(find.textContaining('хаб кімнат · ${shortHash(_hub2)}'), findsOne);
    expect(find.textContaining('вузол пошти'), findsOne);
    expect(find.byKey(const ValueKey('nodes-lora-$_person')), findsOneWidget);
    expect(find.byKey(const ValueKey('nodes-lora-$_page')), findsNothing);

    // "Сторінки"
    await tester.tap(find.byKey(const ValueKey('nodes-filter-2')));
    await _settle(tester);
    expect(rows(), findsOneWidget);
    expect(find.text('Міська дошка'), findsOneWidget);
    // "Люди", then a search that matches nobody
    await tester.tap(find.byKey(const ValueKey('nodes-filter-1')));
    await _settle(tester);
    expect(find.text('Оксана'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('nodes-search')), 'zzz');
    await _settle(tester);
    expect(rows(), findsNothing);
    expect(find.text('Нічого не знайдено'), findsOneWidget);
  });

  testWidgets('phone: a page opens in the browser section', (tester) async {
    await show(tester);
    await tester.tap(find.text('Міська дошка'));
    await _settle(tester);
    expect(container.read(homeSectionProvider), HomeSection.browser);
    expect(nomad.browser.target?.hashHex, _page);
  });

  testWidgets('phone: the map button opens the planned map', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('nodes-map-open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nodes-map')), findsOneWidget);
    expect(find.text('Карта вузлів'), findsOneWidget);
  });

  testWidgets('desktop: the map takes the right pane until a node is picked', (
    tester,
  ) async {
    await show(tester, size: const Size(1300, 860));
    await tester.tap(find.byKey(const ValueKey('nodes-map-open')));
    await tester.pump();
    expect(find.byKey(const ValueKey('nodes-map')), findsOneWidget);
    await tester.tap(find.text('Оксана'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('nodes-map')), findsNothing);
    expect(find.byKey(const ValueKey('nodes-detail-$_person')), findsOneWidget);
  });

  testWidgets('phone: a hub says rooms come later', (tester) async {
    await show(tester);
    await tester.tap(find.text('Київ RRC').first);
    await tester.pump();
    expect(find.textContaining('Кімнати RRC'), findsOneWidget);
  });

  testWidgets('desktop: the selected node with its LoRa signal and actions', (
    tester,
  ) async {
    await show(tester, size: const Size(1300, 860));
    expect(find.text('5 чути'), findsOneWidget);
    expect(find.text('Виберіть вузол зі списку'), findsOneWidget);
    await tester.tap(find.text('Оксана'));
    await _settle(tester);
    expect(find.byKey(const ValueKey('nodes-detail-$_person')), findsOneWidget);
    expect(find.text('Написати'), findsOneWidget);
    expect(find.text('Копіювати адресу'), findsOneWidget);
    expect(
      find.textContaining('-97 dBm · SNR 6.0'),
      findsOneWidget,
      reason: 'the signal of the radio copy',
    );
    expect(find.text(_person), findsOneWidget, reason: 'the full address');
    expect(find.text('Відомості'), findsOneWidget);
  });

  for (final draft in [false, true]) {
    testWidgets('desktop: "Message" opens the chat in the Chats pane '
        '(draft: $draft)', (tester) async {
      final node = FakeNode()..draft = draft;
      await show(tester, size: const Size(1300, 860), node: node);
      await tester.tap(find.text('Оксана'));
      await _settle(tester);
      await tester.tap(find.byKey(const ValueKey('nodes-open')));
      await _settle(tester);
      expect(node.opened, [_person]);
      // no route was pushed over the shell
      expect(find.byType(NodesScreen), findsOneWidget);
      expect(container.read(homeSectionProvider), HomeSection.chats);
      expect(container.read(selectedChatProvider), draft ? null : 1);
      expect(container.read(draftChatProvider)?.peer, draft ? _person : null);
    });
  }
}
