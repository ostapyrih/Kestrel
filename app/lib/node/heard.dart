import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import 'package:sqflite/sqflite.dart';

import '../nomadnet/browser_sync.dart';
import '../storage/database.dart';

/// What a heard destination is (the Nodes tab filters).
enum HeardKind {
  person('person'),
  page('page'),
  prop('prop'),
  hub('hub');

  const HeardKind(this.id);

  /// Stored value (`heard.kind`, op `heard.lora`).
  final String id;

  static HeardKind? of(String id) {
    for (final k in values) {
      if (k.id == id) return k;
    }
    return null;
  }
}

/// A row of the `heard` table.
class HeardRow {
  const HeardRow({
    required this.hash,
    required this.kind,
    required this.name,
    required this.lastSeen,
    this.hops,
    this.loraSeen,
    this.loraRssi,
    this.loraSnr,
  });

  factory HeardRow.fromMap(Map<String, Object?> m) => HeardRow(
    hash: m['hash']! as String,
    kind: HeardKind.of(m['kind']! as String) ?? HeardKind.person,
    name: m['name']! as String,
    hops: m['hops'] as int?,
    lastSeen: m['last_seen']! as int,
    loraSeen: m['lora_seen'] as int?,
    loraRssi: m['lora_rssi'] as int?,
    loraSnr: (m['lora_snr'] as num?)?.toDouble(),
  );

  /// Destination hash, hex.
  final String hash;
  final HeardKind kind;

  /// Announced name ('' if none).
  final String name;
  final int? hops;

  /// Last announce heard, ms.
  final int lastSeen;

  /// Last time heard over a LoRa radio (this device's or a sibling's), ms.
  final int? loraSeen;
  final int? loraRssi;
  final double? loraSnr;

  bool get viaLora => loraSeen != null;

  @override
  bool operator ==(Object other) =>
      other is HeardRow &&
      other.hash == hash &&
      other.kind == kind &&
      other.name == name &&
      other.hops == hops &&
      other.lastSeen == lastSeen &&
      other.loraSeen == loraSeen &&
      other.loraRssi == loraRssi &&
      other.loraSnr == loraSnr;

  @override
  int get hashCode => Object.hash(
    hash,
    kind,
    name,
    hops,
    lastSeen,
    loraSeen,
    loraRssi,
    loraSnr,
  );
}

/// One announce to record.
class HeardEntry {
  const HeardEntry({
    required this.hash,
    required this.kind,
    required this.name,
    required this.hops,
    required this.at,
    this.lora = false,
    this.rssi,
    this.snr,
  });

  final String hash;
  final HeardKind kind;
  final String name;
  final int hops;
  final int at;

  /// Came in over this device's RNode.
  final bool lora;
  final int? rssi;
  final double? snr;
}

/// The `heard` table: everything heard on the network.
class HeardStore {
  HeardStore(this.adb);
  final AppDatabase adb;
  Database get _db => adb.db;

  /// A LoRa sighting is told to the other devices at most this often per
  /// destination.
  static const loraSyncEvery = Duration(minutes: 10);

  /// Rows not heard for this long are forgotten (LoRa ones are kept).
  static const keep = Duration(days: 30);

  /// Records a burst of announces in one transaction (one notification).
  Future<void> record(Iterable<HeardEntry> entries) async {
    final list = entries.toList();
    if (list.isEmpty) return;
    await _db.transaction((t) async {
      for (final e in list) {
        if (e.lora) await _markLora(t, e);
        await t.rawInsert(
          'INSERT INTO heard(hash, kind, name, hops, last_seen, lora_seen, '
          'lora_rssi, lora_snr) VALUES (?, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT(hash) DO UPDATE SET '
          'kind = excluded.kind, '
          "name = CASE WHEN excluded.name != '' THEN excluded.name "
          'ELSE heard.name END, '
          // copies of one announce arrive over several paths within
          // seconds: keep the shortest; a later announce sets it anew
          'hops = CASE WHEN heard.hops IS NULL '
          'OR excluded.last_seen - heard.last_seen > 60000 '
          'THEN excluded.hops ELSE MIN(heard.hops, excluded.hops) END, '
          'last_seen = MAX(heard.last_seen, excluded.last_seen), '
          'lora_rssi = CASE WHEN excluded.lora_seen IS NOT NULL '
          'THEN excluded.lora_rssi ELSE heard.lora_rssi END, '
          'lora_snr = CASE WHEN excluded.lora_seen IS NOT NULL '
          'THEN excluded.lora_snr ELSE heard.lora_snr END, '
          'lora_seen = COALESCE(excluded.lora_seen, heard.lora_seen)',
          [
            e.hash,
            e.kind.id,
            e.name,
            e.hops,
            e.at,
            if (e.lora) e.at else null,
            if (e.lora) e.rssi else null,
            if (e.lora) e.snr else null,
          ],
        );
      }
    });
    adb.notify(DbTopics.heardAnnounce);
  }

  /// Queues a `heard.lora` op for the other devices unless one went out for
  /// this destination within [loraSyncEvery].
  Future<void> _markLora(Transaction t, HeardEntry e) async {
    final prev = await t.query(
      'heard',
      columns: ['lora_seen'],
      where: 'hash = ?',
      whereArgs: [e.hash],
    );
    final last = prev.isEmpty ? null : prev.first['lora_seen'] as int?;
    if (last != null && e.at - last < loraSyncEvery.inMilliseconds) return;
    await BrowserSyncStore.mark(
      t,
      'r:${e.hash}',
      (ts) => BrowserOps.heardLora(
        e.hash,
        e.kind.id,
        e.name,
        ts,
        hops: e.hops,
        rssi: e.rssi,
        snr: e.snr,
      ),
      nowMs: e.at,
    );
  }

  /// Heard destinations, most recently heard first. [kind] filters,
  /// [search] matches the name or the address, [loraOnly] keeps those heard
  /// over LoRa (ordered by that time).
  Future<List<HeardRow>> list({
    HeardKind? kind,
    String? search,
    bool loraOnly = false,
    int limit = 500,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (kind != null) {
      where.add('kind = ?');
      args.add(kind.id);
    }
    if (loraOnly) where.add('lora_seen IS NOT NULL');
    final q = search?.trim() ?? '';
    if (q.isNotEmpty) {
      where.add('(name LIKE ? OR hash LIKE ?)');
      args
        ..add('%$q%')
        ..add('%${q.toLowerCase()}%');
    }
    final r = await _db.query(
      'heard',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: loraOnly ? 'lora_seen DESC' : 'last_seen DESC',
      limit: limit,
    );
    return [for (final m in r) HeardRow.fromMap(m)];
  }

  /// How many destinations are known (per [kind] if given).
  Future<int> count({HeardKind? kind}) async {
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM heard'
      '${kind == null ? '' : ' WHERE kind = ?'}',
      [?kind?.id],
    );
    return (r.first['n'] as int?) ?? 0;
  }

  Future<HeardRow?> row(String hash) async {
    final r = await _db.query(
      'heard',
      where: 'hash = ?',
      whereArgs: [hash],
      limit: 1,
    );
    return r.isEmpty ? null : HeardRow.fromMap(r.first);
  }

  /// Forgets rows not heard for [keep] that were never heard over LoRa.
  Future<void> prune({int? nowMs}) async {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final n = await _db.delete(
      'heard',
      where: 'last_seen < ? AND lora_seen IS NULL',
      whereArgs: [now - keep.inMilliseconds],
    );
    if (n > 0) adb.notify(DbTopics.onlyHeard);
  }

  Stream<T> watch<T>(Future<T> Function() query, {Duration? coalesce}) =>
      adb.watch(query, on: DbTopics.onlyHeard, coalesce: coalesce);
}

final _delivery = toHex(Destination.nameHashFor('lxmf', const ['delivery']));
final _propagation = toHex(
  Destination.nameHashFor('lxmf', const ['propagation']),
);
final _nomad = toHex(Destination.nameHashFor('nomadnetwork', const ['node']));
final _hub = toHex(Destination.nameHashFor('rrc', const ['hub']));

/// [name] without what no font can show: control characters, private-use
/// code points (Nerd Font icons and the like render as an empty box) and
/// noncharacters; trimmed.
String visibleName(String name) {
  final out = StringBuffer();
  for (final r in name.runes) {
    final hidden =
        r < 0x20 ||
        (r >= 0x7f && r < 0xa0) ||
        (r >= 0xe000 && r <= 0xf8ff) ||
        r >= 0xf0000 ||
        (r >= 0xfdd0 && r <= 0xfdef) ||
        (r & 0xfffe) == 0xfffe;
    if (!hidden) out.writeCharCode(r);
  }
  return out.toString().trim();
}

/// Kind and name of an announce, or null for other apps.
(HeardKind, String)? classifyAnnounce(AnnounceEvent e) {
  final c = _classify(e);
  return c == null ? null : (c.$1, visibleName(c.$2));
}

(HeardKind, String)? _classify(AnnounceEvent e) {
  final nh = toHex(e.announce.nameHash);
  if (nh == _delivery) {
    return (
      HeardKind.person,
      LxmAnnounceData.parse(e.appData).displayName?.trim() ?? '',
    );
  }
  if (nh == _nomad) {
    return (
      HeardKind.page,
      utf8.decode(e.appData, allowMalformed: true).trim(),
    );
  }
  if (nh == _propagation) {
    return (
      HeardKind.prop,
      PropagationNodeData.parse(e.appData)?.name?.trim() ?? '',
    );
  }
  if (nh == _hub) return (HeardKind.hub, _hubName(e.appData));
  return null;
}

/// An RRC hub's announce data: a UTF-8 name, or msgpack carrying one.
String _hubName(List<int> data) {
  if (data.isEmpty) return '';
  try {
    final s = utf8.decode(data);
    if (!s.runes.any((r) => r < 0x20)) return s.trim();
  } on FormatException {
    // not plain text
  }
  try {
    final v = unpackb(data is Uint8List ? data : Uint8List.fromList(data));
    Object? pick(Object? x) => switch (x) {
      String s => s,
      List<Object?> l => l.whereType<String>().firstOrNull,
      Map<Object?, Object?> m => m['name'] ?? m['n'],
      _ => null,
    };
    final n = pick(v);
    return n is String ? n.trim() : '';
  } on Object {
    return '';
  }
}

/// Records every announce heard on any interface ([Reticulum.heard], also
/// the copies the path table skips) into the [HeardStore], in batches.
/// Copies that came in over an RNode carry the radio's signal.
class HeardService {
  HeardService({required this.store, this.flushDelay = defaultFlushDelay});

  static const defaultFlushDelay = Duration(seconds: 2);

  final HeardStore store;
  final Duration flushDelay;

  final Map<String, HeardEntry> _pending = {};
  StreamSubscription<AnnounceEvent>? _sub;
  Timer? _timer;
  Future<void> _tail = Future.value();

  void start(Stream<AnnounceEvent> heard) {
    _sub ??= heard.listen(onAnnounce);
    unawaited(store.prune());
  }

  void onAnnounce(AnnounceEvent e, {DateTime? now}) {
    final c = classifyAnnounce(e);
    if (c == null) return;
    final iface = e.interface;
    final lora = iface is RNodeInterface;
    final hash = toHex(e.destinationHash);
    final entry = HeardEntry(
      hash: hash,
      kind: c.$1,
      name: c.$2,
      hops: e.hops,
      at: (now ?? DateTime.now()).millisecondsSinceEpoch,
      lora: lora,
      rssi: lora ? iface.status.rssi : null,
      snr: lora ? iface.status.snr : null,
    );
    final prev = _pending[hash];
    // Within one batch a LoRa copy beats any other copy (it carries the
    // signal), else the copy with the fewest hops wins.
    final keepPrev =
        prev != null &&
        ((prev.lora && !lora) || (prev.lora == lora && prev.hops <= e.hops));
    if (!keepPrev) _pending[hash] = entry;
    _timer ??= Timer(flushDelay, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Writes what is waiting (also called by tests).
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _tail = _tail.then((_) async {
      if (_pending.isEmpty) return;
      final batch = [..._pending.values];
      _pending.clear();
      try {
        await store.record(batch);
      } on Object {
        // the database is closing; the next announce comes again
      }
    });
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await flush();
  }
}
