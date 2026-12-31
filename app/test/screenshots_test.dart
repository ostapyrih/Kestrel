import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kestrel/node/location_fields.dart';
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
import 'package:kestrel/screens/chat_attachments.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/screens/nodes_screen.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/message_attachment.dart';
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
    for (final family in ['JetBrainsMono', 'monospace', 'Menlo']) {
      // `kestrelMonoFamily` is `monospace` on Android (the platform tests
      // run as) and the system's Menlo on iOS shots
      final mono = FontLoader(family)
        ..addFont(read('assets/fonts/JetBrainsMono-Regular.ttf'))
        ..addFont(read('assets/fonts/JetBrainsMono-Bold.ttf'));
      await mono.load();
    }
    final icons = FontLoader('MaterialIcons')
      // the SDK names it MaterialIcons-Regular.otf; Windows ignores case
      ..addFont(
        read(
          [
            '$fontDir/MaterialIcons-Regular.otf',
            '$fontDir/materialicons-regular.otf',
          ].firstWhere((f) => File(f).existsSync(), orElse: () => ''),
        ),
      );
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
    TargetPlatform? platform,
  }) async {
    _lang = lang;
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
    if (platform != null) debugDefaultTargetPlatformOverride = platform;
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
    // unmount before the platform goes back, so nothing rebuilds as Android
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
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
          await t.tap(find.text(_t('Oksana', 'Оксана')).first);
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

  // App Store and Google Play, per listing language (written to build/,
  // uploaded by hand): iPhone 6.9" 1320×2868, iPad 13" 2064×2752 (the
  // wide layout), Play phone 1080×1920 and the Play feature graphic.
  Future<void> openPage(WidgetTester t) async {
    final c = ProviderScope.containerOf(t.element(find.byType(HomeShell)));
    c
        .read(nomadServiceProvider)
        .browser
        .go(NomadUrl(fromHex(_library), '/page/index.mu'));
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    await settle(t);
  }

  Future<void> openOksana(WidgetTester t) async {
    await t.tap(find.text(_t('Oksana', 'Оксана')).first);
    await settle(t);
  }

  final stores = [
    (
      dir: 'appstore-iphone-6.9',
      size: const Size(440, 956),
      ratio: 3.0,
      platform: TargetPlatform.iOS,
      wide: false,
    ),
    (
      dir: 'appstore-ipad-13',
      size: const Size(1032, 1376),
      ratio: 2.0,
      platform: TargetPlatform.iOS,
      wide: true,
    ),
    (
      dir: 'play-phone',
      size: const Size(432, 768),
      ratio: 2.5,
      platform: TargetPlatform.android,
      wide: false,
    ),
  ];
  for (final store in stores) {
    for (final lang in ['en', 'uk']) {
      Future<void> take(
        WidgetTester t,
        String name, {
        HomeSection? section,
        Widget? page,
        Future<void> Function(WidgetTester tester)? before,
      }) => shot(
        t,
        name,
        section: section,
        page: page,
        before: before,
        size: store.size,
        lang: lang,
        pixelRatio: store.ratio,
        platform: store.platform,
        dir: 'build/store-screenshots/${store.dir}/$lang',
      );
      final id = '${store.dir} $lang';
      testWidgets('store $id chats', (t) async {
        await take(
          t,
          '1-chats',
          section: HomeSection.chats,
          before: store.wide ? openOksana : null,
        );
      }, skip: skip);
      if (!store.wide) {
        testWidgets('store $id chat', (t) async {
          await take(t, '2-chat', page: const ChatScreen(chatId: 1));
        }, skip: skip);
      }
      testWidgets('store $id nodes', (t) async {
        await take(
          t,
          '3-nodes',
          section: HomeSection.nodes,
          // the wide layout shows the picked node beside the list
          before: store.wide
              ? (t) async {
                  await t.tap(find.text(_t('Oksana', 'Оксана')).first);
                  await settle(t);
                }
              : null,
        );
      }, skip: skip);
      testWidgets('store $id browser', (t) async {
        await take(
          t,
          '4-browser',
          section: HomeSection.browser,
          before: openPage,
        );
      }, skip: skip);
      testWidgets('store $id lora', (t) async {
        await take(t, '5-lora', section: HomeSection.lora);
      }, skip: skip);
      testWidgets('store $id settings', (t) async {
        await take(t, '6-settings', section: HomeSection.settings);
      }, skip: skip);
    }
  }

  // Google Play feature graphic, 1024×500
  for (final lang in ['en', 'uk']) {
    testWidgets('store play feature graphic ($lang)', (t) async {
      final key = GlobalKey();
      t.view.physicalSize = const Size(1024, 500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      late ui.Image icon;
      await t.runAsync(() async {
        final bytes = await File(
          'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png',
        ).readAsBytes();
        icon = (await (await ui.instantiateImageCodec(
          bytes,
        )).getNextFrame()).image;
      });
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF1B1D22), Color(0xFF3A2620)],
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 72),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(44),
                    child: RawImage(image: icon, width: 200, height: 200),
                  ),
                  const SizedBox(width: 48),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Kestrel',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 76,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFF4EEE8),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          lang == 'uk'
                              ? 'Приватний месенджер, що працює і без інтернету'
                              : 'A private messenger that keeps working without the internet',
                          style: const TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 30,
                            height: 1.25,
                            color: Color(0xFFE0A27E),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final f = File(
          'build/store-screenshots/play-feature-graphic/$lang.png',
        );
        await f.parent.create(recursive: true);
        await f.writeAsBytes(bytes!.buffer.asUint8List());
      });
    }, skip: skip);
  }
}

// ------------------------------------------------------------------ data

const _library = 'e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5';

/// The listing language of the shot being taken: the showcase data
/// (names, messages, the page) follow it.
var _lang = 'en';
String _t(String en, String uk) => _lang == 'uk' ? uk : en;

final _now = DateTime.now().millisecondsSinceEpoch;
int _ago(int minutes) => _now - minutes * 60000;

List<ChatRow> get _chats => [
  ChatRow(
    id: 1,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a1' * 16,
    title: _t('Oksana', 'Оксана'),
    lastTs: _ago(1),
    unread: 2,
    lastText: _t(
      "See you at the hut at 6, I'll bring the RNode",
      "До зустрічі в колибі о 6, візьму RNode",
    ),
    lastTransport: 'lora',
  ),
  ChatRow(
    id: 2,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a2' * 16,
    title: _t('Andriy', 'Андрій'),
    lastTs: _ago(9),
    unread: 1,
    lastText: _t(
      'Relay works: phone in the car, laptop at home',
      'Ретрансляція працює: телефон в авто, ноутбук удома',
    ),
    lastTransport: 'lora',
  ),
  ChatRow(
    id: 3,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a3' * 16,
    title: _t('Marta', 'Марта'),
    lastTs: _ago(42),
    unread: 0,
    lastText: _t(
      'Sent you the trail map, check the Mesh Library page',
      'Скинула карту стежок, глянь сторінку Mesh Library',
    ),
    lastTransport: 'tcp',
  ),
  ChatRow(
    id: 4,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a4' * 16,
    title: _t('Taras', 'Тарас'),
    lastTs: _ago(130),
    unread: 0,
    lastText: _t(
      'Repeater on the roof is up, battery 78 %',
      'Ретранслятор на даху працює, батарея 78 %',
    ),
    lastTransport: 'lora',
  ),
  ChatRow(
    id: 5,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a5' * 16,
    title: _t('Iryna', 'Ірина'),
    lastTs: _ago(300),
    unread: 0,
    lastText: _t(
      'Got it, the propagation node kept it overnight',
      'Отримала, вузол пошти тримав його всю ніч',
    ),
    lastTransport: 'tcp',
  ),
  ChatRow(
    id: 6,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a6' * 16,
    title: _t('Lev', 'Лев'),
    lastTs: _ago(60 * 26),
    unread: 0,
    lastText: _t(
      'Did my announce reach you over the radio?',
      'Мій анонс дійшов до тебе по радіо?',
    ),
    lastTransport: 'tcp',
  ),
  ChatRow(
    id: 7,
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: 'a7' * 16,
    title: _t('Sofia', 'Софія'),
    lastTs: _ago(60 * 50),
    unread: 0,
    lastText: _t(
      'Thanks for the invite to the group!',
      'Дякую, що запросив у групу!',
    ),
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

List<MessageRow> get _messages => [
  _msg(
    1,
    'in',
    _t(
      'Are you coming up to the hut tonight?',
      'Піднімешся сьогодні до колиби?',
    ),
    58,
  ),
  _msg(
    2,
    'out',
    _t(
      'Yes, leaving at 5. No mobile signal up there though.',
      'Так, виходжу о 5. Тільки там нема мобільного звʼязку.',
    ),
    55,
  ),
  _msg(
    3,
    'in',
    _t(
      'Then LoRa it is. My RNode is on the window sill, 869.525 MHz.',
      'Тоді LoRa. Мій RNode на підвіконні, 869.525 МГц.',
    ),
    40,
    transport: 'lora',
  ),
  _msg(
    4,
    'out',
    _t(
      'Heard your announce from the valley, -97 dBm. Not bad!',
      'Чув твій анонс з долини, -97 dBm. Непогано!',
    ),
    12,
    transport: 'lora',
  ),
  _msg(
    5,
    'in',
    _t(
      'The repeater on the ridge helps a lot',
      'Ретранслятор на хребті дуже допомагає',
    ),
    3,
    transport: 'lora',
  ),
  _msg(8, 'in', _t('View from the ridge', 'Вид з хребта'), 2),
  _msg(9, 'out', locationFallbackText(_hut), 2, transport: 'lora'),
  _msg(
    6,
    'in',
    _t(
      "See you at the hut at 6, I'll bring the RNode",
      "До зустрічі в колибі о 6, візьму RNode",
    ),
    1,
    transport: 'lora',
  ),
  _msg(
    7,
    'out',
    _t(
      "Great, I'll bring tea and the spare antenna.",
      "Чудово, візьму чай і запасну антену.",
    ),
    0,
    transport: 'lora',
    route: 'opportunistic',
    status: 'sent',
  ),
];

/// Where the hut is (the shared location in the chat).
final _hut = GeoFix(
  lat: 48.16035,
  lon: 24.49982,
  accuracy: 8,
  at: DateTime.fromMillisecondsSinceEpoch(_ago(2)),
);

/// A small mountain view for the photo bubble: sky, two ridges, the sun.
final Uint8List _photo = () {
  final im = img.Image(width: 960, height: 640);
  for (var y = 0; y < im.height; y++) {
    final t = y / im.height;
    img.drawLine(
      im,
      x1: 0,
      y1: y,
      x2: im.width - 1,
      y2: y,
      color: img.ColorRgb8(
        (250 - 90 * t).round(),
        (170 - 40 * t).round(),
        (110 + 60 * t).round(),
      ),
    );
  }
  img.fillCircle(
    im,
    x: 650,
    y: 250,
    radius: 70,
    color: img.ColorRgb8(255, 226, 160),
  );
  img.fillPolygon(
    im,
    vertices: [
      img.Point(0, 640),
      img.Point(0, 380),
      img.Point(220, 230),
      img.Point(420, 360),
      img.Point(600, 260),
      img.Point(960, 420),
      img.Point(960, 640),
    ],
    color: img.ColorRgb8(92, 74, 96),
  );
  img.fillPolygon(
    im,
    vertices: [
      img.Point(0, 640),
      img.Point(0, 500),
      img.Point(300, 400),
      img.Point(560, 480),
      img.Point(800, 410),
      img.Point(960, 470),
      img.Point(960, 640),
    ],
    color: img.ColorRgb8(46, 52, 64),
  );
  return img.encodeJpg(im, quality: 85);
}();

Map<int, List<MessageAttachment>> get _attachments => {
  8: [
    MessageAttachment(
      name: 'ridge.jpg',
      bytes: _photo,
      kind: AttachmentKind.photo,
    ),
  ],
  9: [encodeLocationAttachment(_hut)],
};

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

List<HeardRow> get _heard => [
  _h(
    'a1' * 16,
    HeardKind.person,
    _t('Oksana', 'Оксана'),
    2,
    1,
    rssi: -97,
    snr: 6,
  ),
  _h('b1' * 16, HeardKind.page, _t('City Board', 'Міська дошка'), 3, 4),
  _h('b2' * 16, HeardKind.prop, _t('Kyiv Mail', 'Київська пошта'), 2, 6),
  _h('b3' * 16, HeardKind.hub, 'Kyiv RRC', 2, 7),
  _h(
    'a2' * 16,
    HeardKind.person,
    _t('Andriy', 'Андрій'),
    1,
    9,
    rssi: -104,
    snr: 2.5,
  ),
  _h(
    'b4' * 16,
    HeardKind.page,
    _t('Weather on the Hill', 'Погода на горі'),
    4,
    60,
    rssi: -118,
  ),
  _h('a3' * 16, HeardKind.person, _t('Marta', 'Марта'), 5, 120),
  _h(_library, HeardKind.page, 'Mesh Library', 3, 150),
  _h('b5' * 16, HeardKind.prop, _t('Lviv LXMF', 'Львів LXMF'), 3, 60 * 20),
  _h(
    'a4' * 16,
    HeardKind.person,
    _t('Taras', 'Тарас'),
    2,
    60 * 22,
    rssi: -110,
    snr: -3,
  ),
  _h('a6' * 16, HeardKind.person, _t('Lev', 'Лев'), 4, 60 * 26),
];

String get _page => _lang == 'uk' ? _pageUk : _pageEn;

const _pageEn = '''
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

const _pageUk = '''
#!c=0
`c`!Mesh Library`!
`cКниги, карти й нотатки про радіо через Reticulum
`a
>Нове
`Ffa0*`f `[Стежки Карпат`:/page/trails.mu] `F888(карта, 2 дні тому)`f
`Ffa0*`f `[Налаштування LoRa для долини`:/page/radio.mu] `F888(869.525 МГц, SF8)`f
`Ffa0*`f `[Сонячний ретранслятор своїми руками`:/page/solar.mu]
`Ffa0*`f `[Довідник грибника`:/page/fungi.mu]

>Мережа
Вузлів почуто сьогодні  `!42`!
Пошти збережено         `!1 318`! повідомлень
Без перезапуску         `!36`! днів

-
`c`F6c8Вузол тримають волонтери. Будьте чемні.`f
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
      settings: {SettingKeys.displayName: _t('Mariia', 'Марія')},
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
    messageAttachmentsProvider.overrideWith(
      (ref, id) async => _attachments[id] ?? const [],
    ),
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
