import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../group/attachment_sync.dart';
import '../nomadnet/browser_sync.dart';
import '../notifications/notification_models.dart';
import 'database.dart';
import 'message_attachment.dart';

/// Delivery status shown on a message (docs/PLAN.md section 2.3).
abstract final class MsgStatus {
  static const queued = 'queued';
  static const sending = 'sending';
  static const sent = 'sent';
  static const delivered = 'delivered';
  static const failed = 'failed';
  static const received = 'received';
  static const cancelled = 'cancelled';
}

class ChatRow {
  ChatRow({
    required this.id,
    required this.accountIdentity,
    required this.kind,
    required this.peerHash,
    required this.title,
    required this.lastTs,
    required this.unread,
    this.lastText,
    this.bridgeLastId,
    this.olderDone = false,
    this.remoteDeviceId,
    this.remoteDeviceName,
    this.lastTransport,
  });

  factory ChatRow.fromMap(Map<String, Object?> m) => ChatRow(
    id: m['id']! as int,
    accountIdentity: m['identity']! as String,
    kind: m['kind']! as String,
    peerHash: m['peer_hash'] as String?,
    title: m['title'] as String?,
    lastTs: m['last_ts'] as int?,
    unread: (m['unread'] as int?) ?? 0,
    lastText: m['last_text'] as String?,
    bridgeLastId: m['bridge_last_id'] as int?,
    olderDone: (m['bridge_older_done'] as int?) == 1,
    lastTransport: m['last_transport'] as String?,
  );

  final int id;

  /// `A` or `B`.
  final String accountIdentity;
  final String kind;
  final String? peerHash;
  final String? title;
  final int? lastTs;
  final int unread;
  final String? lastText;

  /// Highest bridge (MeshChatX) message id stored for this chat (account A).
  final int? bridgeLastId;

  /// True once the bridge said there is nothing older to page back to.
  final bool olderDone;

  /// Set for a read-only history synced from another device of the user
  /// (vault, protocol section 9): the id of that device and its name. The
  /// [id] of such a chat is negative (`-vault_chats.id`).
  final String? remoteDeviceId;
  final String? remoteDeviceName;

  /// Transport of the newest message (`tcp`, `lora`, ...), for the LoRa tag.
  final String? lastTransport;

  bool get isRemote => remoteDeviceId != null;

  String get displayTitle => (title != null && title!.isNotEmpty)
      ? title!
      : (peerHash == null ? '?' : shortHash(peerHash!));
}

/// Remote (vault) chats and messages use negative ids: `-vault_chats.id`.
bool isRemoteId(int id) => id < 0;

class MessageRow {
  MessageRow({
    required this.id,
    required this.chatId,
    required this.direction,
    required this.lxmfHash,
    required this.text,
    required this.ts,
    required this.senderIdentity,
    required this.route,
    required this.transport,
    required this.status,
    required this.error,
    required this.signatureValid,
    this.originDevice,
    this.bridgeId,
    this.cmdId,
  });

  factory MessageRow.fromMap(Map<String, Object?> m) => MessageRow(
    id: m['id']! as int,
    chatId: m['chat_id']! as int,
    direction: m['direction']! as String,
    lxmfHash: m['lxmf_hash'] as String?,
    text: m['text']! as String,
    ts: m['ts']! as int,
    senderIdentity: m['sender_identity']! as String,
    route: m['route'] as String?,
    transport: m['transport']! as String,
    status: m['status']! as String,
    error: m['error'] as String?,
    signatureValid: m['signature_valid'] == null
        ? null
        : m['signature_valid'] == 1,
    originDevice: m['origin_device'] as String?,
    bridgeId: m['bridge_id'] as int?,
    cmdId: m['cmd_id'] as String?,
  );

  final int id;
  final int chatId;
  final String direction;
  final String? lxmfHash;
  final String text;

  /// Milliseconds since epoch.
  final int ts;
  final String senderIdentity;
  final String? route;
  final String transport;
  final String status;
  final String? error;
  final bool? signatureValid;

  /// Device id that sent this message through the bridge (account A); null
  /// for incoming messages and for messages typed in the MeshChatX web UI.
  final String? originDevice;

  /// MeshChatX message id (account A).
  final int? bridgeId;

  /// Idempotency key of the bridge command that sent this message.
  final String? cmdId;

  bool get outgoing => direction == 'out';
}

typedef MessageReaction = ({String emoji, bool mine, bool pending});

class LogRow {
  LogRow(this.stage, this.ts, this.detail);
  final String stage;
  final int ts;
  final String? detail;
}

class PeerRow {
  PeerRow(this.hash, this.displayName, this.lastSeen, this.hops);
  final String hash;
  final String? displayName;
  final int lastSeen;
  final int? hops;
}

String shortHash(String h) =>
    h.length <= 12 ? h : '${h.substring(0, 6)}..${h.substring(h.length - 4)}';

/// A chat removed by [Repo.deleteChats].
class DeletedChat {
  DeletedChat({
    required this.chatId,
    required this.identity,
    required this.peerHash,
    required this.lastTsMs,
    required this.messages,
    required this.unsent,
    required this.uploaded,
  });
  final int chatId;

  /// `A` or `B`.
  final String identity;
  final String? peerHash;

  /// Time of the newest deleted message (ms), null for an empty chat.
  final int? lastTsMs;
  final int messages;

  /// Queued/sending messages that were cancelled by the deletion.
  final int unsent;

  /// Some of the messages had been uploaded to the vault.
  final bool uploaded;
}

class _Deleted {
  _Deleted(this.messageIds, this.maxTs, this.unsent, this.uploaded);
  final List<int> messageIds;
  final int? maxTs;
  final int unsent;
  final bool uploaded;
}

/// All SQL of the app. The only code that deletes chats or messages is
/// [purgeBridgeAccountData] (account A is a cache of MeshChatX, so turning
/// the bridge off drops it, together with the downloaded histories of the
/// other devices), [resetVaultForNewBridge] (vault caches only) and the
/// user's chat deletion: [deleteChats] / [applyChatDeleted] through
/// `_deleteChatRows` (scoped by the account of each chat) and
/// [removeVaultHistory] (scoped by the other device). A mode switch never
/// deletes account B.
class Repo {
  Repo(this.adb);
  final AppDatabase adb;
  Database get _db => adb.db;

  final _incoming = StreamController<IncomingMessage>.broadcast();

  /// Every message that was newly stored as incoming (never a duplicate, never
  /// a message of another device's history): what notifications react to.
  Stream<IncomingMessage> get incomingMessages => _incoming.stream;

  /// Announces a stored incoming message. Account A messages only count while
  /// their chat is unread (a conversation already read in MeshChatX is not
  /// news), and a [ts] older than a day is history, not a new message.
  Future<void> announceIncoming({
    required String identity,
    required int chatId,
    required String hash,
    required String text,
    required DateTime ts,
  }) async {
    if (!_incoming.hasListener) return;
    final c = await chat(chatId);
    if (c == null) return;
    if (identity == 'A' && c.unread == 0) return;
    final old = DateTime.now().difference(ts) > const Duration(days: 1);
    _incoming.add(
      IncomingMessage(
        identity: identity,
        chatId: chatId,
        peerHash: c.peerHash,
        sender: c.displayTitle,
        text: text,
        hash: hash,
        ts: ts,
        isHistory: identity == 'A' && old,
      ),
    );
  }

  /// See [AppDatabase.watch].
  Stream<T> watch<T>(Future<T> Function() query, {Set<String>? on}) =>
      adb.watch(query, on: on);

  /// How long [watch] waits to coalesce a burst of database changes.
  static Duration get watchCoalesce => AppDatabase.watchCoalesce;
  static set watchCoalesce(Duration d) => AppDatabase.watchCoalesce = d;

  // ----------------------------------------------------------------- settings

  Future<String?> getSetting(String key) async {
    final r = await _db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return r.isEmpty ? null : r.first['value']! as String;
  }

  Future<void> setSetting(String key, String value) async {
    // unchanged values are neither written (fsync) nor broadcast to watchers
    if (await getSetting(key) == value) return;
    await _db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    adb.notify(DbTopics.onlySettings);
  }

  Future<bool> bridgeEnabled() async =>
      (await getSetting(SettingKeys.bridgeEnabled)) == '1';

  /// Mode toggle: touches only `settings`. Deleting account A's cache is a
  /// separate, explicit step ([purgeBridgeAccountData]).
  Future<void> setBridgeEnabled(bool v) =>
      setSetting(SettingKeys.bridgeEnabled, v ? '1' : '0');

  /// This device left the group (or was removed): deletes everything it got
  /// as a member. Chats and messages of every account, the histories of the
  /// other devices, outgoing queues, the sync bookkeeping and the bridge's
  /// device list go; the network view (peers, heard, NomadNet nodes, pages,
  /// bookmarks) and the settings stay. The remaining devices keep it all.
  Future<void> wipeGroupData() async {
    await _db.transaction((txn) async {
      for (final t in const [
        'delivery_log',
        'outbox',
        'messages',
        'chats',
        'vault_messages',
        'vault_chats',
        'vault_seen',
        'vault_upload',
        'vault_pending',
        'vault_tombstones',
        'vault_delete_out',
        'a_tombstones',
        'deleted_messages',
        'message_reactions',
        'bridge_reactions',
        'reaction_outbox',
        'group_legacy_devices',
        'browser_sync',
        'bridge_devices',
        'rrc_messages',
        'rrc_rooms',
      ]) {
        await txn.delete(t);
      }
      for (final e in {
        SettingKeys.vaultCursor: '0',
        SettingKeys.vaultLastSeq: '0',
        SettingKeys.browserBackfilled: '',
      }.entries) {
        await txn.insert('settings', {
          'key': e.key,
          'value': e.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    adb.notify();
  }

  /// Turning the bridge off: removes everything that belongs to account A
  /// (chats, messages, delivery log, outbox, RRC rooms and messages, the
  /// device-list cache, sync cursors and state id; per-chat ids and read
  /// state live in the chat rows) in ONE transaction. Account B rows and the
  /// pairing (bridge address, identity) are never touched, so turning the
  /// bridge on again needs no re-pairing and simply syncs from scratch.
  /// Tombstones (`a_tombstones`, `vault_tombstones`) are KEPT: a deleted chat
  /// must not come back from a later sync.
  Future<void> purgeBridgeAccountData() async {
    final a = await accountId('A');
    await _db.transaction((txn) async {
      // downloaded histories of the other devices and the download position;
      // this device's own B data, the upload sequence and the key chain stay
      // (histories of retired own identities, `group_legacy_devices`, stay:
      // they are not re-downloadable)
      await txn.rawDelete(
        'DELETE FROM vault_messages WHERE device_id NOT IN '
        '(SELECT device_id FROM group_legacy_devices)',
      );
      await txn.rawDelete(
        'DELETE FROM vault_chats WHERE device_id NOT IN '
        '(SELECT device_id FROM group_legacy_devices)',
      );
      await txn.rawDelete('DELETE FROM vault_seen');
      await txn.rawDelete(
        'DELETE FROM delivery_log WHERE message_id IN '
        '(SELECT id FROM messages WHERE account_id = ?)',
        [a],
      );
      await txn.rawDelete('DELETE FROM outbox WHERE account_id = ?', [a]);
      await txn.rawDelete('DELETE FROM messages WHERE account_id = ?', [a]);
      await txn.rawDelete('DELETE FROM chats WHERE account_id = ?', [a]);
      await txn.delete('rrc_messages');
      await txn.delete('rrc_rooms');
      await txn.delete('bridge_devices');
      await txn.delete('bridge_reactions');
      for (final e in {
        SettingKeys.bridgeStateId: '',
        SettingKeys.bridgeCursor: '0',
        SettingKeys.vaultCursor: '0',
      }.entries) {
        await txn.insert('settings', {
          'key': e.key,
          'value': e.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    adb.notify();
  }

  // ------------------------------------------------------- deleting chats

  /// Messages of [chatIds] that are not on the wire yet (queued in the
  /// outbox) and would be cancelled by [deleteChats]. Remote ids count 0.
  Future<int> unsentCount(Iterable<int> chatIds) async {
    var n = 0;
    for (final id in chatIds) {
      if (isRemoteId(id)) continue;
      final r = await _db.rawQuery(
        "SELECT COUNT(*) AS c FROM messages WHERE chat_id = ? "
        "AND direction = 'out' AND status IN ('queued', 'sending')",
        [id],
      );
      n += (r.first['c']! as int);
    }
    return n;
  }

  /// Hard-deletes whole chats of this device (account B or the cached
  /// account A) with their messages, delivery log and outbox rows, in ONE
  /// transaction. Every statement is scoped by the `account_id` of the chat
  /// being deleted, so no other account's rows are touched. Read-only
  /// histories of other devices (negative ids) are ignored: they go through
  /// [removeVaultHistory].
  ///
  /// For B chats whose messages were uploaded to the vault a `delete_chat`
  /// blob is queued (`vault_delete_out`), and a vault blob that was already
  /// built from these messages is dropped, so they are never uploaded again.
  Future<List<DeletedChat>> deleteChats(Iterable<int> chatIds) async {
    final out = <DeletedChat>[];
    final gone = <int>{};
    await _db.transaction((txn) async {
      for (final id in chatIds.toSet()) {
        if (isRemoteId(id)) continue;
        final r = await txn.rawQuery(
          'SELECT c.id, c.account_id, c.peer_hash, a.identity FROM chats c '
          "JOIN accounts a ON a.id = c.account_id WHERE c.id = ? AND c.kind = 'lxmf'",
          [id],
        );
        if (r.isEmpty) continue;
        final accId = r.first['account_id']! as int;
        final identity = r.first['identity']! as String;
        final peer = r.first['peer_hash'] as String?;
        final d = await _deleteChatRows(txn, id, accId, null);
        gone.addAll(d.messageIds);
        if (identity == 'B' && peer != null) {
          // everything up to now stays deleted here too: a sibling that was
          // offline may still forward (or a propagation node re-deliver)
          // messages of this chat, which must not bring it back
          await _upsertTombstone(
            txn,
            groupTombstoneId,
            peer,
            DateTime.now().millisecondsSinceEpoch,
          );
        }
        out.add(
          DeletedChat(
            chatId: id,
            identity: identity,
            peerHash: peer,
            lastTsMs: d.maxTs,
            messages: d.messageIds.length,
            unsent: d.unsent,
            uploaded: d.uploaded,
          ),
        );
        if (identity == 'B' && peer != null && d.uploaded) {
          await txn.insert('vault_delete_out', {
            'peer_hash': peer,
            'before_ts': d.maxTs ?? DateTime.now().millisecondsSinceEpoch,
          });
        }
      }
      await _dropPendingBlobOf(txn, gone);
    });
    adb.notify();
    return out;
  }

  /// `chat_deleted` from the bridge (account A only): removes the messages
  /// of the chat with [peerHash] that were synced from MeshChatX and are not
  /// newer than [beforeTs] (Unix seconds), and the chat if nothing is left.
  /// Unsent local messages stay. Returns true if anything was removed.
  ///
  /// The tombstone (`a_tombstones`) is stored even when the chat is not here
  /// (yet), and bridge messages with `ts <= beforeTs` are refused from then on
  /// ([aTombstone]); it survives [purgeBridgeAccountData].
  Future<bool> applyChatDeleted(String peerHash, double beforeTs) async {
    final a = await accountId('A');
    var removed = false;
    await _db.transaction((txn) async {
      await txn.rawInsert(
        'INSERT INTO a_tombstones(peer_hash, before_ts) VALUES (?, ?) '
        'ON CONFLICT(peer_hash) DO UPDATE SET '
        'before_ts = MAX(before_ts, excluded.before_ts)',
        [peerHash, (beforeTs * 1000).ceil()],
      );
      final r = await txn.query(
        'chats',
        columns: ['id'],
        where: "account_id = ? AND kind = 'lxmf' AND peer_hash = ?",
        whereArgs: [a, peerHash],
      );
      if (r.isEmpty) return;
      final d = await _deleteChatRows(
        txn,
        r.first['id']! as int,
        a,
        (beforeTs * 1000).ceil(),
        keepUnsent: true,
      );
      removed = d.messageIds.isNotEmpty;
    });
    if (removed) adb.notify();
    return removed;
  }

  /// Joining a device group retires this device's old identity B: every
  /// own chat (account B) moves, with its messages, to the read-only
  /// histories under [oldDeviceId] and is labelled [deviceName]; the account
  /// B tables are left empty for the group identity. Unsent messages become
  /// failed history (the caller cancelled them in the router first).
  /// Returns the number of chats moved.
  Future<int> retireOwnHistory(String oldDeviceId, String deviceName) async {
    final b = await accountId('B');
    var moved = 0;
    await _db.transaction((txn) async {
      await txn.insert('group_legacy_devices', {
        'device_id': oldDeviceId,
        'name': deviceName,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final chats = await txn.query(
        'chats',
        where: "account_id = ? AND kind = 'lxmf' AND peer_hash IS NOT NULL",
        whereArgs: [b],
      );
      for (final c in chats) {
        final id = c['id']! as int;
        final peer = c['peer_hash']! as String;
        await txn.rawInsert(
          'INSERT INTO vault_chats(device_id, peer_hash, peer_name, last_ts) '
          'VALUES (?, ?, ?, ?) ON CONFLICT(device_id, peer_hash) DO UPDATE SET '
          'peer_name = COALESCE(excluded.peer_name, peer_name), '
          'last_ts = MAX(COALESCE(last_ts, 0), COALESCE(excluded.last_ts, 0))',
          [oldDeviceId, peer, c['title'], c['last_ts']],
        );
        final vc = await txn.query(
          'vault_chats',
          columns: ['id'],
          where: 'device_id = ? AND peer_hash = ?',
          whereArgs: [oldDeviceId, peer],
        );
        final vcid = vc.first['id']! as int;
        await txn.rawInsert(
          'INSERT OR IGNORE INTO vault_messages(chat_id, device_id, lxmf_hash, '
          'direction, title, text, ts, rts, status, route, transport, error) '
          "SELECT ?, ?, COALESCE(lxmf_hash, 'local-' || id), direction, title, "
          'text, ts, ts / 1000.0, '
          "CASE WHEN status IN ('queued', 'sending') THEN 'failed' ELSE status END, "
          'route, transport, error FROM messages WHERE chat_id = ?',
          [vcid, oldDeviceId, id],
        );
        await _deleteChatRows(txn, id, b, null);
        moved++;
      }
    });
    adb.notify();
    return moved;
  }

  /// True if [deviceId] is a retired identity B of this very device.
  Future<bool> isLegacyDevice(String deviceId) async => (await _db.query(
    'group_legacy_devices',
    where: 'device_id = ?',
    whereArgs: [deviceId],
    limit: 1,
  )).isNotEmpty;

  /// Deletion cut-off (ms) of account A's chat with [peerHash], or null.
  Future<int?> aTombstone(String peerHash, {DatabaseExecutor? db}) async {
    final t = await (db ?? _db).query(
      'a_tombstones',
      columns: ['before_ts'],
      where: 'peer_hash = ?',
      whereArgs: [peerHash],
    );
    return t.isEmpty ? null : t.first['before_ts']! as int;
  }

  /// LXMF hashes of this device's B messages with [peerHash] up to
  /// [beforeTsMs] that are not on the wire yet (to cancel them in the router
  /// before [deleteOwnChatBefore]).
  Future<List<String>> unsentHashes(String peerHash, int beforeTsMs) async {
    final b = await accountId('B');
    final r = await _db.rawQuery(
      'SELECT m.lxmf_hash FROM messages m JOIN chats c ON c.id = m.chat_id '
      "WHERE m.account_id = ? AND c.peer_hash = ? AND c.kind = 'lxmf' "
      "AND m.direction = 'out' AND m.status IN ('queued', 'sending') "
      'AND m.ts <= ? AND m.lxmf_hash IS NOT NULL',
      [b, peerHash, beforeTsMs],
    );
    return [for (final m in r) m['lxmf_hash']! as String];
  }

  /// A `delete_chat` blob from another device names this device as the owner
  /// of the chat (`owner_device`): hard-deletes this device's own B messages
  /// with [peerHash] up to [beforeTsMs] (delivery log and unsent outbox rows
  /// included; the chat if nothing newer is left), drops a vault blob built
  /// from them and records the tombstone under [ownDeviceId]. Own B rows of
  /// that chat only; nothing is queued for upload.
  Future<bool> deleteOwnChatBefore(
    String ownDeviceId,
    String peerHash,
    int beforeTsMs,
  ) async {
    final b = await accountId('B');
    var removed = false;
    await _db.transaction((txn) async {
      final r = await txn.query(
        'chats',
        columns: ['id'],
        where: "account_id = ? AND kind = 'lxmf' AND peer_hash = ?",
        whereArgs: [b, peerHash],
      );
      if (r.isNotEmpty) {
        final d = await _deleteChatRows(
          txn,
          r.first['id']! as int,
          b,
          beforeTsMs,
        );
        removed = d.messageIds.isNotEmpty;
        await _dropPendingBlobOf(txn, d.messageIds.toSet());
      }
      await _upsertTombstone(txn, ownDeviceId, peerHash, beforeTsMs);
    });
    adb.notify();
    return removed;
  }

  Future<void> _upsertTombstone(
    DatabaseExecutor txn,
    String deviceId,
    String peer,
    int before,
  ) => txn.rawInsert(
    'INSERT INTO vault_tombstones(device_id, peer_hash, before_ts) '
    'VALUES (?, ?, ?) ON CONFLICT(device_id, peer_hash) DO UPDATE SET '
    'before_ts = MAX(before_ts, excluded.before_ts)',
    [deviceId, peer, before],
  );

  /// The one place that deletes chat rows. [beforeTsMs] null = everything of
  /// the chat, else only bridge-synced messages with `ts <= beforeTsMs`.
  Future<_Deleted> _deleteChatRows(
    DatabaseExecutor txn,
    int chatId,
    int accountId,
    int? beforeTsMs, {
    bool keepUnsent = false,
  }) async {
    final cond = beforeTsMs == null
        ? ''
        : keepUnsent
        ? ' AND ts <= ? AND (bridge_id IS NOT NULL OR lxmf_hash IS NOT NULL)'
        : ' AND ts <= ?';
    final a = <Object?>[chatId, accountId, ?beforeTsMs];
    final ids = [
      for (final m in await txn.rawQuery(
        'SELECT id, ts, direction, status FROM messages '
        'WHERE chat_id = ? AND account_id = ?$cond',
        a,
      ))
        m['id']! as int,
    ];
    final stat = await txn.rawQuery(
      'SELECT MAX(ts) AS m, SUM(direction = \'out\' AND status IN '
      '(\'queued\', \'sending\')) AS u FROM messages '
      'WHERE chat_id = ? AND account_id = ?$cond',
      a,
    );
    final up = await txn.rawQuery(
      'SELECT 1 FROM vault_upload WHERE message_id IN '
      '(SELECT id FROM messages WHERE chat_id = ? AND account_id = ?$cond) '
      'LIMIT 1',
      a,
    );
    await txn.rawDelete(
      'DELETE FROM delivery_log WHERE message_id IN '
      '(SELECT id FROM messages WHERE chat_id = ? AND account_id = ?$cond)',
      a,
    );
    await txn.rawDelete(
      'DELETE FROM outbox WHERE account_id = ? AND message_id IN '
      '(SELECT id FROM messages WHERE chat_id = ? AND account_id = ?$cond)',
      [accountId, ...a],
    );
    await txn.rawDelete(
      'DELETE FROM messages WHERE chat_id = ? AND account_id = ?$cond',
      a,
    );
    await txn.rawDelete(
      'DELETE FROM chats WHERE id = ? AND account_id = ? AND NOT EXISTS '
      '(SELECT 1 FROM messages WHERE chat_id = chats.id)',
      [chatId, accountId],
    );
    await txn.rawDelete(
      'DELETE FROM vault_upload WHERE message_id NOT IN '
      '(SELECT id FROM messages)',
    );
    return _Deleted(
      ids,
      stat.first['m'] as int?,
      (stat.first['u'] as int?) ?? 0,
      up.isNotEmpty,
    );
  }

  /// A vault blob that was built (but maybe not stored by the bridge) from
  /// messages that were just deleted must not be sent.
  Future<void> _dropPendingBlobOf(DatabaseExecutor txn, Set<int> gone) async {
    if (gone.isEmpty) return;
    final p = await txn.query('vault_pending', where: 'id = 1');
    if (p.isEmpty || p.first['marks'] == null) return;
    try {
      final marks = json.decode(p.first['marks']! as String) as List<Object?>;
      final hit = marks.any(
        (m) =>
            m is List &&
            m.isNotEmpty &&
            m.first is int &&
            gone.contains(m.first),
      );
      if (hit) await txn.delete('vault_pending');
    } on FormatException {
      await txn.delete('vault_pending');
    }
  }

  /// Removes a read-only history of ANOTHER device from this device and
  /// remembers it (`vault_tombstones`): messages of [deviceId] with [peerHash]
  /// up to [beforeTsMs] (null = all of them now) are deleted and a later vault
  /// download skips records that old; newer messages still arrive. Used when
  /// a `delete_chat` blob arrives and, with [uploadDelete], when the user
  /// deletes that chat here: a `delete_chat` blob naming [deviceId] as the
  /// owner is queued, so the owner and the other devices delete it too. Only
  /// rows of [deviceId] are touched; this device's own data never is.
  Future<void> removeVaultHistory(
    String deviceId,
    String peerHash, {
    int? beforeTsMs,
    bool uploadDelete = false,
  }) async {
    await _db.transaction((txn) async {
      final chat = await txn.query(
        'vault_chats',
        columns: ['id'],
        where: 'device_id = ? AND peer_hash = ?',
        whereArgs: [deviceId, peerHash],
      );
      var before = beforeTsMs;
      if (chat.isNotEmpty) {
        final cid = chat.first['id']! as int;
        if (before == null) {
          final m = await txn.rawQuery(
            'SELECT MAX(ts) AS m FROM vault_messages '
            'WHERE chat_id = ? AND device_id = ?',
            [cid, deviceId],
          );
          before = m.first['m'] as int?;
        }
        await txn.rawDelete(
          'DELETE FROM vault_messages WHERE chat_id = ? AND device_id = ? '
          'AND ts <= ?',
          [cid, deviceId, before ?? 0],
        );
        await txn.rawDelete(
          'DELETE FROM vault_chats WHERE id = ? AND device_id = ? AND NOT '
          'EXISTS (SELECT 1 FROM vault_messages WHERE chat_id = vault_chats.id)',
          [cid, deviceId],
        );
      }
      if (before == null) return;
      await _upsertTombstone(txn, deviceId, peerHash, before);
      if (uploadDelete) {
        await txn.insert('vault_delete_out', {
          'peer_hash': peerHash,
          'owner_device': deviceId,
          'before_ts': before,
        });
      }
    });
    adb.notify();
  }

  /// The bridge database was recreated (new `state_id`): its vault is empty.
  /// Drops the downloaded histories and the download/upload positions and
  /// bumps the upload generation, so everything is uploaded again. Own B
  /// chats and messages are never touched.
  Future<void> resetVaultForNewBridge() async {
    final gen =
        (int.tryParse(await getSetting(SettingKeys.vaultGen) ?? '') ?? 0) + 1;
    await _db.transaction((txn) async {
      await txn.rawDelete('DELETE FROM vault_pending');
      await txn.rawDelete('DELETE FROM vault_delete_out');
      await txn.rawDelete('DELETE FROM vault_seen');
      await txn.rawDelete('DELETE FROM vault_messages');
      await txn.rawDelete('DELETE FROM vault_chats');
      await BrowserSyncStore.markAllDirty(txn);
      for (final e in {
        SettingKeys.vaultGen: '$gen',
        SettingKeys.vaultLastSeq: '0',
        SettingKeys.vaultCursor: '0',
        SettingKeys.vaultQuotaFull: '0',
      }.entries) {
        await txn.insert('settings', {
          'key': e.key,
          'value': e.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    adb.notify();
  }

  // ----------------------------------------------------------------- accounts

  Future<int> accountId(String identity, {DatabaseExecutor? db}) async {
    final r = await (db ?? _db).query(
      'accounts',
      columns: ['id'],
      where: 'identity = ?',
      whereArgs: [identity],
    );
    return r.first['id']! as int;
  }

  Future<void> setAccountAddress(
    String identity, {
    String? addressHash,
    String? displayName,
  }) async {
    await _db.update(
      'accounts',
      {'address_hash': ?addressHash, 'display_name': ?displayName},
      where: 'identity = ?',
      whereArgs: [identity],
    );
    adb.notify();
  }

  // -------------------------------------------------------------------- chats

  static const _chatSelect = '''
SELECT c.*, a.identity AS identity,
  (SELECT text FROM messages m WHERE m.chat_id = c.id
     ORDER BY m.ts DESC, m.id DESC LIMIT 1) AS last_text,
  (SELECT transport FROM messages m WHERE m.chat_id = c.id
     ORDER BY m.ts DESC, m.id DESC LIMIT 1) AS last_transport
FROM chats c JOIN accounts a ON a.id = c.account_id''';

  /// Chats, newest first; [accountIdentity] `A`/`B` filters, null = all.
  Future<List<ChatRow>> chats({String? accountIdentity}) async {
    final rows = await _db.rawQuery(
      '$_chatSelect ${accountIdentity == null ? '' : 'WHERE a.identity = ?'} '
      'ORDER BY COALESCE(c.last_ts, 0) DESC, c.id DESC',
      accountIdentity == null ? null : [accountIdentity],
    );
    return rows.map(ChatRow.fromMap).toList();
  }

  Future<ChatRow?> chat(int id) async {
    if (isRemoteId(id)) return remoteChat(id);
    final rows = await _db.rawQuery('$_chatSelect WHERE c.id = ?', [id]);
    return rows.isEmpty ? null : ChatRow.fromMap(rows.first);
  }

  /// Id of the existing LXMF chat with [peerHash] under [identity], or null.
  /// Never creates anything (opening a conversation must not store a row).
  Future<int?> findChatId(String identity, String peerHash) async {
    final acc = await accountId(identity);
    final ex = await _db.query(
      'chats',
      columns: ['id'],
      where: "account_id = ? AND kind = 'lxmf' AND peer_hash = ?",
      whereArgs: [acc, peerHash],
    );
    return ex.isEmpty ? null : ex.first['id']! as int;
  }

  /// Finds or creates the LXMF chat with [peerHash] under [identity].
  ///
  /// Only for paths that store a message right away (incoming messages, the
  /// bridge sync). A conversation opened by the user is a draft instead, see
  /// [insertOutgoing] with `chatId: null`.
  Future<int> findOrCreateChat(
    String identity,
    String peerHash, {
    String? title,
    DatabaseExecutor? db,
    bool notify = true,
  }) async {
    final exec = db ?? _db;
    final acc = await accountId(identity, db: exec);
    final ex = await exec.query(
      'chats',
      where: "account_id = ? AND kind = 'lxmf' AND peer_hash = ?",
      whereArgs: [acc, peerHash],
    );
    if (ex.isNotEmpty) {
      final id = ex.first['id']! as int;
      if (title != null &&
          title.isNotEmpty &&
          (ex.first['title'] as String?)?.isNotEmpty != true) {
        await exec.update(
          'chats',
          {'title': title},
          where: 'id = ?',
          whereArgs: [id],
        );
        if (notify) adb.notify();
      }
      return id;
    }
    final id = await exec.insert('chats', {
      'account_id': acc,
      'kind': 'lxmf',
      'peer_hash': peerHash,
      'title': title,
    });
    if (notify) adb.notify();
    return id;
  }

  Future<void> renameChat(int id, String title) async {
    await _db.update(
      'chats',
      {'title': title},
      where: 'id = ?',
      whereArgs: [id],
    );
    adb.notify();
  }

  Future<void> markRead(int chatId) async {
    await _db.update(
      'chats',
      {'unread': 0},
      where: 'id = ?',
      whereArgs: [chatId],
    );
    adb.notify();
  }

  // ------------------------------------------------- remote (vault) histories

  static const _remoteChatSelect = '''
SELECT c.*, COALESCE(NULLIF(d.name, ''), l.name) AS device_name,
  (SELECT text FROM vault_messages m WHERE m.chat_id = c.id
     ORDER BY m.ts DESC, m.id DESC LIMIT 1) AS last_text
FROM vault_chats c LEFT JOIN bridge_devices d ON d.device_id = c.device_id
LEFT JOIN group_legacy_devices l ON l.device_id = c.device_id''';

  ChatRow _remoteChatRow(Map<String, Object?> m) => ChatRow(
    id: -(m['id']! as int),
    accountIdentity: 'B',
    kind: 'lxmf',
    peerHash: m['peer_hash'] as String?,
    title: m['peer_name'] as String?,
    lastTs: m['last_ts'] as int?,
    unread: 0,
    lastText: m['last_text'] as String?,
    remoteDeviceId: m['device_id']! as String,
    remoteDeviceName: (m['device_name'] as String?)?.isNotEmpty == true
        ? m['device_name']! as String
        : shortHash(m['device_id']! as String),
  );

  /// Histories synced from the user's other devices, newest first.
  Future<List<ChatRow>> remoteChats() async {
    final rows = await _db.rawQuery(
      '$_remoteChatSelect ORDER BY COALESCE(c.last_ts, 0) DESC, c.id DESC',
    );
    return rows.map(_remoteChatRow).toList();
  }

  Future<ChatRow?> remoteChat(int id) async {
    final rows = await _db.rawQuery('$_remoteChatSelect WHERE c.id = ?', [-id]);
    return rows.isEmpty ? null : _remoteChatRow(rows.first);
  }

  MessageRow _remoteMessage(Map<String, Object?> m) {
    const statuses = {
      MsgStatus.queued,
      MsgStatus.sending,
      MsgStatus.sent,
      MsgStatus.delivered,
      MsgStatus.failed,
      MsgStatus.received,
      MsgStatus.cancelled,
    };
    final st = m['status']! as String;
    final tr = m['transport'] as String?;
    return MessageRow(
      id: -(m['id']! as int),
      chatId: -(m['chat_id']! as int),
      direction: m['direction']! as String,
      lxmfHash: m['lxmf_hash'] as String?,
      text: m['text']! as String,
      ts: m['ts']! as int,
      senderIdentity: 'B',
      route: m['route'] as String?,
      transport: (tr == 'tcp' || tr == 'lora') ? tr! : 'none',
      status: statuses.contains(st) ? st : MsgStatus.sent,
      error: m['error'] as String?,
      signatureValid: null,
      originDevice: m['device_id'] as String?,
    );
  }

  Future<List<MessageRow>> remoteMessages(int chatId) async {
    final r = await _db.query(
      'vault_messages',
      where: 'chat_id = ?',
      whereArgs: [-chatId],
      orderBy: 'ts ASC, id ASC',
    );
    return r.map(_remoteMessage).toList();
  }

  // ----------------------------------------------------------------- messages

  Future<List<MessageRow>> messages(int chatId) async {
    if (isRemoteId(chatId)) return remoteMessages(chatId);
    final r = await _db.query(
      'messages',
      where: 'chat_id = ?',
      whereArgs: [chatId],
      orderBy: 'ts ASC, id ASC',
    );
    return r.map(MessageRow.fromMap).toList();
  }

  Future<MessageRow?> message(int id) async {
    if (isRemoteId(id)) {
      final r = await _db.query(
        'vault_messages',
        where: 'id = ?',
        whereArgs: [-id],
      );
      return r.isEmpty ? null : _remoteMessage(r.first);
    }
    final r = await _db.query('messages', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : MessageRow.fromMap(r.first);
  }

  Future<String?> messageTextByHash(int chatId, String hash) async {
    final rows = await _db.query(
      'messages',
      columns: ['text'],
      where: 'chat_id = ? AND lxmf_hash = ?',
      whereArgs: [chatId, hash],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['text'] as String?;
  }

  Future<bool> hasMessageHash(String identity, String lxmfHash) async {
    final r = await _db.rawQuery(
      'SELECT 1 FROM messages m JOIN accounts a ON a.id = m.account_id '
      'WHERE a.identity = ? AND m.lxmf_hash = ? LIMIT 1',
      [identity, lxmfHash],
    );
    return r.isNotEmpty;
  }

  static final _messageHash = RegExp(r'^(?:[a-f0-9]{32}|[a-f0-9]{64})$');

  Future<bool> isMessageDeleted(
    String identity,
    String hash, {
    DatabaseExecutor? db,
  }) async => (await (db ?? _db).query(
    'deleted_messages',
    where: 'identity = ? AND hash = ?',
    whereArgs: [identity, hash],
    limit: 1,
  )).isNotEmpty;

  /// Remove the selected local message and remember any stable wire key.
  Future<List<String>> deleteMessage(int id) async {
    final keys = await _db.transaction((txn) async {
      final rows = await txn.query(
        'messages',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (rows.isEmpty) return <String>[];
      final row = MessageRow.fromMap(rows.single);
      final keys = [?row.lxmfHash];
      if (row.cmdId case final cmd?) keys.add('cmd:$cmd');
      for (final key in keys) {
        await _rememberMessageDeletion(txn, row.senderIdentity, key);
      }
      await _deleteMessageRow(txn, row);
      return keys;
    });
    adb.notify();
    return keys;
  }

  Future<void> applyMessageDeletion(String identity, String hash) async {
    if (!const {'A', 'B'}.contains(identity) ||
        !(_messageHash.hasMatch(hash) ||
            (identity == 'A' &&
                RegExp(r'^cmd:[a-zA-Z0-9_-]{8,64}$').hasMatch(hash)))) {
      return;
    }
    await _db.transaction((txn) async {
      await _rememberMessageDeletion(txn, identity, hash);
      final command = hash.startsWith('cmd:');
      final rows = await txn.query(
        'messages',
        where:
            'sender_identity = ? AND ${command ? 'cmd_id' : 'lxmf_hash'} = ?',
        whereArgs: [identity, command ? hash.substring(4) : hash],
      );
      for (final data in rows) {
        await _deleteMessageRow(txn, MessageRow.fromMap(data));
      }
    });
    adb.notify();
  }

  Future<void> _rememberMessageDeletion(
    DatabaseExecutor txn,
    String identity,
    String hash,
  ) async {
    await txn.insert('deleted_messages', {
      'identity': identity,
      'hash': hash,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    if (identity == 'B') {
      await txn.delete(
        'message_reactions',
        where: 'target = ?',
        whereArgs: [hash],
      );
      await txn.delete(
        'reaction_outbox',
        where: 'target = ?',
        whereArgs: [hash],
      );
      await txn.delete(
        'vault_messages',
        where: 'lxmf_hash = ?',
        whereArgs: [hash],
      );
    } else {
      await txn.delete(
        'bridge_reactions',
        where: 'target = ?',
        whereArgs: [hash],
      );
    }
  }

  Future<void> _deleteMessageRow(DatabaseExecutor txn, MessageRow row) async {
    for (final table in ['delivery_log', 'outbox', 'vault_upload']) {
      await txn.delete(table, where: 'message_id = ?', whereArgs: [row.id]);
    }
    await txn.delete('messages', where: 'id = ?', whereArgs: [row.id]);
    await txn.rawUpdate(
      'UPDATE chats SET last_ts = (SELECT MAX(ts) FROM messages WHERE chat_id = ?), '
      'unread = MIN(unread, (SELECT COUNT(*) FROM messages '
      "WHERE chat_id = ? AND direction = 'in')) WHERE id = ?",
      [row.chatId, row.chatId, row.chatId],
    );
  }

  Future<Map<String, List<MessageReaction>>> chatReactions(
    String peer, {
    String identity = 'B',
  }) async {
    final rows = identity == 'A'
        ? await _db.rawQuery(
            'SELECT target, emoji, outgoing, MIN(pending) AS pending FROM bridge_reactions '
            'WHERE peer = ? GROUP BY target, emoji, outgoing ORDER BY MIN(rowid)',
            [peer],
          )
        : await _db.query(
            'message_reactions',
            where: 'peer = ? AND removed = 0',
            whereArgs: [peer],
            orderBy: 'ts, event',
          );
    final byMessage = <String, List<MessageReaction>>{};
    for (final row in rows) {
      (byMessage[row['target']! as String] ??= []).add((
        emoji: row['emoji']! as String,
        mine: row['outgoing'] == 1,
        pending: row['pending'] == 1,
      ));
    }
    return byMessage;
  }

  Future<void> cacheBridgeReaction({
    required String peer,
    required String target,
    required String emoji,
    required String event,
    required bool outgoing,
    required bool pending,
  }) async {
    if (peer.length != 32 ||
        !_messageHash.hasMatch(peer) ||
        target.length != 64 ||
        !_messageHash.hasMatch(target) ||
        event.length != 64 ||
        !_messageHash.hasMatch(event) ||
        emoji.trim().isEmpty ||
        utf8.encode(emoji).length > 64) {
      return;
    }
    await _db.transaction((txn) async {
      if (await isMessageDeleted('A', target, db: txn)) return;
      await txn.rawInsert(
        'INSERT INTO bridge_reactions(event,peer,target,emoji,outgoing,pending) '
        'VALUES (?,?,?,?,?,?) ON CONFLICT(event) DO UPDATE SET '
        'pending=MIN(bridge_reactions.pending,excluded.pending)',
        [event, peer, target, emoji, outgoing ? 1 : 0, pending ? 1 : 0],
      );
      // Older bridges returned reactions as empty chat messages.
      final carriers = await txn.query(
        'messages',
        where: "sender_identity = 'A' AND lxmf_hash = ? AND text = ''",
        whereArgs: [event],
      );
      for (final carrier in carriers) {
        await _deleteMessageRow(txn, MessageRow.fromMap(carrier));
      }
    });
    adb.notify();
  }

  Future<bool> finishBridgeReaction(String event) async {
    final count = await _db.update(
      'bridge_reactions',
      {'pending': 0},
      where: 'event = ?',
      whereArgs: [event],
    );
    if (count != 0) adb.notify();
    return count != 0;
  }

  Future<bool> applyReaction(
    Map<Object?, Object?> data, {
    bool pending = false,
  }) async {
    final peer = data['peer'];
    final target = data['target'];
    final emoji = data['emoji'];
    final event = data['event'];
    final ts = data['ts'];
    if (peer is! String ||
        peer.length != 32 ||
        !_messageHash.hasMatch(peer) ||
        target is! String ||
        target.length != 64 ||
        !_messageHash.hasMatch(target) ||
        event is! String ||
        event.length != 64 ||
        !_messageHash.hasMatch(event) ||
        emoji is! String ||
        emoji.trim().isEmpty ||
        utf8.encode(emoji).length > 64 ||
        ts is! int) {
      return false;
    }
    final changed = await _db.transaction((txn) async {
      if (await isMessageDeleted('B', target, db: txn)) return false;
      final count = await txn.rawUpdate(
        'INSERT INTO message_reactions(peer,target,emoji,outgoing,removed,ts,event,pending) '
        'VALUES (?,?,?,?,?,?,?,?) ON CONFLICT(peer,target,emoji,outgoing) DO UPDATE SET '
        'removed=excluded.removed, ts=excluded.ts, event=excluded.event, pending=excluded.pending '
        'WHERE excluded.ts > message_reactions.ts OR '
        '(excluded.ts = message_reactions.ts AND excluded.event > message_reactions.event)',
        [
          peer,
          target,
          emoji,
          data['outgoing'] == true ? 1 : 0,
          data['removed'] == true ? 1 : 0,
          ts,
          event,
          pending ? 1 : 0,
        ],
      );
      return count != 0;
    });
    if (changed) adb.notify();
    return changed;
  }

  Future<void> reactionDelivered(String hash) async {
    final count = await _db.update(
      'message_reactions',
      {'pending': 0},
      where: 'event = ? AND pending = 1',
      whereArgs: [hash],
    );
    if (count != 0) adb.notify();
  }

  // ------------------------------------------------------- device group sync

  /// Tombstone device id of chats deleted through the group sync.
  static const groupTombstoneId = 'group';

  /// Cut-off (ms) of a group-wide chat deletion for [peerHash], or null.
  Future<int?> groupTombstone(String peerHash, {DatabaseExecutor? db}) async {
    final t = await (db ?? _db).query(
      'vault_tombstones',
      columns: ['before_ts'],
      where: 'device_id = ? AND peer_hash = ?',
      whereArgs: [groupTombstoneId, peerHash],
    );
    return t.isEmpty ? null : t.first['before_ts']! as int;
  }

  /// Applies a `messages` sync record of another device of the group (an
  /// inbound message it forwarded, a message it sent, or a later state of
  /// one). Upserts by LXMF hash: a message that is already here is not
  /// stored twice; a delivery state only moves forward. Returns true if a
  /// row was inserted or changed.
  ///
  /// With [history] (history backfill of a new device) an incoming message
  /// neither raises the unread counter nor notifies: it is old.
  Future<bool> applySyncedMessage(
    Map<Object?, Object?> d, {
    String? origin,
    bool history = false,
    bool notify = true,
    DatabaseExecutor? db,
  }) async {
    if (db == null) {
      final changed = await _db.transaction(
        (txn) => applySyncedMessage(
          d,
          origin: origin,
          history: history,
          notify: false,
          db: txn,
        ),
      );
      if (changed && notify) {
        adb.notify();
        if (!history && d['incoming'] == true) {
          final chatId = await findChatId('B', d['peer']! as String);
          if (chatId != null &&
              !await isMessageDeleted('B', d['hash']! as String)) {
            await announceIncoming(
              identity: 'B',
              chatId: chatId,
              hash: d['hash']! as String,
              text: d['text']! as String,
              ts: DateTime.fromMillisecondsSinceEpoch(
                d['ts'] is num
                    ? (d['ts']! as num).toInt()
                    : DateTime.now().millisecondsSinceEpoch,
              ),
            );
          }
        }
      }
      return changed;
    }
    final exec = db;
    final hash = d['hash'];
    final peer = d['peer'];
    final text = d['text'];
    final incoming = d['incoming'] == true;
    if (hash is! String ||
        (hash.length != 32 && hash.length != 64) ||
        peer is! String ||
        (peer.length != 32 && peer.length != 64) ||
        text is! String) {
      return false;
    }
    final tsMs = d['ts'] is num
        ? (d['ts']! as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    if (await isMessageDeleted('B', hash, db: exec)) return false;
    final cut = await groupTombstone(peer, db: exec);
    if (cut != null && tsMs <= cut) return false;
    final state = d['state'] is String ? d['state']! as String : null;
    // how the sending device delivered it (a sibling relaying over LoRa)
    final transport = const {'tcp', 'lora'}.contains(d['transport'])
        ? d['transport']! as String
        : null;
    const rank = {
      MsgStatus.failed: 0,
      MsgStatus.queued: 1,
      MsgStatus.sending: 2,
      MsgStatus.sent: 3,
      MsgStatus.delivered: 4,
    };
    final existing = await exec.rawQuery(
      'SELECT m.id, m.status FROM messages m JOIN accounts a ON a.id = '
      "m.account_id WHERE a.identity = 'B' AND m.lxmf_hash = ? LIMIT 1",
      [hash],
    );
    if (existing.isNotEmpty) {
      // A message stored before its attachments were known (an older
      // device's record, a relay copy) gets them from a later record.
      final added = await _addMissingAttachments(
        exec,
        existing.first['id']! as int,
        d['att'],
        origin,
      );
      final cur = existing.first['status']! as String;
      if (!incoming &&
          state != null &&
          (rank[state] ?? -1) > (rank[cur] ?? -1)) {
        await exec.update(
          'messages',
          {'status': state, 'transport': ?transport},
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
        if (notify) adb.notify();
        return true;
      }
      return added;
    }
    final chatId = await findOrCreateChat(
      'B',
      peer,
      title: d['peer_name'] is String ? d['peer_name']! as String : null,
      db: exec,
      notify: notify,
    );
    final acc = await accountId('B', db: exec);
    const routes = {'direct', 'opportunistic', 'propagated'};
    final route = routes.contains(d['route']) ? d['route']! as String : null;
    final id = await exec.insert('messages', {
      'account_id': acc,
      'chat_id': chatId,
      'direction': incoming ? 'in' : 'out',
      'lxmf_hash': hash,
      'text': text,
      'title': d['title'] is String ? d['title'] : null,
      'ts': tsMs,
      'sender_identity': 'B',
      'route': route,
      'transport': transport ?? 'none',
      'status': incoming
          ? MsgStatus.received
          : (rank.containsKey(state) && state != MsgStatus.queued
                ? state!
                : MsgStatus.sent),
      'signature_valid': incoming ? 1 : null,
    });
    await _addMissingAttachments(exec, id, d['att'], origin);
    await exec.rawUpdate(
      'UPDATE chats SET last_ts = MAX(COALESCE(last_ts, 0), ?)'
      '${incoming && !history ? ', unread = unread + 1' : ''} WHERE id = ?',
      [tsMs, chatId],
    );
    await addLog(
      id,
      incoming ? 'synced_in' : 'synced_out',
      db: exec,
      notify: notify,
    );
    if (notify) adb.notify();
    return true;
  }

  /// History backfill: the unread counter of the chat with [peerHash] as the
  /// other devices have it (only raised, never lowered).
  Future<void> applySyncedUnread(String peerHash, int unread) async {
    await _db.rawUpdate(
      'UPDATE chats SET unread = MAX(unread, ?) WHERE kind = ? AND peer_hash = ? '
      "AND account_id = (SELECT id FROM accounts WHERE identity = 'B')",
      [unread, 'lxmf', peerHash],
    );
    adb.notify();
  }

  /// A group-wide `delete_chat`: removes the messages of the chat with
  /// [peerHash] up to [beforeTsMs] and remembers the cut-off so a late
  /// `messages` record cannot bring them back.
  Future<bool> applySyncedDelete(String peerHash, int beforeTsMs) =>
      deleteOwnChatBefore(groupTombstoneId, peerHash, beforeTsMs);

  Future<List<MessageAttachment>> messageAttachments(int messageId) async {
    final rows = await _db.query(
      'message_attachments',
      where: 'message_id = ?',
      whereArgs: [messageId],
      orderBy: 'position',
    );
    return [for (final row in rows) _attachment(row)];
  }

  static MessageAttachment _attachment(Map<String, Object?> row) {
    final kind = AttachmentKind.values.byName(row['kind']! as String);
    final source = row['source'] as String?;
    final bytes = row['bytes']! as Uint8List;
    return source != null
        ? MessageAttachment.remote(
            name: row['name']! as String,
            kind: kind,
            size: (row['size'] as int?) ?? 0,
            source: source,
          )
        : MessageAttachment(
            name: row['name']! as String,
            bytes: bytes,
            kind: kind,
          );
  }

  /// Fires the id of a message whose attachment bytes were just fetched from
  /// a sibling (the chat shows the file instead of its placeholder).
  /// The newest message in [chatId] ([outgoing] or received) that carries
  /// a location, sent after [since]: the bubble a live location updates.
  Future<int?> liveLocationMessage(
    int chatId, {
    required bool outgoing,
    required DateTime since,
  }) async {
    final r = await _db.rawQuery(
      'SELECT m.id FROM messages m JOIN message_attachments a '
      'ON a.message_id = m.id '
      "WHERE m.chat_id = ? AND m.direction = ? AND a.kind = 'location' "
      'AND m.ts >= ? ORDER BY m.ts DESC, m.id DESC LIMIT 1',
      [chatId, outgoing ? 'out' : 'in', since.millisecondsSinceEpoch],
    );
    return r.isEmpty ? null : r.first['id']! as int;
  }

  /// A live location moved: the location of [messageId] becomes [bytes]
  /// (packed telemetry) and its bubble redraws.
  Future<void> replaceLocation(int messageId, Uint8List bytes) async {
    final n = await _db.update(
      'message_attachments',
      {'bytes': bytes},
      where: "message_id = ? AND kind = 'location'",
      whereArgs: [messageId],
    );
    if (n == 0) return;
    _attachmentsFetched.add(messageId);
    adb.notify();
  }

  Stream<int> get attachmentsFetched => _attachmentsFetched.stream;
  final _attachmentsFetched = StreamController<int>.broadcast();

  /// The attachments of the message with LXMF [hash] (account B) and the
  /// SHA-256 of each (by position), for a `messages` record or a backfill.
  Future<({List<MessageAttachment> files, Map<int, String> digests})>
  syncAttachments(String hash) async {
    final rows = await _db.rawQuery(
      'SELECT t.* FROM message_attachments t JOIN messages m ON m.id = '
      't.message_id JOIN accounts a ON a.id = m.account_id '
      "WHERE a.identity = 'B' AND m.lxmf_hash = ? ORDER BY t.position",
      [hash],
    );
    return (
      files: [for (final r in rows) _attachment(r)],
      digests: {
        for (final r in rows)
          if (r['sha256'] is String)
            r['position']! as int: r['sha256']! as String,
      },
    );
  }

  Future<Map<String, Object?>?> _attachmentRow(
    String hash,
    int position,
  ) async {
    final rows = await _db.rawQuery(
      'SELECT t.message_id, t.source, t.sha256, t.size, t.bytes '
      'FROM message_attachments t JOIN messages m ON m.id = t.message_id '
      "JOIN accounts a ON a.id = m.account_id WHERE a.identity = 'B' AND "
      'm.lxmf_hash = ? AND t.position = ? LIMIT 1',
      [hash, position],
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// The bytes of attachment [position] of message [hash], when this device
  /// has them.
  Future<ServedAttachment?> attachmentBytes(String hash, int position) async {
    final r = await _attachmentRow(hash, position);
    if (r == null || r['source'] != null) return null;
    final bytes = r['bytes']! as Uint8List;
    return (
      bytes: bytes,
      digest: (r['sha256'] as String?) ?? attachmentDigest(bytes),
    );
  }

  /// The device expected to hold attachment [position] of message [hash];
  /// null when it is here already or unknown.
  Future<String?> attachmentSource(String hash, int position) async =>
      (await _attachmentRow(hash, position))?['source'] as String?;

  /// Stores the fetched bytes of a remote attachment when they match its
  /// size and digest.
  Future<bool> storeAttachmentBytes(
    String hash,
    int position,
    Uint8List bytes,
  ) async {
    final r = await _attachmentRow(hash, position);
    if (r == null || r['source'] == null) return false;
    if (bytes.length != r['size'] || attachmentDigest(bytes) != r['sha256']) {
      return false;
    }
    final messageId = r['message_id']! as int;
    await _db.update(
      'message_attachments',
      {'bytes': bytes, 'source': null},
      where: 'message_id = ? AND position = ? AND source IS NOT NULL',
      whereArgs: [messageId, position],
    );
    _attachmentsFetched.add(messageId);
    return true;
  }

  /// Attachments whose bytes are on a sibling, newest messages first.
  Future<List<({String hash, int position, String source})>> remoteAttachments({
    int limit = 50,
  }) async {
    final rows = await _db.rawQuery(
      'SELECT m.lxmf_hash, t.position, t.source FROM message_attachments t '
      'JOIN messages m ON m.id = t.message_id '
      'WHERE t.source IS NOT NULL AND m.lxmf_hash IS NOT NULL '
      'ORDER BY m.ts DESC, t.position LIMIT ?',
      [limit],
    );
    return [
      for (final r in rows)
        (
          hash: r['lxmf_hash']! as String,
          position: r['position']! as int,
          source: r['source']! as String,
        ),
    ];
  }

  /// Stores [files] for a message that has none yet (attachments fetched
  /// after the message, e.g. through the bridge). False when it already has
  /// attachments or no longer exists.
  Future<bool> addMessageAttachments(
    int messageId,
    List<MessageAttachment> files,
  ) async {
    final added = await _db.transaction((txn) async {
      final exists = await txn.query(
        'messages',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [messageId],
      );
      final has = await txn.query(
        'message_attachments',
        columns: ['message_id'],
        where: 'message_id = ?',
        whereArgs: [messageId],
        limit: 1,
      );
      if (exists.isEmpty || has.isNotEmpty) return false;
      await _insertAttachments(txn, messageId, files);
      return true;
    });
    if (added) {
      adb.notify();
      _attachmentsFetched.add(messageId);
    }
    return added;
  }

  /// Stores the attachments of a synced message ([att], the record's
  /// descriptors) unless the message has some already.
  Future<bool> _addMissingAttachments(
    DatabaseExecutor exec,
    int messageId,
    Object? att,
    String? origin,
  ) async {
    final list = readAttachmentDescriptors(att, fallbackSource: origin);
    if (list.isEmpty) return false;
    final has = Sqflite.firstIntValue(
      await exec.rawQuery(
        'SELECT COUNT(*) FROM message_attachments WHERE message_id = ?',
        [messageId],
      ),
    );
    if ((has ?? 0) > 0) return false;
    await _insertAttachments(
      exec,
      messageId,
      [for (final a in list) a.file],
      digests: {for (final (i, a) in list.indexed) i: a.digest},
    );
    return true;
  }

  Future<void> _insertAttachments(
    DatabaseExecutor txn,
    int messageId,
    List<MessageAttachment> files, {
    Map<int, String> digests = const {},
  }) async {
    for (final (position, file) in files.indexed) {
      await txn.insert('message_attachments', {
        'message_id': messageId,
        'position': position,
        'name': file.name,
        'kind': file.kind.name,
        'bytes': file.bytes,
        'size': file.size,
        'sha256':
            digests[position] ??
            (file.isRemote ? null : attachmentDigest(file.bytes)),
        'source': file.source,
      });
    }
  }

  Future<int> insertIncoming({
    required String identity,
    required int chatId,
    required String lxmfHash,
    required String text,
    String? title,
    required DateTime ts,
    required String route,
    required String transport,
    required bool signatureValid,
    List<MessageAttachment> attachments = const [],
  }) async {
    final id = await _db.transaction((txn) async {
      if (await isMessageDeleted(identity, lxmfHash, db: txn)) return -1;
      final acc = await accountId(identity, db: txn);
      final id = await txn.insert('messages', {
        'account_id': acc,
        'chat_id': chatId,
        'direction': 'in',
        'lxmf_hash': lxmfHash,
        'text': text,
        'title': title,
        'ts': ts.millisecondsSinceEpoch,
        'sender_identity': identity,
        'route': route,
        'transport': transport,
        'status': MsgStatus.received,
        'signature_valid': signatureValid ? 1 : 0,
      });
      await _insertAttachments(txn, id, attachments);
      await txn.rawUpdate(
        'UPDATE chats SET last_ts = ?, unread = unread + 1 WHERE id = ?',
        [ts.millisecondsSinceEpoch, chatId],
      );
      await addLog(id, 'received', detail: route, db: txn, notify: false);
      return id;
    });
    if (id < 0) return id;
    adb.notify();
    await announceIncoming(
      identity: identity,
      chatId: chatId,
      hash: lxmfHash,
      text: text,
      ts: ts,
    );
    return id;
  }

  /// Queues an outgoing message: the `messages` row and the `outbox` row with
  /// the frozen sender identity and route, in one transaction.
  /// With [chatId] null the chat row is created (or found) in the same
  /// transaction as the message and the outbox row: the first send of a draft
  /// conversation. [newChatTitle] names that new chat.
  Future<({int messageId, int outboxId, int chatId})> insertOutgoing({
    int? chatId,
    String? newChatTitle,
    required String identity,
    required String destinationHash,
    required String text,
    String? title,
    required String route,
    required String transport,
    String? cmdId,
    String? originDevice,
    List<MessageAttachment> attachments = const [],
  }) async {
    final acc = await accountId(identity);
    final now = DateTime.now().millisecondsSinceEpoch;
    late int mid;
    late int oid;
    late int cid;
    await _db.transaction((t) async {
      var existing = chatId;
      if (existing == null) {
        final ex = await t.query(
          'chats',
          columns: ['id'],
          where: "account_id = ? AND kind = 'lxmf' AND peer_hash = ?",
          whereArgs: [acc, destinationHash],
        );
        existing = ex.isNotEmpty
            ? ex.first['id']! as int
            : await t.insert('chats', {
                'account_id': acc,
                'kind': 'lxmf',
                'peer_hash': destinationHash,
                'title': newChatTitle,
              });
      }
      cid = existing;
      mid = await t.insert('messages', {
        'account_id': acc,
        'chat_id': cid,
        'direction': 'out',
        'text': text,
        'title': title,
        'ts': now,
        'sender_identity': identity,
        'route': route,
        'transport': transport,
        'status': MsgStatus.queued,
        'cmd_id': cmdId,
        'origin_device': originDevice,
      });
      await _insertAttachments(t, mid, attachments);
      oid = await t.insert('outbox', {
        'message_id': mid,
        'account_id': acc,
        'chat_id': cid,
        'sender_identity': identity,
        'route': route,
        'destination_hash': destinationHash,
        'cmd_id': cmdId,
        'created_ts': now,
      });
      await t.update(
        'chats',
        {'last_ts': now},
        where: 'id = ?',
        whereArgs: [cid],
      );
      await t.insert('delivery_log', {
        'message_id': mid,
        'stage': 'queued',
        'ts': now,
        'detail': route,
      });
    });
    adb.notify();
    return (messageId: mid, outboxId: oid, chatId: cid);
  }

  Future<void> updateMessage(
    int id, {
    String? lxmfHash,
    String? status,
    String? route,
    String? transport,
    String? error,
    String? originDevice,
    int? bridgeId,
  }) async {
    final v = <String, Object?>{
      'lxmf_hash': ?lxmfHash,
      'status': ?status,
      'route': ?route,
      'transport': ?transport,
      'error': ?error,
      'origin_device': ?originDevice,
      'bridge_id': ?bridgeId,
    };
    if (v.isEmpty) return;
    await _db.update('messages', v, where: 'id = ?', whereArgs: [id]);
    adb.notify();
  }

  Future<void> addLog(
    int messageId,
    String stage, {
    String? detail,
    DateTime? at,
    DatabaseExecutor? db,
    bool notify = true,
  }) async {
    await (db ?? _db).insert('delivery_log', {
      'message_id': messageId,
      'stage': stage,
      'ts': (at ?? DateTime.now()).millisecondsSinceEpoch,
      'detail': detail,
    });
    if (notify) adb.notify();
  }

  Future<List<LogRow>> log(int messageId) async {
    final r = await _db.query(
      'delivery_log',
      where: 'message_id = ?',
      whereArgs: [messageId],
      orderBy: 'ts ASC, id ASC',
    );
    return [
      for (final m in r)
        LogRow(m['stage']! as String, m['ts']! as int, m['detail'] as String?),
    ];
  }

  // ------------------------------------------------------------------- outbox

  Future<({int messageId, String sender, String route})?> outbox(int id) async {
    final r = await _db.query('outbox', where: 'id = ?', whereArgs: [id]);
    if (r.isEmpty) return null;
    return (
      messageId: r.first['message_id']! as int,
      sender: r.first['sender_identity']! as String,
      route: r.first['route']! as String,
    );
  }

  Future<void> outboxSave({
    required int id,
    required String lxmfHash,
    required Uint8List packed,
    required int attempts,
    required int state,
  }) async {
    await _db.update(
      'outbox',
      {
        'lxmf_hash': lxmfHash,
        'packed': packed,
        'attempts': attempts,
        'state': state,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// A message written to paper ([NodeService.writePaperMessage]): stored
  /// as sent, with no route and no outbox row (nothing goes over the
  /// network); its delivery log says "paper".
  Future<int> insertPaperMessage({
    required int chatId,
    required String lxmfHash,
    required String text,
    required DateTime ts,
  }) async {
    final acc = await accountId('B');
    final now = ts.millisecondsSinceEpoch;
    late int mid;
    await _db.transaction((t) async {
      mid = await t.insert('messages', {
        'account_id': acc,
        'chat_id': chatId,
        'direction': 'out',
        'lxmf_hash': lxmfHash,
        'text': text,
        'ts': now,
        'sender_identity': 'B',
        'transport': 'none',
        'status': MsgStatus.sent,
      });
      await t.update(
        'chats',
        {'last_ts': now},
        where: 'id = ?',
        whereArgs: [chatId],
      );
      await t.insert('delivery_log', {
        'message_id': mid,
        'stage': 'paper',
        'ts': now,
      });
    });
    adb.notify();
    return mid;
  }

  Future<void> outboxDone(String lxmfHash) async {
    await _db.update(
      'outbox',
      {'status': 'done', 'packed': null},
      where: 'lxmf_hash = ?',
      whereArgs: [lxmfHash],
    );
  }

  /// Queued rows that have a packed message (resumable after a restart).
  Future<List<Map<String, Object?>>> outboxPending() =>
      _db.query('outbox', where: "status = 'queued' AND packed IS NOT NULL");

  // -------------------------------------------------------------------- peers

  Future<void> upsertPeer(
    String hash, {
    String? displayName,
    double? stampCost,
    int? hops,
  }) async {
    await _db.insert('peers', {
      'hash': hash,
      'display_name': displayName,
      'stamp_cost': stampCost,
      'hops': hops,
      'last_seen': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    adb.notify(DbTopics.onlyPeers);
  }

  /// Writes many announced peers in one transaction (one notification).
  Future<void> upsertPeers(
    List<({String hash, String? displayName, double? stampCost, int? hops})>
    peers,
  ) async {
    if (peers.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction((t) async {
      final b = t.batch();
      for (final p in peers) {
        b.insert('peers', {
          'hash': p.hash,
          'display_name': p.displayName,
          'stamp_cost': p.stampCost,
          'hops': p.hops,
          'last_seen': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await b.commit(noResult: true);
    });
    adb.notify(DbTopics.onlyPeers);
  }

  static PeerRow _peerRow(Map<String, Object?> m) => PeerRow(
    m['hash']! as String,
    m['display_name'] as String?,
    m['last_seen']! as int,
    m['hops'] as int?,
  );

  /// Peers heard most recently first. A busy network announces thousands
  /// of them: screens ask for a [limit].
  Future<List<PeerRow>> peers({int? limit}) async {
    final r = await _db.query('peers', orderBy: 'last_seen DESC', limit: limit);
    return [for (final m in r) _peerRow(m)];
  }

  /// Number of announced peers heard so far (Settings -> Network).
  Future<int> peerCount() async {
    final r = await _db.rawQuery('SELECT COUNT(*) AS n FROM peers');
    return (r.first['n'] as int?) ?? 0;
  }

  Future<PeerRow?> peer(String hash) async {
    final r = await _db.query(
      'peers',
      where: 'hash = ?',
      whereArgs: [hash],
      limit: 1,
    );
    return r.isEmpty ? null : _peerRow(r.first);
  }
}
