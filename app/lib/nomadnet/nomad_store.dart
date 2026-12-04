import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../storage/database.dart';
import 'browser_sync.dart';
import 'page_cache.dart';

class NomadNodeRow {
  NomadNodeRow({
    required this.hash,
    required this.name,
    required this.hops,
    required this.firstSeen,
    required this.lastSeen,
    required this.announced,
    required this.favourite,
    required this.identify,
    this.fontScale = 1.0,
    this.wrapAll = false,
    this.loraSeen,
  });

  factory NomadNodeRow.fromMap(Map<String, Object?> m) => NomadNodeRow(
    hash: m['hash']! as String,
    name: m['name']! as String,
    hops: m['hops'] as int?,
    firstSeen: m['first_seen']! as int,
    lastSeen: m['last_seen']! as int,
    announced: (m['announced']! as int) == 1,
    favourite: (m['favourite']! as int) == 1,
    identify: (m['identify']! as int) == 1,
    fontScale: (m['font_scale'] as num?)?.toDouble() ?? 1.0,
    wrapAll: (m['wrap_all'] as int?) == 1,
    loraSeen: m['lora_seen'] as int?,
  );

  final String hash;
  final String name;
  final int? hops;
  final int firstSeen;
  final int lastSeen;

  /// True if learned from an announce (false: only visited by address).
  final bool announced;
  final bool favourite;

  /// "Identify to this node" (reveals the device identity); default off.
  final bool identify;

  /// Page zoom multiplier on top of fit-to-width (1.0 = fit).
  final double fontScale;

  /// "Wrap long lines": wrap structural lines too.
  final bool wrapAll;

  /// When an announce of this node last came in over LoRa (ms), or null.
  final int? loraSeen;

  /// Heard over LoRa at least once: the row shows the "LoRa" tag.
  bool get viaLora => loraSeen != null;

  String get title => name.isEmpty ? hash : name;

  @override
  bool operator ==(Object other) =>
      other is NomadNodeRow &&
      other.hash == hash &&
      other.name == name &&
      other.hops == hops &&
      other.firstSeen == firstSeen &&
      other.lastSeen == lastSeen &&
      other.announced == announced &&
      other.favourite == favourite &&
      other.identify == identify &&
      other.fontScale == fontScale &&
      other.wrapAll == wrapAll &&
      other.loraSeen == loraSeen;

  @override
  int get hashCode => Object.hash(
    hash,
    name,
    hops,
    firstSeen,
    lastSeen,
    announced,
    favourite,
    identify,
    fontScale,
    wrapAll,
    loraSeen,
  );
}

class NomadBookmark {
  NomadBookmark(this.id, this.url, this.title, this.created);
  final int id;
  final String url;
  final String title;
  final int created;

  @override
  bool operator ==(Object other) =>
      other is NomadBookmark &&
      other.id == id &&
      other.url == url &&
      other.title == title &&
      other.created == created;

  @override
  int get hashCode => Object.hash(id, url, title, created);
}

class NomadHistoryEntry {
  NomadHistoryEntry(this.id, this.url, this.title, this.ts);
  final int id;
  final String url;
  final String title;
  final int ts;

  @override
  bool operator ==(Object other) =>
      other is NomadHistoryEntry &&
      other.id == id &&
      other.url == url &&
      other.title == title &&
      other.ts == ts;

  @override
  int get hashCode => Object.hash(id, url, title, ts);
}

/// SQL of the NomadNet browser: nodes, bookmarks, history and the page
/// cache storage.
class NomadStore implements PageCacheStore {
  NomadStore(this.adb);
  final AppDatabase adb;
  Database get _db => adb.db;

  /// Runs [query] now and after NomadNet data changes (coalesced, see
  /// [AppDatabase.watch]).
  Stream<T> watch<T>(Future<T> Function() query, {Duration? coalesce}) =>
      adb.watch(query, on: DbTopics.onlyNomad, coalesce: coalesce);

  // -------------------------------------------------------------------- nodes

  /// Records an announce: inserts the node or updates name/hops/last seen
  /// (favourite and identify flags are kept). An empty announced name keeps
  /// a previously known name. [lora]: the announce came in over LoRa (the
  /// time is remembered; announces over other interfaces keep it).
  Future<void> upsertAnnounced(
    String hash, {
    required String name,
    required int hops,
    bool lora = false,
    int? nowMs,
  }) async {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    if (lora) {
      // first time heard over LoRa: the other devices learn it too
      await _db.transaction((t) async {
        final prev = await t.query(
          'nomad_nodes',
          columns: ['lora_seen'],
          where: 'hash = ?',
          whereArgs: [hash],
        );
        await _upsertAnnounced(t, hash, name, hops, now, lora: true);
        if (prev.isEmpty || prev.first['lora_seen'] == null) {
          await BrowserSyncStore.mark(
            t,
            'l:$hash',
            (ts) => BrowserOps.loraSeen(hash, name, ts),
            nowMs: now,
          );
        }
      });
    } else {
      await _upsertAnnounced(_db, hash, name, hops, now, lora: false);
    }
    adb.notify(DbTopics.nomadAnnounce);
  }

  static Future<void> _upsertAnnounced(
    DatabaseExecutor x,
    String hash,
    String name,
    int hops,
    int now, {
    required bool lora,
  }) async {
    await x.rawInsert(
      'INSERT INTO nomad_nodes(hash, name, hops, first_seen, last_seen, announced, lora_seen) '
      'VALUES (?, ?, ?, ?, ?, 1, ?) '
      'ON CONFLICT(hash) DO UPDATE SET '
      "name = CASE WHEN excluded.name != '' THEN excluded.name ELSE nomad_nodes.name END, "
      'hops = excluded.hops, '
      'last_seen = excluded.last_seen, '
      'announced = 1, '
      'lora_seen = COALESCE(excluded.lora_seen, nomad_nodes.lora_seen)',
      [hash, name, hops, now, now, if (lora) now else null],
    );
  }

  /// Makes sure a row exists for a node visited by address.
  Future<void> ensureNode(String hash, {int? nowMs}) async {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    await _db.insert('nomad_nodes', {
      'hash': hash,
      'first_seen': now,
      'last_seen': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    adb.notify(DbTopics.onlyNomad);
  }

  Future<NomadNodeRow?> node(String hash) async {
    final r = await _db.query(
      'nomad_nodes',
      where: 'hash = ?',
      whereArgs: [hash],
      limit: 1,
    );
    return r.isEmpty ? null : NomadNodeRow.fromMap(r.first);
  }

  /// Nodes, favourites first, most recently announced next.
  Future<List<NomadNodeRow>> nodes({
    String? search,
    bool? favouritesOnly,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (search != null && search.trim().isNotEmpty) {
      where.add('(name LIKE ? OR hash LIKE ?)');
      final q = '%${search.trim()}%';
      args
        ..add(q)
        ..add(q);
    }
    if (favouritesOnly ?? false) where.add('favourite = 1');
    final r = await _db.query(
      'nomad_nodes',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args,
      orderBy: 'favourite DESC, last_seen DESC',
    );
    return [for (final m in r) NomadNodeRow.fromMap(m)];
  }

  Future<void> setFavourite(String hash, bool v) async {
    await ensureNode(hash);
    await _db.transaction((t) async {
      final n = await t.query(
        'nomad_nodes',
        where: 'hash = ?',
        whereArgs: [hash],
      );
      await t.update(
        'nomad_nodes',
        {'favourite': v ? 1 : 0},
        where: 'hash = ?',
        whereArgs: [hash],
      );
      final name = n.isEmpty ? '' : n.first['name']! as String;
      await BrowserSyncStore.mark(
        t,
        'f:$hash',
        (ts) =>
            v ? BrowserOps.favPut(hash, name, ts) : BrowserOps.favDel(hash, ts),
      );
    });
    adb.notify(DbTopics.onlyNomad);
  }

  Future<void> setIdentify(String hash, bool v) async {
    await ensureNode(hash);
    await _db.transaction((t) async {
      await t.update(
        'nomad_nodes',
        {'identify': v ? 1 : 0},
        where: 'hash = ?',
        whereArgs: [hash],
      );
      await BrowserSyncStore.mark(
        t,
        's:$hash:identify',
        (ts) => BrowserOps.settingPut(hash, 'identify', v, ts),
      );
    });
    adb.notify(DbTopics.onlyNomad);
  }

  /// Saves the page zoom and "wrap long lines" of a node.
  Future<void> setViewPrefs(
    String hash, {
    double? fontScale,
    bool? wrapAll,
  }) async {
    await ensureNode(hash);
    await _db.transaction((t) async {
      final cur = (await t.query(
        'nomad_nodes',
        where: 'hash = ?',
        whereArgs: [hash],
      )).first;
      await t.update(
        'nomad_nodes',
        {
          'font_scale': ?fontScale,
          if (wrapAll != null) 'wrap_all': wrapAll ? 1 : 0,
        },
        where: 'hash = ?',
        whereArgs: [hash],
      );
      if (fontScale != null &&
          fontScale != (cur['font_scale'] as num?)?.toDouble()) {
        await BrowserSyncStore.mark(
          t,
          's:$hash:font_scale',
          (ts) => BrowserOps.settingPut(hash, 'font_scale', fontScale, ts),
        );
      }
      if (wrapAll != null && wrapAll != ((cur['wrap_all'] as int?) == 1)) {
        await BrowserSyncStore.mark(
          t,
          's:$hash:wrap_all',
          (ts) => BrowserOps.settingPut(hash, 'wrap_all', wrapAll, ts),
        );
      }
    });
    adb.notify(DbTopics.onlyNomad);
  }

  /// Removes the node row. Its favourite flag and settings go back to the
  /// defaults everywhere (synced as a `fav.del` and default setting puts).
  Future<void> forgetNode(String hash) async {
    await _db.transaction((t) async {
      final n = await t.query(
        'nomad_nodes',
        where: 'hash = ?',
        whereArgs: [hash],
      );
      if (n.isNotEmpty) {
        final r = n.first;
        if (r['favourite'] == 1) {
          await BrowserSyncStore.mark(
            t,
            'f:$hash',
            (ts) => BrowserOps.favDel(hash, ts),
          );
        }
        if (((r['font_scale'] as num?)?.toDouble() ?? 1.0) != 1.0) {
          await BrowserSyncStore.mark(
            t,
            's:$hash:font_scale',
            (ts) => BrowserOps.settingPut(hash, 'font_scale', 1.0, ts),
          );
        }
        for (final k in ['wrap_all', 'identify']) {
          if (r[k] == 1) {
            await BrowserSyncStore.mark(
              t,
              's:$hash:$k',
              (ts) => BrowserOps.settingPut(hash, k, false, ts),
            );
          }
        }
      }
      await t.delete('nomad_nodes', where: 'hash = ?', whereArgs: [hash]);
    });
    adb.notify(DbTopics.onlyNomad);
  }

  // ---------------------------------------------------------------- bookmarks

  Future<void> addBookmark(String url, String title, {int? nowMs}) async {
    final created = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((t) async {
      await t.insert('nomad_bookmarks', {
        'url': url,
        'title': title,
        'created': created,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await BrowserSyncStore.mark(
        t,
        'b:$url',
        (ts) => BrowserOps.bookmarkPut(url, title, created, ts),
        nowMs: nowMs,
      );
    });
    adb.notify(DbTopics.onlyNomad);
  }

  Future<void> removeBookmark(String url) async {
    await _db.transaction((t) async {
      await t.delete('nomad_bookmarks', where: 'url = ?', whereArgs: [url]);
      await BrowserSyncStore.mark(
        t,
        'b:$url',
        (ts) => BrowserOps.bookmarkDel(url, ts),
      );
    });
    adb.notify(DbTopics.onlyNomad);
  }

  Future<bool> isBookmarked(String url) async =>
      Sqflite.firstIntValue(
        await _db.rawQuery(
          'SELECT COUNT(*) FROM nomad_bookmarks WHERE url = ?',
          [url],
        ),
      )! >
      0;

  Future<List<NomadBookmark>> bookmarks() async {
    final r = await _db.query('nomad_bookmarks', orderBy: 'created DESC');
    return [
      for (final m in r)
        NomadBookmark(
          m['id']! as int,
          m['url']! as String,
          m['title']! as String,
          m['created']! as int,
        ),
    ];
  }

  // ------------------------------------------------------------------ history

  static const historyLimit = browserHistoryLimit;

  /// Records a visit; consecutive visits of the same URL collapse. The visit
  /// is uploaded later, in a batch (see `VaultService`).
  Future<void> addHistory(String url, String title, {int? nowMs}) async {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final last = await _db.query(
      'nomad_history',
      orderBy: 'ts DESC, id DESC',
      limit: 1,
    );
    if (last.isNotEmpty && last.first['url'] == url) {
      await _db.update(
        'nomad_history',
        {'ts': now, if (title.isNotEmpty) 'title': title, 'synced': 0},
        where: 'id = ?',
        whereArgs: [last.first['id']],
      );
    } else {
      await _db.insert('nomad_history', {
        'url': url,
        'title': title,
        'ts': now,
      });
      await BrowserSyncStore.prune(_db);
    }
    adb.notify(DbTopics.onlyNomad);
  }

  Future<List<NomadHistoryEntry>> history({int limit = 200}) async {
    final r = await _db.query(
      'nomad_history',
      orderBy: 'ts DESC, id DESC',
      limit: limit,
    );
    return [
      for (final m in r)
        NomadHistoryEntry(
          m['id']! as int,
          m['url']! as String,
          m['title']! as String,
          m['ts']! as int,
        ),
    ];
  }

  Future<void> clearHistory() async {
    await _db.transaction((t) async {
      await t.delete('nomad_history');
      await BrowserSyncStore.markHistoryCleared(t);
    });
    adb.notify(DbTopics.onlyNomad);
  }

  // -------------------------------------------------------------- page cache

  @override
  Future<(Uint8List, int)?> read(String url) async {
    final r = await _db.query(
      'nomad_cache',
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    if (r.isEmpty) return null;
    return (
      Uint8List.fromList(r.first['data']! as List<int>),
      r.first['expires']! as int,
    );
  }

  @override
  Future<void> write(String url, Uint8List data, int expiresAtMs) => _db.insert(
    'nomad_cache',
    {'url': url, 'data': data, 'expires': expiresAtMs},
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  @override
  Future<void> delete(String url) =>
      _db.delete('nomad_cache', where: 'url = ?', whereArgs: [url]);

  @override
  Future<void> deleteExpired(int nowMs) =>
      _db.delete('nomad_cache', where: 'expires <= ?', whereArgs: [nowMs]);

  Future<void> clearCache() => _db.delete('nomad_cache');
}
