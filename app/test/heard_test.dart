import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/node/heard.dart';
import 'package:kestrel/nomadnet/browser_sync.dart';
import 'package:kestrel/storage/database.dart';
import 'package:reticulum/reticulum.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<AnnounceEvent> _announce(
  String app,
  List<String> aspects,
  List<int> appData, {
  RnsInterface? via,
  int hops = 1,
}) async {
  final id = await Identity.generate();
  final dest = Destination.single(id, app, aspects);
  final packet = await Announce.build(dest, appData: appData);
  final a = (await Announce.validate(Packet.unpack(packet.pack())))!;
  return AnnounceEvent(
    destinationHash: dest.hash,
    identity: id,
    appData: a.payloadAppData,
    hops: hops,
    isPathResponse: false,
    announce: a,
    interface: via,
  );
}

/// An RNode that is never started: only its type matters here.
RNodeInterface _radio() =>
    RNodeInterface(label: 'radio', opener: () => throw UnimplementedError());

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase adb;
  late HeardStore store;
  late BrowserSyncStore sync;

  setUp(() async {
    adb = await AppDatabase.open(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    store = HeardStore(adb);
    sync = BrowserSyncStore(adb);
  });
  tearDown(() => adb.close());

  test('announces are classified: people, pages, mail nodes, hubs', () async {
    final svc = HeardService(store: store);
    svc.onAnnounce(
      await _announce('lxmf', [
        'delivery',
      ], LxmAnnounceData.pack(displayName: 'Оксана')),
    );
    svc.onAnnounce(
      await _announce('nomadnetwork', ['node'], utf8.encode('Міська дошка')),
    );
    svc.onAnnounce(await _announce('rrc', ['hub'], utf8.encode('Київ RRC')));
    svc.onAnnounce(await _announce('other', ['app'], utf8.encode('x')));
    await svc.flush();
    final rows = await store.list();
    expect(rows.map((r) => (r.kind, r.name)).toSet(), {
      (HeardKind.person, 'Оксана'),
      (HeardKind.page, 'Міська дошка'),
      (HeardKind.hub, 'Київ RRC'),
    });
    expect(await store.count(), 3);
    expect(await store.count(kind: HeardKind.page), 1);
    expect((await store.list(kind: HeardKind.person)).single.name, 'Оксана');
    expect((await store.list(search: 'дошка')).single.kind, HeardKind.page);
    expect(rows.every((r) => !r.viaLora), isTrue);
  });

  test(
    'a copy over the radio tags it and is told to the other devices once',
    () async {
      final svc = HeardService(store: store);
      final tcp = await _announce(
        'lxmf',
        ['delivery'],
        LxmAnnounceData.pack(displayName: 'Андрій'),
        hops: 3,
      );
      final hash = toHex(tcp.destinationHash);
      // the same announce first over TCP (3 hops), then over the radio
      svc.onAnnounce(tcp);
      svc.onAnnounce(
        AnnounceEvent(
          destinationHash: tcp.destinationHash,
          identity: tcp.identity,
          appData: tcp.appData,
          hops: 1,
          isPathResponse: false,
          announce: tcp.announce,
          interface: _radio(),
        ),
        now: DateTime.fromMillisecondsSinceEpoch(1000000),
      );
      await svc.flush();
      final r = (await store.row(hash))!;
      expect(r.viaLora, isTrue);
      expect(r.loraSeen, 1000000);
      expect(r.hops, 1);
      expect((await store.list(loraOnly: true)).single.hash, hash);

      var out = await sync.pending(limit: 10);
      expect(out.single.op['op'], 'heard.lora');
      expect(out.single.op['kind'], 'person');
      expect(out.single.op['name'], 'Андрій');
      await BrowserSyncStore.completeMarks(adb.db, [
        for (final p in out) p.mark,
      ]);

      // heard again a minute later: not told again
      await store.record([
        HeardEntry(
          hash: hash,
          kind: HeardKind.person,
          name: 'Андрій',
          hops: 1,
          at: 1000000 + 60000,
          lora: true,
          rssi: -90,
        ),
      ]);
      out = await sync.pending(limit: 10);
      expect(out, isEmpty);
      expect((await store.row(hash))!.loraRssi, -90);
      // later than [HeardStore.loraSyncEvery]: told again
      await store.record([
        HeardEntry(
          hash: hash,
          kind: HeardKind.person,
          name: 'Андрій',
          hops: 1,
          at: 1000000 + 60000 + HeardStore.loraSyncEvery.inMilliseconds,
          lora: true,
        ),
      ]);
      expect((await sync.pending(limit: 10)).single.op['op'], 'heard.lora');
    },
  );

  test('names lose what no font can show', () async {
    // a Nerd Font icon (private use), a C1 control, a noncharacter
    expect(visibleName('av\u{F0FA4}'), 'av');
    expect(visibleName(' Hub\u0085￿ '), 'Hub');
    expect(visibleName('Київ 📡'), 'Київ 📡', reason: 'emoji stay');
    final svc = HeardService(store: store);
    svc.onAnnounce(await _announce('rrc', ['hub'], utf8.encode('av\u{E0B0}')));
    await svc.flush();
    expect((await store.list()).single.name, 'av');
  });

  test('a TCP announce keeps the LoRa tag and its signal', () async {
    const h = 'ab12ab12ab12ab12ab12ab12ab12ab12';
    await store.record([
      const HeardEntry(
        hash: h,
        kind: HeardKind.page,
        name: 'Hill',
        hops: 1,
        at: 100,
        lora: true,
        rssi: -100,
        snr: 4.5,
      ),
    ]);
    await store.record([
      const HeardEntry(
        hash: h,
        kind: HeardKind.page,
        name: '',
        hops: 4,
        at: 200000,
      ),
    ]);
    final r = (await store.row(h))!;
    expect(r.name, 'Hill', reason: 'an empty name keeps the known one');
    expect(r.lastSeen, 200000);
    expect(r.hops, 4, reason: 'a later announce sets the hops anew');
    expect(r.loraSeen, 100);
    expect(r.loraRssi, -100);
    expect(r.loraSnr, 4.5);
  });

  test('heard.lora from a sibling: tag, signal, newest wins', () async {
    const h = 'cd34cd34cd34cd34cd34cd34cd34cd34';
    final seen = <int>[];
    final sub = store
        .watch(() => store.list(loraOnly: true))
        .listen((l) => seen.add(l.length));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(
      await sync.apply([
        BrowserOps.heardLora(h, 'person', 'Марта', 500, rssi: -97, snr: 6),
      ]),
      1,
    );
    var r = (await store.row(h))!;
    expect(r.kind, HeardKind.person);
    expect(r.name, 'Марта');
    expect(r.loraSeen, 500);
    expect(r.loraRssi, -97);
    // an older record changes nothing
    await sync.apply([BrowserOps.heardLora(h, 'person', 'Old', 400, rssi: -1)]);
    r = (await store.row(h))!;
    expect(r.loraSeen, 500);
    expect(r.loraRssi, -97);
    // a newer one moves it on
    await sync.apply([BrowserOps.heardLora(h, 'person', '', 900, rssi: -110)]);
    r = (await store.row(h))!;
    expect((r.loraSeen, r.loraRssi, r.name), (900, -110, 'Марта'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sub.cancel();
    expect(seen.first, 0);
    expect(seen.last, 1, reason: 'the LoRa list refreshes');
  });

  test('bad heard.lora ops are dropped', () async {
    expect(
      await sync.apply([
        {'op': 'heard.lora', 'hash': 'ab', 'kind': 'robot', 'ts': 5},
        {'op': 'heard.lora', 'kind': 'person', 'ts': 5},
      ]),
      0,
    );
    expect(await store.count(), 0);
  });

  test('old rows are pruned unless heard over LoRa', () async {
    const day = 86400000;
    final now = 100 * day;
    await store.record([
      HeardEntry(
        hash: 'a' * 32,
        kind: HeardKind.person,
        name: 'old',
        hops: 1,
        at: now - 40 * day,
      ),
      HeardEntry(
        hash: 'b' * 32,
        kind: HeardKind.person,
        name: 'old radio',
        hops: 1,
        at: now - 40 * day,
        lora: true,
      ),
      HeardEntry(
        hash: 'c' * 32,
        kind: HeardKind.person,
        name: 'new',
        hops: 1,
        at: now - day,
      ),
    ]);
    await store.prune(nowMs: now);
    expect((await store.list()).map((r) => r.name).toSet(), {
      'old radio',
      'new',
    });
  });

  test('schema 13 seeds the table from known peers and pages', () async {
    await adb.db.insert('peers', {
      'hash': 'e' * 32,
      'display_name': 'Peer',
      'hops': 2,
      'last_seen': 10,
    });
    // a fresh table on an upgraded database is filled by the migration;
    // here the same statements run on demand
    final heardMigration = migrations.singleWhere((step) => step.version == 13);
    for (final sql in heardMigration.statements.skip(3)) {
      await adb.db.execute(sql);
    }
    final r = (await store.row('e' * 32))!;
    expect((r.kind, r.name, r.hops), (HeardKind.person, 'Peer', 2));
  });
}
