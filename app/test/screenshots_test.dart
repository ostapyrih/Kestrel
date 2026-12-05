import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/lora/lora_model.dart';
import 'package:kestrel/lora/lora_providers.dart';
import 'package:kestrel/lora/lora_service.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/heard.dart';
import 'package:kestrel/node/heard_providers.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/nomadnet/nomad_providers.dart';
import 'package:kestrel/nomadnet/nomad_service.dart';
import 'package:kestrel/nomadnet/nomad_store.dart';
import 'package:kestrel/providers.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/screens/nodes_screen.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:kestrel/theme/kestrel_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixtures.dart';
import 'support/nomad_fakes.dart';

/// Renders the app with showcase data (English, the dark Kestrel theme, the
/// sections inside the shell with its tab bar) and writes PNGs to
/// `../docs/screenshots/` (README, AltStore source). Opt in with
/// `KESTREL_SCREENSHOTS=1` and `FLUTTER_ROOT` set (Material icons).
void main() {
  final enabled = Platform.environment['KESTREL_SCREENSHOTS'] == '1';
  final fontDir = Platform.environment['FLUTTER_ROOT'] != null
      ? '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts'
      : null;

  Future<void> loadFonts() async {
    Future<ByteData> read(String f) async =>
        ByteData.sublistView(await File(f).readAsBytes());
    // the app's own fonts (bundled assets), Material icons from the SDK
    final inter = FontLoader('Inter');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(read('assets/fonts/inter/Inter-$w.ttf'));
    }
    await inter.load();
    for (final family in ['JetBrainsMono', 'monospace']) {
      // `kestrelMonoFamily` is `monospace` on Android, the platform tests
      // run as
      final mono = FontLoader(family)
        ..addFont(read('assets/fonts/JetBrainsMono-Regular.ttf'))
        ..addFont(read('assets/fonts/JetBrainsMono-Bold.ttf'));
      await mono.load();
    }
    final icons = FontLoader('MaterialIcons')
      ..addFont(read('$fontDir/materialicons-regular.otf'));
    await icons.load();
  }

  setUpAll(() async {
    sqfliteFfiInit();
    if (enabled && fontDir != null) await loadFonts();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> shot(
    WidgetTester tester,
    String name, {
    HomeSection? section,
    Widget? page,
    Future<void> Function(WidgetTester tester)? before,
    Size size = const Size(393, 852),
    String lang = 'en',
    double pixelRatio = 1.5,
    String dir = '../docs/screenshots',
  }) async {
    final key = GlobalKey();
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.localeTestValue = Locale(lang);
    tester.platformDispatcher.localesTestValue = [Locale(lang)];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    // the dark Kestrel theme, whatever the stored appearance says
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final s = await _Showcase.open(tester);
    addTearDown(() => tester.runAsync(s.close));
    await tester.pumpWidget(
      ProviderScope(
        overrides: s.overrides(section ?? HomeSection.chats),
        child: RepaintBoundary(
          key: key,
          child: KestrelApp(home: page ?? const HomeShell()),
        ),
      ),
    );
    await settle(tester);
    if (before != null) await before(tester);
    // let fades and theme animations finish
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final f = File('$dir/$name.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  final skip = !enabled || fontDir == null;

  // one test per shot: a fresh binding each time
  testWidgets('screenshot chats', (t) async {
    await shot(t, 'chats', section: HomeSection.chats);
  }, skip: skip);

  testWidgets('screenshot chat', (t) async {
    await shot(t, 'chat', page: const ChatScreen(chatId: 1));
  }, skip: skip);

  testWidgets('screenshot nodes', (t) async {
    await shot(t, 'nodes', section: HomeSection.nodes);
  }, skip: skip);

  testWidgets('screenshot browser', (t) async {
    await shot(
      t,
      'browser',
      section: HomeSection.browser,
      before: (t) async {
        final c = ProviderScope.containerOf(t.element(find.byType(HomeShell)));
        c
            .read(nomadServiceProvider)
            .browser
            .go(NomadUrl(fromHex(_library), '/page/index.mu'));
        await settle(t);
        await t.pump(const Duration(seconds: 1));
        await settle(t);
      },
    );
  }, skip: skip);

  testWidgets('screenshot lora', (t) async {
    await shot(t, 'lora', section: HomeSection.lora);
  }, skip: skip);

  testWidgets('screenshot settings', (t) async {
    await shot(t, 'settings', section: HomeSection.settings);
  }, skip: skip);

  // Microsoft Store: the wide desktop layout, 1920×1200, per listing language
  // (written to build/, uploaded by hand in Partner Center)
  for (final lang in ['en', 'uk']) {
    Future<void> desktop(
      WidgetTester t,
      String name,
      HomeSection section, {
      Future<void> Function(WidgetTester tester)? before,
    }) => shot(
      t,
      name,
      section: section,
      before: before,
      size: const Size(1440, 900),
      lang: lang,
      pixelRatio: 1920 / 1440,
      dir: 'build/store-screenshots/$lang',
    );

    testWidgets('store screenshot chats ($lang)', (t) async {
      await desktop(
        t,
        '1-chats',
        HomeSection.chats,
        before: (t) async {
          await t.tap(find.text('Oksana').first);
          await settle(t);
        },
      );
    }, skip: skip);

    testWidgets('store screenshot nodes ($lang)', (t) async {
      await desktop(t, '2-nodes', HomeSection.nodes);
    }, skip: skip);

    testWidgets('store screenshot lora ($lang)', (t) async {
      await desktop(t, '3-lora', HomeSection.lora);
    }, skip: skip);

    testWidgets('store screenshot browser ($lang)', (t) async {
      await desktop(
        t,
        '4-browser',
        HomeSection.browser,
        before: (t) async {
          final c = ProviderScope.containerOf(
            t.element(find.byType(HomeShell)),
          );
          c
              .read(nomadServiceProvider)
              .browser
              .go(NomadUrl(fromHex(_library), '/page/index.mu'));
          await settle(t);
          await t.pump(const Duration(seconds: 1));
          await settle(t);
        },
      );
    }, skip: skip);
  }
}

// ------------------------------------------------------------------ data

const _library = 'e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5';

final _now = DateTime.now().millisecondsSinceEpoch;
int _ago(int minutes) => _now - minutes * 60000;

final _chats = [
  ChatRow(
    id: 1,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a1' * 16,
    title: 'Oksana',
    lastTs: _ago(1),
    unread: 2,
    lastText: "See you at the hut at 6, I'll bring the RNode",
    lastTransport: 'lora',
  ),
  ChatRow(
    id: 2,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a2' * 16,
    title: 'Andriy',
    lastTs: _ago(9),
    unread: 1,
    lastText: 'Relay works: phone in the car, laptop at home',
    lastTransport: 'lora',
  ),
  ChatRow(
    id: 3,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a3' * 16,
    title: 'Marta',
    lastTs: _ago(42),
    unread: 0,
    lastText: 'Sent you the trail map, check the Mesh Library page',
    lastTransport: 'tcp',
  ),
  ChatRow(
    id: 4,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a4' * 16,
    title: 'Taras',
    lastTs: _ago(130),
    unread: 0,
    lastText: 'Repeater on the roof is up, battery 78 %',
    lastTransport: 'lora',
  ),
  ChatRow(
    id: 5,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a5' * 16,
    title: 'Iryna',
    lastTs: _ago(300),
    unread: 0,
    lastText: 'Got it, the propagation node kept it overnight',
    lastTransport: 'tcp',
  ),
  ChatRow(
    id: 6,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a6' * 16,
    title: 'Lev',
    lastTs: _ago(60 * 26),
    unread: 0,
    lastText: 'Did my announce reach you over the radio?',
    lastTransport: 'tcp',
  ),
  ChatRow(
    id: 7,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a7' * 16,
    title: 'Sofia',
    lastTs: _ago(60 * 50),
    unread: 0,
    lastText: 'Thanks for the invite to the group!',
    lastTransport: 'tcp',
  ),
];

MessageRow _msg(
  int id,
  String dir,
  String text,
  int ago, {
  String transport = 'tcp',
  String route = 'direct',
  String status = 'delivered',
}) => MessageRow(
  id: id,
  chatId: 1,
  direction: dir,
  lxmfHash: '${id}0' * 16,
  text: text,
  ts: _ago(ago),
  senderIdentity: 'B',
  route: route,
  transport: transport,
  status: dir == 'in' ? 'received' : status,
  error: null,
  signatureValid: true,
);

final _messages = [
  _msg(1, 'in', 'Are you coming up to the hut tonight?', 58),
  _msg(2, 'out', 'Yes, leaving at 5. No mobile signal up there though.', 55),
  _msg(
    3,
    'in',
    'Then LoRa it is. My RNode is on the window sill, 869.525 MHz.',
    40,
    transport: 'lora',
  ),
  _msg(
    4,
    'out',
    'Heard your announce from the valley, -97 dBm. Not bad!',
    12,
    transport: 'lora',
  ),
  _msg(5, 'in', 'The repeater on the ridge helps a lot', 3, transport: 'lora'),
  _msg(
    6,
    'in',
    "See you at the hut at 6, I'll bring the RNode",
    1,
    transport: 'lora',
  ),
  _msg(
    7,
    'out',
    "Great, I'll bring tea and the spare antenna.",
    0,
    transport: 'lora',
    route: 'opportunistic',
    status: 'sent',
  ),
];

HeardRow _h(
  String hash,
  HeardKind kind,
  String name,
  int hops,
  int ago, {
  int? rssi,
  double? snr,
}) => HeardRow(
  hash: hash,
  kind: kind,
  name: name,
  hops: hops,
  lastSeen: _ago(ago),
  loraSeen: rssi == null ? null : _ago(ago),
  loraRssi: rssi,
  loraSnr: snr,
);

final _heard = [
  _h('a1' * 16, HeardKind.person, 'Oksana', 2, 1, rssi: -97, snr: 6),
  _h('b1' * 16, HeardKind.page, 'City Board', 3, 4),
  _h('b2' * 16, HeardKind.prop, 'Kyiv Mail', 2, 6),
  _h('b3' * 16, HeardKind.hub, 'Kyiv RRC', 2, 7),
  _h('a2' * 16, HeardKind.person, 'Andriy', 1, 9, rssi: -104, snr: 2.5),
  _h('b4' * 16, HeardKind.page, 'Weather on the Hill', 4, 60, rssi: -118),
  _h('a3' * 16, HeardKind.person, 'Marta', 5, 120),
  _h(_library, HeardKind.page, 'Mesh Library', 3, 150),
  _h('b5' * 16, HeardKind.prop, 'Lviv LXMF', 3, 60 * 20),
  _h('a4' * 16, HeardKind.person, 'Taras', 2, 60 * 22, rssi: -110, snr: -3),
  _h('a6' * 16, HeardKind.person, 'Lev', 4, 60 * 26),
];

const _page = '''
#!c=0
`c`!Mesh Library`!
`cBooks, maps and radio notes, served over Reticulum
`a
>Latest
`Ffa0*`f `[Hiking trails of the Carpathians`:/page/trails.mu] `F888(map, 2 days ago)`f
`Ffa0*`f `[LoRa settings for the valley`:/page/radio.mu] `F888(869.525 MHz, SF8)`f
`Ffa0*`f `[Building a solar repeater`:/page/solar.mu]
`Ffa0*`f `[Field guide to mushrooms`:/page/fungi.mu]

>Network
Nodes heard today  `!42`!
Mail stored        `!1 318`! messages
Uptime             `!36`! days

-
`c`F6c8This node is run by volunteers. Be kind.`f
`a
''';

/// A connected RNode over Bluetooth.
class _Lora implements LoraController {
  static const _settings = LoraSettings(
    enabled: true,
    kind: LoraKind.ble,
    deviceId: 'AA:BB',
    deviceName: 'RNode 3A7F',
    regulationsAcknowledged: true,
  );

  @override
  LoraView get view => const LoraView(
    settings: _settings,
    status: RNodeStatus(
      state: InterfaceState.online,
      firmware: '1.82',
      platform: 'ESP32',
      noiseFloor: -112,
      channelLoadShort: 1,
      airtimeShort: 3.1,
      airtimeLong: 2.4,
      batteryPercent: 78,
      batteryDrainPerHour: 8.7,
      reportedTxPower: 22,
      bitrate: 3125,
    ),
  );
  @override
  Stream<LoraView> get changes => const Stream.empty();
  @override
  Set<LoraKind> get supportedKinds => const {LoraKind.ble};
  @override
  Stream<List<LoraDevice>> scanBle() => const Stream.empty();
  @override
  List<LoraDevice> listUsb() => const [];
  @override
  Future<void> update(LoraSettings next) async {}
}

class _Section extends HomeSectionNotifier {
  _Section(this.first);
  final HomeSection first;
  @override
  HomeSection build() => first;
}

/// The data behind every shot.
class _Showcase {
  _Showcase(this.adb, this.nomad);
  final AppDatabase adb;
  final NomadService nomad;

  static Future<_Showcase> open(WidgetTester tester) async {
    late _Showcase s;
    await tester.runAsync(() async {
      final adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      final store = NomadStore(adb);
      for (final h in _heard.where((h) => h.kind == HeardKind.page)) {
        await store.upsertAnnounced(
          h.hash,
          name: h.name,
          hops: h.hops ?? 1,
          lora: h.viaLora,
          nowMs: h.lastSeen,
        );
      }
      await store.addBookmark('$_library:/page/index.mu', 'Mesh Library');
      final nomad = NomadService(
        node: FakeNode(),
        store: store,
        saver: FakeSaver(),
        fetchOverride: (h, path, {data, identify = false}) =>
            FakeFetch(path, data, identify)..respond(_page, hops: 3),
      );
      s = _Showcase(adb, nomad);
    });
    return s;
  }

  Future<void> close() async {
    nomad.browser.dispose();
    await adb.close();
  }

  List<Override> overrides(HomeSection section) => [
    ...fixtureOverrides(
      conn: NodeConnection.online,
      chatData: false,
      settings: {SettingKeys.displayName: 'Mariia'},
    ),
    initialAppearanceProvider.overrideWithValue(
      const Appearance(followSystem: false),
    ),
    homeSectionProvider.overrideWith(() => _Section(section)),
    unreadTotalProvider.overrideWith((ref) => Stream.value(3)),
    loraControllerProvider.overrideWithValue(_Lora()),
    loraHeardProvider.overrideWith(
      (ref) => Stream.value([
        for (final h in _heard)
          if (h.viaLora) h,
      ]),
    ),
    heardStoreProvider.overrideWithValue(HeardStore(adb)),
    heardListProvider.overrideWith(
      (ref, q) => Stream.value([
        for (final h in _heard)
          if (q.kind == null || h.kind == q.kind) h,
      ]),
    ),
    heardCountProvider.overrideWith((ref, k) => Stream.value(42)),
    nomadServiceProvider.overrideWithValue(nomad),
    chatsProvider.overrideWith((ref) => Stream.value(_chats)),
    chatProvider.overrideWith(
      (ref, id) => Stream.value(_chats.firstWhere((c) => c.id == id)),
    ),
    messagesProvider.overrideWith(
      (ref, id) => Stream.value(id == 1 ? _messages : const <MessageRow>[]),
    ),
    peersProvider.overrideWith(
      (ref) => Stream.value([
        for (final c in _chats) PeerRow(c.peerHash!, c.title, c.lastTs!, 2),
      ]),
    ),
  ];
}
