import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/lora/lora_model.dart';
import 'package:kestrel/lora/lora_providers.dart';
import 'package:kestrel/lora/lora_screen.dart';
import 'package:kestrel/lora/lora_service.dart';
import 'package:kestrel/lora/lora_transports.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:reticulum/reticulum.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixtures.dart';

class FakeLora implements LoraController {
  FakeLora({
    LoraSettings settings = const LoraSettings(),
    this.kinds = const {LoraKind.usb},
  }) : _view = LoraView(settings: settings);

  LoraView _view;
  final Set<LoraKind> kinds;
  final updates = <LoraSettings>[];
  final _c = StreamController<LoraView>.broadcast();
  List<LoraDevice> usb = const [LoraDevice(LoraKind.usb, 'COM7', 'COM7')];

  @override
  LoraView get view => _view;
  @override
  Stream<LoraView> get changes => _c.stream;
  @override
  Set<LoraKind> get supportedKinds => kinds;
  @override
  Stream<List<LoraDevice>> scanBle() => Stream.value(const [
    LoraDevice(LoraKind.ble, 'AA:BB', 'RNode 1234', detail: '-60 dBm'),
  ]);
  @override
  List<LoraDevice> listUsb() => usb;
  @override
  Future<void> update(LoraSettings next) async {
    updates.add(next);
    _view = LoraView(settings: next, status: _view.status);
    _c.add(_view);
  }

  void setStatus(RNodeStatus s, {List<LoraHeard> heard = const []}) {
    _view = LoraView(settings: _view.settings, status: s, heard: heard);
    _c.add(_view);
  }
}

/// A firmware that answers like an RNode (detect, config echo).
class _Link implements RNodeLink {
  _Link(this.log);
  final List<Uint8List> log;
  final _rx = StreamController<Uint8List>();
  final _closed = Completer<void>();
  final _dec = KissDecoder();

  @override
  String get description => 'fake';
  @override
  Stream<Uint8List> get received => _rx.stream;
  @override
  Future<void> get closed => _closed.future;
  @override
  Future<void> write(Uint8List bytes) async {
    log.add(bytes);
    // detect is written as three frames sharing FENDs
    if (bytes.length == 13) {
      _rx.add(Kiss.frame([Kiss.detectResp], command: Kiss.cmdDetect));
      _rx.add(Kiss.frame([1, 82], command: Kiss.cmdFwVersion));
      return;
    }
    for (final f in _dec.feed(bytes)) {
      if (f.command == Kiss.cmdData) continue;
      if (f.command == Kiss.cmdRadioState) {
        _rx.add(Kiss.frame(f.data, command: f.command));
      } else if ([
        Kiss.cmdFrequency,
        Kiss.cmdBandwidth,
        Kiss.cmdTxPower,
        Kiss.cmdSf,
        Kiss.cmdCr,
      ].contains(f.command)) {
        _rx.add(Kiss.frame(f.data, command: f.command));
      }
    }
  }

  @override
  Future<void> close() async {
    if (!_closed.isCompleted) _closed.complete();
  }
}

class _Transports extends LoraTransports {
  final log = <Uint8List>[];
  int opens = 0;
  @override
  Set<LoraKind> get supported => {LoraKind.usb};
  @override
  Stream<List<LoraDevice>> scanBle() => const Stream.empty();
  @override
  List<LoraDevice> listUsb() => const [];
  @override
  Future<RNodeLink> open(LoraKind kind, String id, String name) async {
    opens++;
    return _Link(log);
  }

  @override
  RNodeTiming timing(LoraKind kind) => const RNodeTiming.instant();
}

class _Node extends FakeNode {
  final added = <RnsInterface>[];
  final removed = <RnsInterface>[];
  @override
  Future<void> addInterface(RnsInterface i) async {
    added.add(i);
    await i.start(); // what Transport.addInterface does
  }

  @override
  Future<void> removeInterface(RnsInterface i) async {
    removed.add(i);
    await i.stop();
  }
}

Future<void> _until(bool Function() c) async {
  final end = DateTime.now().add(const Duration(seconds: 3));
  while (!c()) {
    if (DateTime.now().isAfter(end)) fail('timeout');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  group('LoraSettings', () {
    test('defaults are the EU 869.525 MHz channel with a 10 % duty cycle', () {
      const s = LoraSettings();
      expect(s.frequency, 869525000);
      expect(s.airtimeLimit, 10);
      expect(s.config.longAirtimeLimit, 10);
      expect(s.bandwidth, 125000);
      expect(s.spreadingFactor, 8);
      expect(s.codingRate, 5);
      expect(s.txPower, 27); // legal max of the 869.4-869.65 MHz sub-band
      expect(s.enabled, isFalse);
      expect(s.presetId, 'eu869');
      expect(s.validate(), isEmpty);
    });

    test('preset detection and custom', () {
      expect(
        const LoraSettings().withPreset(LoraPreset.faster).presetId,
        'faster',
      );
      expect(const LoraSettings(txPower: 14).presetId, LoraPreset.custom);
    });

    test('legal max power by frequency', () {
      expect(legalMaxTxPower(869525000), 27);
      expect(legalMaxTxPower(869618000), 27);
      expect(legalMaxTxPower(868300000), 14);
      expect(legalMaxTxPower(867200000), 14);
      expect(legalMaxTxPower(433775000), 10);
      expect(legalMaxTxPower(915000000), 30);
      expect(legalMaxTxPower(2400000000), 14);
      for (final p in LoraPreset.all) {
        expect(p.txPower, legalMaxTxPower(p.frequency), reason: p.id);
      }
    });

    test('ranges are validated like RNodeInterface', () {
      expect(const LoraSettings(frequency: 100000000).validate(), [
        'frequency',
      ]);
      expect(const LoraSettings(spreadingFactor: 13).validate(), [
        'spreadingFactor',
      ]);
    });
  });

  group('LoraStore', () {
    test(
      'the old 7 dBm default becomes the legal max; a saved 7 stays',
      () async {
        final adb = await AppDatabase.open(
          inMemoryDatabasePath,
          factory: databaseFactoryFfi,
        );
        addTearDown(adb.close);
        final repo = Repo(adb);
        final store = LoraStore(repo);
        // stored by an older version that always wrote the default
        await repo.setSetting(LoraKeys.frequency, '869525000');
        await repo.setSetting(LoraKeys.txPower, '7');
        expect((await store.load()).txPower, 27);
        await repo.setSetting(LoraKeys.frequency, '867200000');
        expect((await store.load()).txPower, 14);
        // chosen by the user in this version
        await store.save((await store.load()).copyWith(txPower: 7));
        expect((await store.load()).txPower, 7);
      },
    );

    test('round trips every field through the settings table', () async {
      final adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(adb.close);
      final store = LoraStore(Repo(adb));
      expect((await store.load()).presetId, 'eu869');
      const s = LoraSettings(
        enabled: true,
        kind: LoraKind.ble,
        deviceId: 'AA:BB:CC',
        deviceName: 'RNode 1234',
        frequency: 868300000,
        bandwidth: 250000,
        spreadingFactor: 9,
        codingRate: 6,
        txPower: 12,
        airtimeLimit: 2.5,
        flowControl: true,
        regulationsAcknowledged: true,
      );
      await store.save(s);
      final l = await store.load();
      expect(l.enabled, isTrue);
      expect(l.kind, LoraKind.ble);
      expect(l.deviceId, 'AA:BB:CC');
      expect(l.deviceName, 'RNode 1234');
      expect(l.frequency, 868300000);
      expect(l.bandwidth, 250000);
      expect(l.spreadingFactor, 9);
      expect(l.codingRate, 6);
      expect(l.txPower, 12);
      expect(l.airtimeLimit, 2.5);
      expect(l.flowControl, isTrue);
      expect(l.regulationsAcknowledged, isTrue);
    });
  });

  group('LoraService', () {
    late Repo repo;
    late _Node node;
    late _Transports tr;
    late LoraService svc;
    final announces = StreamController<AnnounceEvent>.broadcast();
    tearDownAll(announces.close);

    setUp(() async {
      final adb = await AppDatabase.open(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(adb.close);
      repo = Repo(adb);
      node = _Node();
      tr = _Transports();
      svc = LoraService(
        store: LoraStore(repo),
        node: node,
        transports: tr,
        announces: () => announces.stream,
      );
    });

    Future<AnnounceEvent> announceOf(String name, RnsInterface? via) async {
      final id = await Identity.generate();
      final dest = Destination.single(id, 'lxmf', const ['delivery']);
      final app = LxmAnnounceData.pack(displayName: name);
      final packet = await Announce.build(dest, appData: app);
      final a = (await Announce.validate(Packet.unpack(packet.pack())))!;
      return AnnounceEvent(
        destinationHash: dest.hash,
        identity: id,
        appData: app,
        hops: 1,
        isPathResponse: false,
        announce: a,
        interface: via,
      );
    }

    const dev = LoraSettings(
      kind: LoraKind.usb,
      deviceId: 'COM7',
      deviceName: 'COM7',
    );

    test(
      'nothing connects while disabled or without the regs notice',
      () async {
        await svc.start();
        expect(node.added, isEmpty);
        await svc.update(dev.copyWith(enabled: true));
        expect(node.added, isEmpty, reason: 'regulations not acknowledged');
        expect(svc.settings.enabled, isTrue); // still stored
      },
    );

    test('enable connects, parameters reconfigure live, disable switches the radio off', () async {
      await svc.start();
      await svc.update(
        dev.copyWith(enabled: true, regulationsAcknowledged: true),
      );
      expect(node.added, hasLength(1));
      final i = svc.iface!;
      await _until(() => i.online);
      expect(svc.view.connected, isTrue);
      expect(i.config.frequency, 869525000);

      await svc.update(svc.settings.copyWith(spreadingFactor: 10, txPower: 5));
      expect(tr.opens, 1, reason: 'reconfigured in place, not reconnected');
      expect(i.config.spreadingFactor, 10);
      expect(i.config.txPower, 5);
      expect(node.added, hasLength(1));
      // persisted
      expect((await LoraStore(repo).load()).spreadingFactor, 10);

      await svc.update(svc.settings.copyWith(enabled: false));
      expect(node.removed, [i]);
      expect(i.state, InterfaceState.offline);
      // radio off + leave were the last writes
      expect(tr.log.last, [Kiss.fend, Kiss.cmdLeave, 0xFF, Kiss.fend]);
      expect(svc.iface, isNull);
    });

    test('announces heard over the RNode are listed, others are not', () async {
      await svc.update(
        dev.copyWith(enabled: true, regulationsAcknowledged: true),
      );
      final i = svc.iface!;
      await _until(() => i.online);
      announces.add(await announceOf('Андрій', i));
      announces.add(await announceOf('Over TCP', null));
      await _until(() => svc.view.heard.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(svc.view.heard.map((h) => h.name), ['Андрій']);
      expect(svc.view.heard.single.hops, 1);
      // disconnecting forgets them
      await svc.update(svc.settings.copyWith(enabled: false));
      expect(svc.view.heard, isEmpty);
    });

    test('a stored enabled setting reconnects on start', () async {
      await LoraStore(repo)
          .save(dev.copyWith(enabled: true, regulationsAcknowledged: true));
      await svc.start();
      expect(node.added, hasLength(1));
      await _until(() => svc.iface!.online);
      await svc.stop();
    });

    test('choosing another device reconnects', () async {
      await svc.update(
        dev.copyWith(enabled: true, regulationsAcknowledged: true),
      );
      final first = svc.iface!;
      await svc.update(
        svc.settings.copyWith(deviceId: 'COM9', deviceName: 'COM9'),
      );
      expect(node.removed, [first]);
      expect(node.added, hasLength(2));
      await svc.stop();
    });
  });

  test('transport badge: RNode traffic is lora, the rest tcp', () {
    final r = RNodeInterface(label: 'x', opener: () => throw StateError('x'));
    expect(NodeService.transportOf(r), 'lora');
    expect(NodeService.transportOf(null), 'tcp');
  });

  group('LoraScreen', () {
    Future<FakeLora> show(
      WidgetTester tester, {
      LoraSettings settings = const LoraSettings(),
      Set<LoraKind> kinds = const {LoraKind.usb},
      Locale locale = const Locale('uk'),
    }) async {
      tester.platformDispatcher.localeTestValue = locale;
      tester.platformDispatcher.localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      tester.view.physicalSize = const Size(840, 3000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      final fake = FakeLora(settings: settings, kinds: kinds);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [loraControllerProvider.overrideWithValue(fake)],
          child: const KestrelApp(home: LoraScreen()),
        ),
      );
      await tester.pump();
      await tester.pump();
      return fake;
    }

    /// The phone LoRa tab shows a channel summary; the form is a page.
    Future<void> openChannel(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('lora-channel')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'shows the EU defaults, the source and the regulations warning',
      (tester) async {
        await show(tester);
        expect(find.text('LoRa'), findsWidgets);
        expect(find.text('ЄС 869,525 МГц'), findsOneWidget);
        await openChannel(tester);
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('lora-frequency')))
              .controller!
              .text,
          '869.525',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('lora-bandwidth')))
              .controller!
              .text,
          '125',
        );
        expect(
          tester
              .widget<TextField>(find.byKey(const ValueKey('lora-txpower')))
              .controller!
              .text,
          '27',
        );
        expect(find.text('SF8'), findsOneWidget);
        expect(find.text('4/5'), findsOneWidget);
        expect(find.byKey(const ValueKey('lora-txp-hint')), findsOneWidget);
        expect(find.textContaining('Reticulum'), findsWidgets);
      },
    );

    testWidgets('invalid values are rejected and nothing is applied', (
      tester,
    ) async {
      final fake = await show(tester);
      await openChannel(tester);
      await tester.enterText(
        find.byKey(const ValueKey('lora-frequency')),
        '50',
      );
      await tester.enterText(find.byKey(const ValueKey('lora-txpower')), '99');
      await tester.enterText(
        find.byKey(const ValueKey('lora-bandwidth')),
        'abc',
      );
      await tester.tap(find.byKey(const ValueKey('lora-apply')));
      await tester.pump();
      expect(find.text('Частота має бути від 137 до 3000 МГц'), findsOneWidget);
      expect(find.text('Потужність має бути від 0 до 37 дБм'), findsOneWidget);
      expect(find.text('Введіть число'), findsOneWidget);
      expect(fake.updates, isEmpty);
    });

    testWidgets('valid custom values are applied in Hz', (tester) async {
      final fake = await show(tester);
      await openChannel(tester);
      await tester.enterText(
        find.byKey(const ValueKey('lora-frequency')),
        '868,3',
      );
      await tester.enterText(
        find.byKey(const ValueKey('lora-bandwidth')),
        '62.5',
      );
      await tester.enterText(find.byKey(const ValueKey('lora-txpower')), '14');
      await tester.tap(find.byKey(const ValueKey('lora-apply')));
      await tester.pump();
      final s = fake.updates.single;
      expect(s.frequency, 868300000);
      expect(s.bandwidth, 62500);
      expect(s.txPower, 14);
      expect(s.presetId, LoraPreset.custom);
    });

    testWidgets('choosing a preset fills the fields; editing makes it custom', (
      tester,
    ) async {
      await show(tester);
      await openChannel(tester);
      expect(find.byKey(const ValueKey('preset-picked-eu869')), findsOneWidget);
      await tester.tap(find.text('Європа, дальній'));
      await tester.pumpAndSettle();
      expect(find.text('SF10'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('preset-picked-longer')),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const ValueKey('lora-txpower')), '3');
      await tester.pump();
      expect(
        find.byKey(const ValueKey('preset-picked-custom')),
        findsOneWidget,
      );
    });

    testWidgets('enabling asks for the regulations once, then stores it', (
      tester,
    ) async {
      final fake = await show(
        tester,
        settings: const LoraSettings(
          kind: LoraKind.usb,
          deviceId: 'COM7',
          deviceName: 'COM7',
        ),
      );
      await tester.tap(find.byKey(const ValueKey('lora-enable')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lora-regs-dialog')), findsOneWidget);
      expect(fake.updates, isEmpty);
      await tester.tap(find.byKey(const ValueKey('lora-regs-accept')));
      await tester.pumpAndSettle();
      expect(fake.updates.single.enabled, isTrue);
      expect(fake.updates.single.regulationsAcknowledged, isTrue);
    });

    testWidgets('declining the regulations leaves the radio off', (
      tester,
    ) async {
      final fake = await show(
        tester,
        settings: const LoraSettings(
          kind: LoraKind.usb,
          deviceId: 'COM7',
          deviceName: 'COM7',
        ),
        locale: const Locale('en'),
      );
      await tester.tap(find.byKey(const ValueKey('lora-enable')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(fake.updates, isEmpty);
    });

    testWidgets(
      'enabling without a device opens the picker and remembers the pick',
      (tester) async {
        final fake = await show(tester);
        await tester.tap(find.byKey(const ValueKey('lora-enable')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('lora-device-COM7')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('lora-device-COM7')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('lora-regs-accept')));
        await tester.pumpAndSettle();
        final s = fake.updates.single;
        expect(s.kind, LoraKind.usb);
        expect(s.deviceId, 'COM7');
        expect(s.enabled, isTrue);
      },
    );

    testWidgets('BLE picker lists scanned RNodes', (tester) async {
      final fake = await show(tester, kinds: const {LoraKind.ble});
      await tester.tap(find.text('Обрати RNode (Bluetooth)').first);
      await tester.pumpAndSettle();
      expect(find.text('RNode 1234'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lora-device-AA:BB')));
      await tester.pumpAndSettle();
      expect(fake.updates.single.kind, LoraKind.ble);
    });

    testWidgets(
      'status: connected device, firmware, RSSI/SNR, bitrate, airtime',
      (tester) async {
        final fake = await show(
          tester,
          settings: const LoraSettings(
            enabled: true,
            kind: LoraKind.usb,
            deviceId: 'COM7',
            deviceName: 'COM7',
            regulationsAcknowledged: true,
          ),
        );
        fake.setStatus(
          const RNodeStatus(
            state: InterfaceState.online,
            firmware: '1.82',
            platform: 'ESP32',
            rssi: -91,
            snr: -3.25,
            bitrate: 3125,
            airtimeShort: 1.5,
            airtimeLong: 0.2,
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('RNode підключено'), findsOneWidget);
        expect(find.text('USB · прошивка 1.82 · змінити'), findsOneWidget);
        // power, airtime and the speed (no noise or battery reported)
        expect(find.text('Потужність'), findsOneWidget);
        expect(find.text('27 дБм'), findsOneWidget);
        expect(find.text('0,2 %'), findsOneWidget);
        expect(find.text('ліміт 10 %'), findsOneWidget);
        expect(find.text('3125 біт/с'), findsOneWidget);
        expect(find.textContaining('на 500 Б'), findsOneWidget);
        // nobody heard yet
        expect(find.text('Поки нікого не чути'), findsOneWidget);
      },
    );

    testWidgets('desktop: the channel form sits on the tab itself', (
      tester,
    ) async {
      await show(tester);
      tester.view.physicalSize = const Size(2800, 2400);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lora-channel')), findsNothing);
      expect(find.byKey(const ValueKey('lora-frequency')), findsOneWidget);
      expect(find.byKey(const ValueKey('lora-apply')), findsOneWidget);
      expect(find.byKey(const ValueKey('lora-pick-device')), findsOneWidget);
    });

    testWidgets('heard on air: the map counts them, the list shows signal', (
      tester,
    ) async {
      final fake = await show(
        tester,
        settings: const LoraSettings(
          enabled: true,
          kind: LoraKind.ble,
          deviceId: 'AA:BB',
          deviceName: 'RNode 3A7F',
          regulationsAcknowledged: true,
        ),
      );
      final now = DateTime.now();
      fake.setStatus(
        const RNodeStatus(
          state: InterfaceState.online,
          noiseFloor: -112,
          channelLoadShort: 1,
          batteryPercent: 78,
          batteryDrainPerHour: 8.7,
          reportedTxPower: 22,
        ),
        heard: [
          LoraHeard(
            hash: 'a1b2c3d4e5f60718',
            name: 'Андрій',
            hops: 1,
            rssi: -97,
            snr: 6,
            at: now.subtract(const Duration(minutes: 1)),
          ),
          LoraHeard(
            hash: 'ffee000011112222',
            name: null,
            hops: 1,
            rssi: -104,
            snr: 2.5,
            at: now.subtract(const Duration(minutes: 4)),
          ),
        ],
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Bluetooth · змінити'), findsOneWidget);
      expect(find.text('22 дБм'), findsOneWidget);
      expect(find.text('максимум плати · закон 27'), findsOneWidget);
      expect(find.text('−112 дБм'), findsOneWidget);
      expect(find.text('канал вільний'), findsOneWidget);
      expect(find.text('78 %'), findsOneWidget);
      expect(find.text('≈ 9 год'), findsOneWidget);
      expect(find.text('2 вузли на цьому каналі'), findsOneWidget);
      expect(find.text('Андрій'), findsOneWidget);
      expect(find.text('−97 дБм · SNR 6'), findsOneWidget);
      expect(find.text('1 хв'), findsOneWidget);
      expect(find.text('ffee0000…'), findsOneWidget);
      expect(find.text('−104 дБм · SNR 2,5'), findsOneWidget);
    });

    testWidgets('the regulations link shows the bands', (tester) async {
      await show(tester);
      await openChannel(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('lora-regs-link')));
      await tester.tap(find.byKey(const ValueKey('lora-regs-link')));
      await tester.pumpAndSettle();
      expect(find.text('Правила частот'), findsOneWidget);
      expect(find.text('869.4–869.65 МГц'), findsOneWidget);
      expect(find.text('27 dBm'), findsOneWidget);
      expect(find.text('30 dBm'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('lora-regs-ok')));
      await tester.pumpAndSettle();
      expect(find.text('Правила частот'), findsNothing);
    });

    testWidgets('status: shows the error while not connected', (tester) async {
      final fake = await show(
        tester,
        settings: const LoraSettings(
          enabled: true,
          kind: LoraKind.usb,
          deviceId: 'COM7',
          deviceName: 'COM7',
          regulationsAcknowledged: true,
        ),
      );
      fake.setStatus(const RNodeStatus(error: 'could not detect an RNode'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('could not detect an RNode'), findsOneWidget);
      expect(find.text('RNode не підключено'), findsOneWidget);
    });
  });
}
