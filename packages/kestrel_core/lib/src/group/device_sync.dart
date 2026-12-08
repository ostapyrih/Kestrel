import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
import '../vault_crypto.dart';
import 'group_models.dart';
import 'group_state.dart';

/// Version of the device sync protocol (docs/device-sync.md).
const int kDeviceSyncVersion = 1;

/// LXMF field keys carrying a sync message (FIELD_CUSTOM_TYPE / DATA).
const int syncFieldType = 0xFB;
const int syncFieldData = 0xFC;
const String syncTypeRecord = 'kestrel.sync.v1';
const String syncTypeGap = 'kestrel.sync.gap.v1';
const String syncTypeHead = 'kestrel.sync.head.v1';
const String syncTypeAck = 'kestrel.sync.ack.v1';

/// Several packed envelopes in one message (answer to a gap request).
const String syncTypeBatch = 'kestrel.sync.batch.v1';

/// Record kinds with built-in handling; the app adds its own (`messages`,
/// `delete_chat`, `browser`, `read`, ...).
abstract final class SyncKind {
  static const devices = 'devices';
  static const name = 'name';
  static const ratchets = 'ratchets';
  static const rekey = 'rekey';

  /// This device leaves the group (no data): the remaining device with the
  /// lowest id removes it and rotates the key.
  static const leave = 'leave';

  /// Targeted to a device being removed, under the key it still has
  /// (`{by}`): it deletes the group data and starts over with a new address.
  static const removed = 'removed';
  static const identity = 'identity';
  static const messages = 'messages';
  static const deleteChat = 'delete_chat';
  static const deleteMessage = 'delete_message';
  static const reaction = 'reaction';
  static const browser = 'browser';
  static const read = 'read';

  /// Targeted: "send this packed message of G for me" to a sibling with a
  /// LoRa radio (`{hash, packed}`), when this device has no path to the peer.
  static const relay = 'relay';
  static const backfillRequest = 'backfill_req';
  static const backfill = 'backfill';

  /// Targeted: "send me the bytes of attachment `pos` of message `hash`"
  /// (`{hash, pos}`), answered by [attachment].
  static const attachmentRequest = 'att_req';

  /// Targeted answer to [attachmentRequest]: `{hash, pos, b}` with the
  /// bytes, or `{hash, pos, gone: true}` when this device does not have them.
  static const attachment = 'att';
}

/// One applied sync record (decrypted, in per-device `seq` order).
class SyncRecord {
  SyncRecord({
    required this.origin,
    required this.seq,
    required this.kind,
    required this.ts,
    required this.data,
  });

  /// Device id (hex) that produced the record.
  final String origin;

  /// Per-origin sequence number; 0 = targeted record outside the sequence.
  final int seq;
  final String kind;
  final double ts;
  final Object? data;
}

/// An additional carrier of the same envelopes (the bridge vault when the
/// MeshChatX add-on is on). Received envelopes are fed to
/// [DeviceSync.ingest]; dedupe is by `(origin, seq)`, so the same record
/// arriving over several transports is applied once.
abstract class SyncTransport {
  /// Hands [envelope] over for delivery ([to] = target device ids, null = all).
  Future<void> send(Map<String, Object?> envelope, {Iterable<String>? to});
}

/// Durable bookkeeping of the sync: own sequence, the last applied sequence
/// per device and the log of own records (answers gap requests).
abstract class SyncStore {
  Future<int> ownSeq();
  Future<void> saveOwnSeq(int seq);
  Future<int> seen(String device);
  Future<void> setSeen(String device, int seq);
  Future<int> acked(String device) async => 0;
  Future<void> setAcked(String device, int seq) async {}
  Future<void> saveRecord(int seq, Uint8List packed);
  Future<Uint8List?> record(int seq);
  Future<void> pruneRecords(int belowSeq);
}

/// [SyncStore] on a [RnsStorage] (JSON files / memory).
class KestrelSyncStore implements SyncStore {
  KestrelSyncStore(this._s, {this.keep = 1000});
  final RnsStorage _s;
  final int keep;

  @override
  Future<int> ownSeq() async =>
      ((await _s.read('sync/own'))?['seq'] as int?) ?? 0;

  @override
  Future<void> saveOwnSeq(int seq) => _s.write('sync/own', {'seq': seq});

  @override
  Future<int> seen(String device) async =>
      ((await _s.read('sync/seen/$device'))?['seq'] as int?) ?? 0;

  @override
  Future<void> setSeen(String device, int seq) =>
      _s.write('sync/seen/$device', {'seq': seq});

  @override
  Future<int> acked(String device) async =>
      ((await _s.read('sync/acked/$device'))?['seq'] as int?) ?? 0;

  @override
  Future<void> setAcked(String device, int seq) =>
      _s.write('sync/acked/$device', {'seq': seq});

  @override
  Future<void> saveRecord(int seq, Uint8List packed) =>
      _s.write('sync/log/$seq', {'r': base64.encode(packed)});

  @override
  Future<Uint8List?> record(int seq) async {
    final r = (await _s.read('sync/log/$seq'))?['r'];
    return r is String ? base64.decode(r) : null;
  }

  @override
  Future<void> pruneRecords(int belowSeq) async {
    final from = belowSeq - 50 > 1 ? belowSeq - 50 : 1;
    for (var i = from; i < belowSeq; i++) {
      await _s.delete('sync/log/$i');
    }
  }
}

/// Sync of the records between the devices of a group, over LXMF between
/// the hidden device keys.
///
///  * Every record is encrypted with `VaultCrypto.encryptBlob` and decrypted
///    only through `VaultCrypto.decryptBlob` (inner `blob_id`, `device_id`,
///    `seq`, `key_epoch` must match the outer envelope).
///  * One LXMF message per sibling device (a propagation node deletes a
///    message after the first download, so each device needs its own copy);
///    the router delivers directly when the sibling is online and falls back
///    to the propagation node otherwise.
///  * Per-origin `seq` continuity: duplicates are ignored, out-of-order
///    records wait, a gap triggers a gap request answered from the origin's
///    log. The same envelope also travels through the bridge vault: feed it to
///    [ingest] and dedupe is by `(origin, seq)`.
class DeviceSync {
  DeviceSync({
    required this.rns,
    required this.router,
    required this.deviceKey,
    required this.state,
    required this.store,
    this.group,
    this.onStateChanged,
    this.onIdentity,
    this.onRecord,
    this.onRemoved,
    this.gapDelay = const Duration(seconds: 3),
    this.headInterval = const Duration(minutes: 5),
    this.onGapSkipped,
    RandomBytes? random,
  }) : _random = random ?? secureRandomBytes;

  final Reticulum rns;

  /// LXMF router of the device key (not the group identity).
  final LxmRouter router;
  final Identity deviceKey;
  final GroupState state;
  final SyncStore store;

  /// The group identity's destination (ratchet records merge into it). Set to
  /// the new destination after an `identity` record switched the router.
  Destination? group;

  /// Called after an `identity` record from a sibling was adopted (it is newer
  /// than the current identity, [state] already carries its generation and was
  /// persisted via [onStateChanged]). The app switches its router/announcer to
  /// the new G here and retires the old one. Not called for the device that
  /// published the change.
  final Future<void> Function(IdentityChange change)? onIdentity;

  /// Called synchronously (awaited before advancing `seen`) for every
  /// in-order record, ensuring SQLite persistence completes before `seen`
  /// advances.
  final Future<void> Function(SyncRecord record)? onRecord;

  /// A sibling removed this device (a `removed` record, [byDevice] = its id).
  /// The app wipes the group data and starts over with a new address.
  final Future<void> Function(String byDevice)? onRemoved;

  /// Called when the gap cap gave up on records `from..to` of a device (they
  /// could not be recovered, e.g. pruned by the sender). The app can pull
  /// the history again so the content is not lost silently (edge case E10).
  final void Function(String device, int from, int to)? onGapSkipped;

  /// Records skipped by the gap cap per origin device (diagnostics).
  final Map<String, int> skippedRecords = {};

  /// A sibling came back online: its gap retries start from zero again, so
  /// attempts made while it was unreachable do not trip the cap (E12).
  void resetGapAttempts(String device) {
    _gapAttempts.remove(device);
    _lastGapAskMs.remove(device);
  }

  /// Called after built-in records changed [state] (persist it).
  final void Function()? onStateChanged;
  final Duration gapDelay;
  final Duration headInterval;
  final RandomBytes _random;

  /// Carriers besides LXMF between the device keys.
  final List<SyncTransport> extraTransports = [];

  String get ownId => toHex(deviceKey.hash);

  final _records = StreamController<SyncRecord>.broadcast();
  StreamSubscription<LxmReceived>? _sub;
  final Map<String, Map<int, SyncRecord>> _pending = {};

  /// Out-of-order records already applied (see [_orderFree]), by origin.
  final Map<String, Set<int>> _preApplied = {};

  /// Kinds whose effect does not depend on the order of records: a message
  /// is an upsert by hash that honours deletion cut-offs, a chat deletion
  /// carries its own cut-off time. They are applied as soon as they arrive,
  /// so one lost record does not hold back the messages behind it.
  static const Set<String> _orderFree = {
    SyncKind.messages,
    SyncKind.deleteChat,
    SyncKind.deleteMessage,
    SyncKind.reaction,
  };
  final Map<String, Timer> _gapTimers = {};
  final Map<String, int> _gapAttempts = {};
  final Map<String, int> _lastGapAskMs = {};

  /// The one queued control message (head, gap request, ack) per sibling and
  /// type: a newer one replaces it, so an offline sibling never piles up a
  /// queue of stale control messages.
  final Map<String, LxmOutbound> _control = {};
  Timer? _headTimer;
  Future<void> _tail = Future.value();
  int _ownSeq = 0;
  bool _started = false;

  /// Applied records of other devices, in order per origin.
  Stream<SyncRecord> get records => _records.stream;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _ownSeq = await store.ownSeq();
    _sub = router.incoming.listen((m) => _enqueue(() => _onMessage(m)));
    if (headInterval > Duration.zero) {
      _headTimer = Timer.periodic(
        headInterval,
        // every device sends its own head, so the periodic one needs no
        // answer (ask) — that only doubled the traffic (E35)
        (_) => _enqueue(() => announceHead()),
      );
    }
    unawaited(_enqueueFuture(() => announceHead(ask: true)));
  }

  Future<void> stop() async {
    _started = false;
    _headTimer?.cancel();
    _headTimer = null;
    await _sub?.cancel();
    for (final t in _gapTimers.values) {
      t.cancel();
    }
    _gapTimers.clear();
    await _records.close();
  }

  void _enqueue(Future<void> Function() f) {
    _tail = _tail.then((_) => f()).catchError((Object _) {});
  }

  Future<void> _enqueueFuture(Future<void> Function() f) {
    final next = _tail.then((_) => f()).catchError((Object _) {});
    _tail = next;
    return next;
  }

  /// Waits for queued inbound handling (tests).
  Future<void> flush() => _tail;

  GroupDevice? _byAddress(List<int> hash) {
    final h = toHex(hash);
    for (final d in state.devices.active) {
      if (toHex(d.lxmfAddress) == h) return d;
    }
    return null;
  }

  /// Makes the siblings known to the router so sending can find them.
  void rememberSiblings() {
    for (final d in state.devices.active) {
      if (d.id == ownId) continue;
      rns.rememberDestination(d.publicKey, 'lxmf', const ['delivery']);
    }
  }

  // ---------------------------------------------------------------- publish

  /// Appends a record to this device's stream and sends it to every sibling
  /// (or only to [to]). Returns the new `seq`.
  Future<int> publish(String kind, Object? data, {Iterable<String>? to}) async {
    _ownSeq += 1;
    final seq = _ownSeq;
    await store.saveOwnSeq(seq);
    final packed = packb({
      'kind': kind,
      'ts': DateTime.now().millisecondsSinceEpoch / 1000,
      'data': data,
    });
    await store.saveRecord(seq, packed);
    if (seq % 100 == 0) await _pruneSafe(seq);
    await _fanOut(seq, packed, state.epoch, to: to);
    return seq;
  }

  Future<void> _pruneSafe(int ownSeq) async {
    var minAck = ownSeq;
    for (final d in state.devices.active) {
      if (d.id == ownId) continue;
      final a = await store.acked(d.id);
      if (a < minAck) minAck = a;
    }
    final safeBelow = (minAck < ownSeq - 200) ? minAck : ownSeq - 200;
    if (safeBelow > 1) await store.pruneRecords(safeBelow);
  }

  /// Highest `seq` confirmed (ACKed) by sibling [deviceId].
  Future<int> ackedSeq(String deviceId) => store.acked(deviceId);

  /// Sends a record that is not part of the sequence (`seq` 0) to specific
  /// devices, encrypted with [epoch] (used to hand out a rotated key).
  /// With [fallback] false it only goes directly, never via the propagation
  /// node (a request or answer that is worthless once the asker is gone).
  Future<void> publishTargeted(
    String kind,
    Object? data,
    Iterable<String> to, {
    int? epoch,
    bool fallback = true,
  }) async {
    final packed = packb({
      'kind': kind,
      'ts': DateTime.now().millisecondsSinceEpoch / 1000,
      'data': data,
    });
    await _fanOut(0, packed, epoch ?? state.epoch, to: to, fallback: fallback);
  }

  /// Returns the LXMF messages handed to the router (one per sibling).
  Future<List<LxmOutbound>> _fanOut(
    int seq,
    Uint8List packed,
    int epoch, {
    Iterable<String>? to,
    bool fallback = true,
  }) async {
    final env = await _envelope(seq, packed, epoch);
    final targets = to?.toSet();
    final out = <LxmOutbound>[];
    final futures = <Future<void>>[
      for (final t in extraTransports)
        t.send(env, to: to).catchError((Object _) {}),
    ];
    for (final d in state.devices.active) {
      if (d.id == ownId) continue;
      if (targets != null && !targets.contains(d.id)) continue;
      futures.add(
        _send(d, env, fallback: fallback).then((o) {
          if (o != null) out.add(o);
        }),
      );
    }
    await Future.wait(futures);
    return out;
  }

  Future<Map<String, Object?>> _envelope(
    int seq,
    Uint8List packed,
    int epoch,
  ) async {
    final rec = unpackb(packed)! as Map;
    final blobId = seq == 0
        ? toHex(_random(16))
        : toHex(truncatedHash(utf8.encode('$ownId:$seq')));
    final key = state.chain[epoch];
    if (key == null) throw StateError('no key for epoch $epoch');
    final ct = await VaultCrypto.encryptBlob(
      groupKey: key,
      blobId: blobId,
      deviceId: ownId,
      seq: seq,
      keyEpoch: epoch,
      kind: rec['kind']! as String,
      ts: (rec['ts']! as num).toDouble(),
      data: rec['data'],
    );
    return {
      'v': kDeviceSyncVersion,
      'blob_id': blobId,
      'device_id': ownId,
      'seq': seq,
      'key_epoch': epoch,
      'ct': ct,
    };
  }

  Future<LxmOutbound?> _send(
    GroupDevice d,
    Map<String, Object?> env, {
    bool fallback = true,
  }) async {
    rns.rememberDestination(d.publicKey, 'lxmf', const ['delivery']);
    if (!rns.transport.hasPath(d.lxmfAddress)) {
      unawaited(rns.requestPath(d.lxmfAddress).catchError((_) {}));
    }
    try {
      return await router.send(
        destinationHash: d.lxmfAddress,
        content: '',
        fields: {
          syncFieldType: syncTypeRecord,
          syncFieldData: packb(env),
        },
        method: LxmfMethod.opportunistic,
        fallback: fallback,
      );
    } on Object {
      // queued messages survive in the router; a failed hand-over is healed
      // by the gap request of the receiver
      return null;
    }
  }

  /// Sends a control message to [d] directly (never via the propagation
  /// node), replacing a still-queued one in the same [slot] (default: the
  /// [type]).
  Future<void> _sendControl(
    GroupDevice d,
    String type,
    Uint8List payload, {
    String? slot,
  }) async {
    rns.rememberDestination(d.publicKey, 'lxmf', const ['delivery']);
    final key = '${d.id}|${slot ?? type}';
    final prev = _control.remove(key);
    if (prev != null && !prev.state.terminal) {
      await router.cancel(prev.hash);
    }
    try {
      _control[key] = await router.send(
        destinationHash: d.lxmfAddress,
        content: '',
        fields: {syncFieldType: type, syncFieldData: payload},
        method: LxmfMethod.opportunistic,
        fallback: false,
      );
    } on Object {
      // best effort: heads and gap requests are repeated
    }
  }

  // ---------------------------------------------------------------- receive

  Future<void> _onMessage(LxmReceived rx) async {
    final m = rx.message;
    if (!m.signatureValidated) return;
    final from = _byAddress(m.sourceHash);
    if (from == null) return; // unknown or removed device
    final type = m.fields[syncFieldType];
    final data = m.fields[syncFieldData];
    if (data is! Uint8List) return;
    if (type == syncTypeRecord) {
      await ingest(data, from: from.id);
    } else if (type == syncTypeGap) {
      await _onGap(from, data);
    } else if (type == syncTypeHead) {
      await _onHead(from, data);
    } else if (type == syncTypeAck) {
      await _onAck(from, data);
    } else if (type == syncTypeBatch) {
      final Object? list;
      try {
        list = unpackb(data);
      } on Object {
        return;
      }
      if (list is! List) return;
      for (final e in list) {
        if (e is Uint8List) await ingest(e, from: from.id);
      }
    }
  }

  /// Applies an envelope received from [from] (any transport: LXMF, bridge
  /// vault). Duplicates are ignored, gaps are requested.
  Future<bool> ingest(Uint8List envelope, {String? from}) async {
    final Object? o;
    try {
      o = unpackb(envelope);
    } on Object {
      return false;
    }
    if (o is! Map) return false;
    final blobId = o['blob_id'];
    final dev = o['device_id'];
    final seq = o['seq'];
    final epoch = o['key_epoch'];
    final ct = o['ct'];
    if (blobId is! String ||
        dev is! String ||
        seq is! int ||
        epoch is! int ||
        ct is! Uint8List ||
        o['v'] != kDeviceSyncVersion) {
      return false;
    }
    if (from != null && from != dev) return false;
    if (dev == ownId || !state.devices.isActive(dev)) return false;
    final VaultBlobPlain plain;
    try {
      plain = await VaultCrypto.decryptBlob(
        ciphertext: ct,
        chain: state.chain,
        blobId: blobId,
        deviceId: dev,
        seq: seq,
        keyEpoch: epoch,
      );
    } on VaultCryptoException {
      return false;
    }
    final rec = SyncRecord(
      origin: dev,
      seq: seq,
      kind: plain.kind,
      ts: plain.ts,
      data: plain.data,
    );
    if (seq == 0) {
      await _apply(rec);
      return true;
    }
    final seen = await store.seen(dev);
    if (seq <= seen) return false; // duplicate
    if (seq > seen + 1) {
      final pend = _pending[dev] ??= {};
      if (pend.containsKey(seq)) return false; // duplicate
      pend[seq] = rec;
      if (_orderFree.contains(rec.kind)) {
        await _apply(rec);
        (_preApplied[dev] ??= {}).add(seq);
      }
      // The sibling is evidently reachable: ask for the gap now (throttled)
      // instead of waiting for the backoff, and never push an armed timer
      // further out.
      final lastAsk = _lastGapAskMs[dev] ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - lastAsk >
          const Duration(seconds: 10).inMilliseconds) {
        _enqueue(() => _requestGap(dev));
      } else if (!(_gapTimers[dev]?.isActive ?? false)) {
        _scheduleGap(dev);
      }
      return true;
    }
    await _applySequenced(rec);
    return true;
  }

  Future<void> _applySequenced(SyncRecord first) async {
    var rec = first;
    var lastSeq = first.seq;
    while (true) {
      if (!(_preApplied[rec.origin]?.remove(rec.seq) ?? false)) {
        await _apply(rec);
      }
      await store.setSeen(rec.origin, rec.seq);
      lastSeq = rec.seq;
      _gapAttempts.remove(rec.origin);
      final next = _pending[rec.origin]?.remove(rec.seq + 1);
      if (next == null) break;
      rec = next;
    }
    if (_pending[rec.origin]?.isEmpty ?? false) {
      _gapTimers.remove(rec.origin)?.cancel();
    }
    await _sendAck(first.origin, lastSeq);
  }

  Future<void> _sendAck(String deviceId, int seq) async {
    final d = state.devices[deviceId];
    if (d == null || d.removed) return;
    await _sendControl(d, syncTypeAck, packb({'seq': seq}));
  }

  Future<void> _onAck(GroupDevice from, Uint8List data) async {
    final o = unpackb(data);
    if (o is! Map || o['seq'] is! int) return;
    final ack = o['seq']! as int;
    final prev = await store.acked(from.id);
    if (ack > prev) {
      await store.setAcked(from.id, ack);
    }
  }

  void _scheduleGap(String dev) {
    _gapTimers[dev]?.cancel();
    final attempt = _gapAttempts[dev] ?? 0;
    final mult = 1 << attempt.clamp(0, 6);
    var wait = Duration(milliseconds: gapDelay.inMilliseconds * mult);
    const maxWait = Duration(minutes: 1);
    if (wait > maxWait) wait = maxWait;
    _gapTimers[dev] = Timer(wait, () => _enqueue(() => _requestGap(dev)));
  }

  Future<void> _sendGapRequest(GroupDevice d, int fromSeq, int toSeq) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _lastGapAskMs[d.id] ?? 0;
    if (now - last < gapDelay.inMilliseconds) return;
    _lastGapAskMs[d.id] = now;
    await _sendControl(
      d,
      syncTypeGap,
      packb({'from': fromSeq, 'to': toSeq}),
    );
  }

  Future<void> _requestGap(String dev) async {
    final pend = _pending[dev];
    if (pend == null || pend.isEmpty) return;
    final seen = await store.seen(dev);
    final lowest = pend.keys.reduce((a, b) => a < b ? a : b);
    if (lowest <= seen + 1) return;
    final d = state.devices[dev];
    if (d == null || d.removed) return;
    if (!rns.interfaces.any((i) => i.online)) {
      _scheduleGap(dev);
      return;
    }
    final attempts = (_gapAttempts[dev] ?? 0) + 1;
    if (attempts > 5) {
      // Missing seq(s) could not be recovered (e.g. pruned by sender): unblock
      // newer queued records so real-time sync does not stall forever, and
      // report the skipped range instead of dropping it silently.
      skippedRecords[dev] = (skippedRecords[dev] ?? 0) + (lowest - 1 - seen);
      try {
        onGapSkipped?.call(dev, seen + 1, lowest - 1);
      } on Object {
        // diagnostics only
      }
      await store.setSeen(dev, lowest - 1);
      _gapAttempts.remove(dev);
      final next = pend.remove(lowest);
      if (next != null) await _applySequenced(next);
      return;
    }
    _gapAttempts[dev] = attempts;
    await _sendGapRequest(d, seen + 1, lowest - 1);
    _scheduleGap(dev);
  }

  /// Shares our current sequence head with active siblings so any device that
  /// missed trailing records (or restarted with lost in-memory pending state)
  /// immediately detects the gap and pulls missing records.
  Future<void> announceHead({bool ask = false, Iterable<String>? to}) async {
    if (!_started) return;
    final targets = to?.toSet();
    final payload = packb({'seq': _ownSeq, 'ask': ask});
    for (final d in state.devices.active) {
      if (d.id == ownId) continue;
      if (targets != null && !targets.contains(d.id)) continue;
      // A plain head (the reply to an asking one) must not cancel a queued
      // asking head: then the sibling would never send its own head back.
      await _sendControl(d, syncTypeHead, payload,
          slot: ask ? '$syncTypeHead?' : syncTypeHead);
    }
  }

  Future<void> _onHead(GroupDevice from, Uint8List data) async {
    final o = unpackb(data);
    if (o is! Map || o['seq'] is! int) return;
    final remoteSeq = o['seq']! as int;
    final ask = o['ask'] == true;
    final seen = await store.seen(from.id);
    if (remoteSeq > seen) {
      await _sendGapRequest(from, seen + 1, remoteSeq);
    }
    if (ask) {
      await announceHead(ask: false, to: [from.id]);
    }
  }

  Future<void> _onGap(GroupDevice from, Uint8List data) async {
    final o = unpackb(data);
    if (o is! Map || o['from'] is! int || o['to'] is! int) return;
    var a = o['from']! as int;
    var b = o['to']! as int;
    if (a < 1) a = 1;
    if (b > _ownSeq) b = _ownSeq;
    if (b - a > 200) b = a + 200;
    // The asker is online right now: answer directly (never via the node) and
    // in few messages, not one LXMF message per record.
    final batch = <Uint8List>[];
    var size = 0;
    Future<void> flushBatch() async {
      if (batch.isEmpty) return;
      final payload = packb([...batch]);
      batch.clear();
      size = 0;
      rns.rememberDestination(from.publicKey, 'lxmf', const ['delivery']);
      try {
        await router.send(
          destinationHash: from.lxmfAddress,
          content: '',
          fields: {syncFieldType: syncTypeBatch, syncFieldData: payload},
          method: LxmfMethod.opportunistic,
          fallback: false,
        );
      } on Object {
        // the asker repeats the gap request
      }
    }

    for (var s = a; s <= b; s++) {
      final packed = await store.record(s);
      if (packed == null) continue;
      final env = packb(await _envelope(s, packed, state.epoch));
      batch.add(env);
      size += env.length;
      if (batch.length >= 50 || size >= 32 * 1024) await flushBatch();
    }
    await flushBatch();
  }

  // ------------------------------------------------------------ built-ins

  Future<void> _apply(SyncRecord r) async {
    try {
      switch (r.kind) {
        case SyncKind.devices:
          final d = r.data;
          if (d is Map &&
              state.devices.merge(DeviceList.fromList(d['list']).all)) {
            rememberSiblings();
            onStateChanged?.call();
          }
        case SyncKind.name:
          final d = r.data;
          if (d is Map &&
              d['name'] is String &&
              d['rev'] is int &&
              state.mergeName(d['name']! as String, d['rev']! as int)) {
            onStateChanged?.call();
          }
        case SyncKind.ratchets:
          final d = r.data;
          final g = group;
          if (d is Map && g != null && g.ratchets != null) {
            final tb = d['tb'];
            if (tb is int && g.announceTimebase != null) {
              g.announceTimebase!.observe(tb);
            }
            final list = <RatchetEntry>[
              for (final e in (d['list'] as List? ?? const []))
                if (e is Map && e['k'] is Uint8List && e['t'] is int)
                  RatchetEntry(e['k']! as Uint8List, e['t']! as int),
            ];
            await g.mergeRatchets(list);
          }
        case SyncKind.identity:
          final c = IdentityChange.fromMap(r.data);
          if (c != null) {
            final hash = await c.newHash();
            if (state.adoptIdentity(c.gen, hash)) {
              if (c.name.isNotEmpty) state.mergeName(c.name, c.nameRev);
              state.mergeTimebase(c.timebase);
              onStateChanged?.call();
              await onIdentity?.call(c);
            }
          }
        case SyncKind.leave:
          await _onLeave(r.origin);
        case SyncKind.removed:
          // only a record sent to this device alone (seq 0) counts
          if (r.seq == 0) await onRemoved?.call(r.origin);
        case SyncKind.rekey:
          final d = r.data;
          if (d is Map && d['wrapped'] is Uint8List) {
            final chain = await VaultCrypto.unwrapFromIdentity(
                d['wrapped']! as Uint8List, deviceKey);
            if (chain != null && state.mergeChain(chain)) {
              onStateChanged?.call();
            }
          }
      }
    } on Object {
      // a malformed built-in record never stops the stream
    }
    if (onRecord != null) {
      await onRecord!(r);
    }
    if (!_records.isClosed) _records.add(r);
  }

  // ------------------------------------------------------------- operations

  /// Announces G from this device (the announcer): a due ratchet rotation is
  /// shared with the siblings first, so a sibling that takes over can decrypt
  /// what was encrypted to the announced ratchet.
  Future<bool> announceGroup(LxmRouter groupRouter) async {
    final g = groupRouter.destination;
    if (g.ratchets != null && g.ratchetRotationAllowed) {
      await g.rotateRatchets();
      await publishRatchets();
    }
    return groupRouter.announce();
  }

  /// Sends the device list (and the shared name) to every sibling.
  Future<void> publishDevices() => publish(SyncKind.devices, {
        'list': state.devices.toList(),
      });

  Future<void> publishName() => publish(SyncKind.name, {
        'name': state.displayName,
        'rev': state.nameRev,
      });

  /// Tells every sibling that the group moved to a new main identity (the
  /// caller already adopted it in [state]). Sent once by the device that
  /// initiated "Change address".
  Future<int> publishIdentity(IdentityChange change) =>
      publish(SyncKind.identity, change.toMap());

  /// Sends the newest [limit] ratchets (all if 0) of the group destination.
  Future<void> publishRatchets({int limit = 8}) {
    final g = group;
    if (g == null || g.ratchets == null) return Future.value();
    final all = g.exportRatchets();
    final part =
        limit == 0 || all.length <= limit ? all : all.sublist(0, limit);
    return publish(SyncKind.ratchets, {
      'list': [
        for (final r in part) {'k': r.key, 't': r.createdAt}
      ],
      'tb': g.announceTimebase?.lastEmitted ?? 0,
    });
  }

  /// Removes [id] from the group: the key rotates, every remaining device
  /// receives the new chain wrapped to its own device key (encrypted with the
  /// old epoch, targeted, so the removed device never sees it), then the
  /// device list with the tombstone follows under the new key.
  ///
  /// First the removed device itself is told ([SyncKind.removed], under the
  /// key it still has), so it leaves the group on its own side: it deletes
  /// the group data and takes a new address. [notify] false skips that (it
  /// left by itself).
  Future<GroupDevice?> removeDevice(String id, {bool notify = true}) async {
    if (id == ownId || !state.devices.isActive(id)) return null;
    if (notify) {
      try {
        await publishTargeted(SyncKind.removed, {'by': ownId}, [id]);
      } on Object {
        // best effort: the removal itself must not fail on delivery
      }
    }
    final oldEpoch = state.epoch;
    final d = state.removeDevice(id);
    if (d == null) return null;
    onStateChanged?.call();
    for (final dev in state.devices.active) {
      if (dev.id == ownId) continue;
      final wrapped = await VaultCrypto.wrapToIdentity(
        state.chain,
        Identity.fromPublicKey(dev.publicKey),
      );
      await publishTargeted(
        SyncKind.rekey,
        {'wrapped': wrapped},
        [dev.id],
        epoch: oldEpoch,
      );
    }
    await publishDevices();
    return d;
  }

  /// Leaves the group: tells every sibling ([SyncKind.leave]). The caller
  /// then deletes the group data and starts over with a new address; the
  /// remaining devices keep everything.
  ///
  /// Waits (up to [timeout]) until every sibling got it directly or it lies
  /// on the propagation node: the caller stops this router right after.
  /// Returns how many siblings it reached.
  Future<int> leave({Duration timeout = const Duration(seconds: 30)}) async {
    _ownSeq += 1;
    final seq = _ownSeq;
    await store.saveOwnSeq(seq);
    final packed = packb({
      'kind': SyncKind.leave,
      'ts': DateTime.now().millisecondsSinceEpoch / 1000,
      'data': const <String, Object?>{},
    });
    await store.saveRecord(seq, packed);
    final sent = await _fanOut(seq, packed, state.epoch);
    var ok = 0;
    await Future.wait([
      for (final o in sent)
        o.done.timeout(timeout).then((m) {
          if (m.state == LxmState.delivered || m.state == LxmState.sent) {
            ok++;
          }
        }).catchError((Object _) {}),
    ]);
    return ok;
  }

  /// [origin] left: the remaining device with the lowest id removes it (one
  /// key rotation, not one per device); the others get the device list.
  Future<void> _onLeave(String origin) async {
    if (origin == ownId || !state.devices.isActive(origin)) return;
    final rest = [
      for (final d in state.devices.active)
        if (d.id != origin) d.id,
    ]..sort();
    if (rest.isEmpty || rest.first != ownId) return;
    await removeDevice(origin, notify: false);
  }
}
