import 'dart:async';
import 'dart:typed_data';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';

import '../nomadnet/browser_sync.dart';
import 'attachment_sync.dart';
import 'history_backfill.dart';
import '../storage/repo.dart';
import 'group_service.dart';

/// One sibling as seen by the announcer (diagnostics in "My devices").
class SiblingStatus {
  SiblingStatus({
    required this.id,
    required this.name,
    required this.isOnline,
    required this.heardAgoSec,
    required this.viaAnnounce,
    required this.announcing,
    required this.pathKnown,
  });

  final String id;
  final String name;

  /// True when this device is running (self) or has been heard within the alive window.
  final bool isOnline;

  /// Seconds since the last sign of life, or null if never heard.
  final int? heardAgoSec;

  /// Last sign of life came from an announce (works without a path).
  final bool viaAnnounce;

  /// The sibling says it announces G and is currently alive.
  final bool announcing;

  /// A path to the sibling's LXMF (sync) destination is known.
  final bool pathKnown;
}

/// Runs the device sync of a group of two or more devices: the LXMF router of
/// the hidden device key, [DeviceSync] (records between the devices), the
/// announcer election and the application of records to the database.
///
/// A single-device install never starts it (no extra announces, no stamps).
class GroupRuntime {
  GroupRuntime({
    required this.rns,
    required this.repo,
    required this.group,
    required this.groupRouter,
    required this.storage,
    required this.routerConfig,
    required this.internet,
    required this.onRole,
    this.onName,
    this.onIdentity,
    this.browser,
    this.lora,
    this.onRelay,
    this.onMessageDeleted,
    this.onDelivered,
    this.onRemoved,
    this.presenceInterval = const Duration(seconds: 10),
  });

  final Reticulum rns;
  final Repo repo;
  final GroupService group;

  /// The router of the group identity G.
  final LxmRouter groupRouter;
  final RnsStorage storage;
  final LxmRouterConfig routerConfig;

  /// True while this device reaches the internet (a TCP interface is online).
  final bool Function() internet;

  /// Announcer role changed: (de)activate announces, path-request answers and
  /// the propagation inbox of G, and announce immediately when true.
  final FutureOr<void> Function(bool announcing) onRole;
  final void Function(String name)? onName;

  /// A sibling moved the group to a new G: the owner switches router and
  /// announcer (and restarts the runtime).
  final Future<void> Function(IdentityChange change)? onIdentity;
  final BrowserSyncStore? browser;

  /// True while this device has a LoRa radio online (told to the siblings).
  final bool Function()? lora;

  /// A sibling asks this device to send a packed message of G over its
  /// LoRa radio (`relay` record).
  final Future<void> Function(Uint8List packed, String fromDevice)? onRelay;
  final Future<void> Function(String hash)? onMessageDeleted;

  /// A sibling reports an outgoing message as delivered (stop sending it).
  final void Function(String hash)? onDelivered;

  /// A sibling removed this device from the group ([byDevice] = its id).
  final Future<void> Function(String byDevice)? onRemoved;
  final Duration presenceInterval;

  late LxmRouter deviceRouter;
  late DeviceSync sync;
  late GroupAnnouncer announcer;

  /// History backfill: serves siblings, requests it on a freshly paired device.
  late DeviceBackfill backfill;

  /// Attachment bytes between the devices (fetch on demand, auto over the
  /// internet, serve to siblings).
  late AttachmentFetcher attachments;
  Timer? _pump;
  Timer? _announceTimer;
  DateTime? _lastDeviceAnnounce;
  bool _announcingDevice = false;
  bool _started = false;
  bool _ready = false;

  bool get isAnnouncer => _ready && announcer.isAnnouncer;

  /// Per-sibling sync diagnostics: last sign of life, source and whether a
  /// path to the sibling's sync address is known.
  List<SiblingStatus> get siblingStatus {
    if (!_ready) return const [];
    final anyOnline = rns.interfaces.any((i) => i.online);
    final seen = announcer.heard;
    final alive = announcer.alive;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return [
      for (final d in group.state.devices.active)
        SiblingStatus(
          id: d.id,
          name: d.name,
          isOnline:
              d.id == group.ownId || (anyOnline && alive.containsKey(d.id)),
          heardAgoSec: seen[d.id] == null ? null : now - seen[d.id]!.heardAt,
          viaAnnounce: seen[d.id]?.viaAnnounce ?? false,
          announcing: anyOnline && (alive[d.id]?.announcing ?? false),
          pathKnown: d.id == group.ownId
              ? true
              : rns.transport.hasPath(d.lxmfAddress),
        ),
    ];
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    deviceRouter = await LxmRouter.start(
      rns,
      group.deviceIdentity,
      config: routerConfig,
    );
    deviceRouter
      ..setDefaultNode(groupRouter.defaultNode)
      ..setPinnedNode(groupRouter.pinnedNode)
      ..fallbackToPropagation = true
      ..inboxSyncEnabled = true
      // Sync records a sibling could not deliver directly wait on the node:
      // fetch them sooner than the 15 min default (cheap since link stamps
      // are fast). Over LoRa only, keep the default.
      ..setSyncInterval(
        internet() ? const Duration(minutes: 5) : const Duration(minutes: 15),
      );
    sync = DeviceSync(
      rns: rns,
      router: deviceRouter,
      deviceKey: group.deviceIdentity,
      state: group.state,
      store: KestrelSyncStore(storage),
      group: groupRouter.destination,
      onIdentity: onIdentity,
      onRecord: _apply,
      onRemoved: onRemoved,
      onGapSkipped: _onGapSkipped,
      onStateChanged: () {
        unawaited(group.persist());
        final n = group.state.displayName;
        if (n.isNotEmpty && n != groupRouter.displayName) onName?.call(n);
        // A new sibling appeared: make sure it can find this device.
        unawaited(announceDevice(force: false));
      },
    );
    attachments = AttachmentFetcher(
      store: _RepoAttachments(repo),
      send: (kind, data, to) =>
          sync.publishTargeted(kind, data, [to], fallback: false),
      alive: () {
        if (!_ready) return const [];
        final live = announcer.alive.entries.toList()
          ..sort(
            (a, b) => a.value.internet == b.value.internet
                ? 0
                : (a.value.internet ? -1 : 1),
          );
        return [for (final e in live) e.key];
      },
      autoFetch: (source) =>
          _ready && internet() && (announcer.alive[source]?.internet ?? false),
    );
    await sync.start();
    backfill = DeviceBackfill(
      sync: sync,
      storage: storage,
      source: AppBackfillSource(repo, ownId: group.ownId),
      sink: AppBackfillSink(
        repo,
        browser: browser,
        onMessageDeleted: onMessageDeleted,
      ),
      isOnline: (id) => _ready && announcer.alive.containsKey(id),
    );
    await backfill.init();
    sync.rememberSiblings();
    announcer = GroupAnnouncer(
      rns: rns,
      deviceKey: group.deviceIdentity,
      state: group.state,
      internet: internet,
      lora: lora,
      onRole: (on) async {
        await onRole(on);
        if (on) unawaited(sync.announceGroup(groupRouter));
      },
      onSiblingOnline: (id) {
        unawaited(_onSiblingOnline(id));
      },
      interval: presenceInterval,
      startupGrace: const Duration(seconds: 20),
      deadAfter: presenceInterval * 3 + const Duration(seconds: 1),
    );
    await announcer.start();
    _ready = true;
    _pump = Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(pumpBrowser());
      // attachments a backfill brought along, or a fetch that failed earlier
      unawaited(attachments.pump());
    });
    // Keep the sync address findable: a sibling that pairs (or comes back)
    // after our startup announce still needs a path to this device. Rare,
    // because announces flood the network (E35); siblings also request the
    // path when they hear our presence. Re-evaluated on every run (E26).
    _scheduleDeviceAnnounce();
    unawaited(announceDevice());
  }

  void _scheduleDeviceAnnounce() {
    _announceTimer?.cancel();
    if (!_started) return;
    _announceTimer = Timer(
      internet() ? const Duration(minutes: 15) : const Duration(minutes: 60),
      () {
        unawaited(announceDevice(force: false));
        _scheduleDeviceAnnounce();
      },
    );
  }

  /// Announces the device key's LXMF (sync) destination, spaced away from the
  /// presence announce: transports hold announce bursts of a young interface.
  /// Called at startup, when the device list changes and periodically, so a
  /// sibling that appears later learns a path without an app restart.
  Future<void> announceDevice({
    bool force = true,
    bool immediate = false,
  }) async {
    if (_announcingDevice) return;
    final now = DateTime.now();
    if (!force &&
        _lastDeviceAnnounce != null &&
        now.difference(_lastDeviceAnnounce!) < const Duration(seconds: 45)) {
      return;
    }
    _announcingDevice = true;
    _lastDeviceAnnounce = now;
    try {
      if (!immediate) await Future<void>.delayed(const Duration(seconds: 2));
      await deviceRouter.announce();
    } on Object {
      // best effort
    } finally {
      _announcingDevice = false;
    }
  }

  /// Requests a path to every sibling's sync (LXMF) destination and waits for
  /// it. Used before a pull so the request does not start on a pathless link
  /// (a data packet to a destination without a path is dropped by transports).
  Future<void> ensureSiblingPaths({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    for (final d in group.state.devices.active) {
      if (d.id == group.ownId) continue;
      if (rns.transport.hasPath(d.lxmfAddress)) continue;
      await rns.transport.awaitPath(d.lxmfAddress, timeout: timeout);
    }
  }

  DateTime? _lastGapRepull;

  /// Records of [device] were skipped by the gap cap (E10): pull the history
  /// from it again (idempotent upserts), at most once an hour.
  void _onGapSkipped(String device, int from, int to) {
    final now = DateTime.now();
    final last = _lastGapRepull;
    if (last != null && now.difference(last) < const Duration(hours: 1)) {
      return;
    }
    if (backfill.progress.active) return;
    _lastGapRepull = now;
    unawaited(backfill.restart(from: device).catchError((Object _) {}));
  }

  Future<void> _onSiblingOnline(String id) async {
    if (!_ready) return;
    sync.resetGapAttempts(id);
    final dev = group.state.devices[id];
    if (dev != null &&
        !dev.removed &&
        !rns.transport.hasPath(dev.lxmfAddress)) {
      unawaited(rns.requestPath(dev.lxmfAddress).catchError((Object _) {}));
    }
    unawaited(announceDevice(force: false, immediate: true));
    unawaited(pumpBrowser());
    unawaited(deviceRouter.syncInbox());
    unawaited(sync.announceHead(ask: true, to: [id]));
    unawaited(attachments.pump());
    // resume a backfill that stopped by itself (no sibling / no answer),
    // never one the user cancelled (E19, E32)
    if (backfill.resumable) {
      unawaited(backfill.start(from: id));
    } else {
      // pull its whole history once, so chats only it had reach this device
      unawaited(backfill.pullNext(prefer: id).catchError((Object _) => false));
    }
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _pump?.cancel();
    _announceTimer?.cancel();
    final wasReady = _ready;
    _ready = false;
    if (wasReady) {
      attachments.dispose();
      await backfill.stop();
      await announcer.stop();
      await sync.stop();
      rns.transport.deregisterDestination(deviceRouter.destination);
      await deviceRouter.stop();
    }
  }

  // ----------------------------------------------------------------- apply

  Future<void> _apply(SyncRecord r) async {
    try {
      final d = r.data;
      switch (r.kind) {
        case SyncKind.messages:
          if (d is Map) {
            await repo.applySyncedMessage(d, origin: r.origin);
            if (d['att'] is List) unawaited(attachments.pump());
            if (d['incoming'] != true &&
                d['state'] == 'delivered' &&
                d['hash'] is String) {
              onDelivered?.call(d['hash']! as String);
            }
          }
        case SyncKind.attachmentRequest:
        case SyncKind.attachment:
          await attachments.onRecord(r.kind, d, r.origin);
        case SyncKind.relay:
          final p = d is Map ? d['packed'] : null;
          if (p is Uint8List) await onRelay?.call(p, r.origin);
        case SyncKind.deleteChat:
          if (d is Map && d['peer'] is String && d['before_ts'] is num) {
            await repo.applySyncedDelete(
              d['peer']! as String,
              ((d['before_ts']! as num) * 1000).ceil(),
            );
          }
        case SyncKind.deleteMessage:
          if (d is Map && d['identity'] is String && d['hash'] is String) {
            await repo.applyMessageDeletion(
              d['identity'] as String,
              d['hash'] as String,
            );
            if (d['identity'] == 'B') {
              await onMessageDeleted?.call(d['hash'] as String);
            }
          }
        case SyncKind.reaction:
          if (d is Map) await repo.applyReaction(d);
        case SyncKind.read:
          if (d is Map && d['peer'] is String) {
            final id = await repo.findChatId('B', d['peer']! as String);
            if (id != null) await repo.markRead(id);
          }
        case SyncKind.browser:
          final ops = d is Map ? d['ops'] : null;
          if (ops is List) await browser?.apply(ops);
        case SyncKind.name:
          final n = group.state.displayName;
          if (n.isNotEmpty) onName?.call(n);
      }
    } on Object {
      // one bad record never stops the sync
    }
  }

  // --------------------------------------------------------------- publish

  /// A message this device received (announcer: forwarded to the siblings)
  /// or sent, with its delivery [state] for outgoing ones.
  Future<void> publishMessage({
    required String hash,
    required String peer,
    String? peerName,
    required bool incoming,
    required String text,
    String? title,
    required int tsMs,
    String? route,
    String? state,
    String? transport,
    bool withAttachments = false,
  }) async {
    List<Map<String, Object?>>? att;
    if (withAttachments) {
      final a = await repo.syncAttachments(hash);
      if (a.files.isNotEmpty) {
        att = attachmentDescriptors(
          a.files,
          ownId: group.ownId,
          digests: a.digests,
        );
      }
    }
    await sync.publish(SyncKind.messages, {
      'hash': hash,
      'peer': peer,
      'peer_name': ?peerName,
      'incoming': incoming,
      'text': text,
      'title': ?title,
      'ts': tsMs,
      'route': ?route,
      'state': ?state,
      'transport': ?transport,
      'att': ?att,
    });
  }

  /// Fetches attachment [position] of message [hash] from a sibling (a tap
  /// on its placeholder). False when no live sibling had it.
  Future<bool> fetchAttachment(String hash, int position) =>
      _ready ? attachments.fetch(hash, position) : Future.value(false);

  Future<void> publishDelete(String peer, int beforeTsMs) => sync.publish(
    SyncKind.deleteChat,
    {'peer': peer, 'before_ts': beforeTsMs / 1000},
  );

  Future<void> publishMessageDeletion(String identity, String hash) => sync
      .publish(SyncKind.deleteMessage, {'identity': identity, 'hash': hash});

  Future<void> publishReaction(Map<String, Object?> data) =>
      sync.publish(SyncKind.reaction, data);

  /// A live sibling with a LoRa radio online (one that also reaches the
  /// internet first), or null.
  String? get loraSibling {
    if (!_ready) return null;
    final s = [
      for (final e in announcer.alive.entries)
        if (e.value.lora) e.value,
    ]..sort((a, b) => a.internet == b.internet ? 0 : (a.internet ? -1 : 1));
    return s.isEmpty ? null : s.first.id;
  }

  /// Name of device [id] in the group.
  String deviceName(String id) => group.state.devices[id]?.name ?? id;

  /// Asks [sibling] to send the packed message [packed] over its LoRa radio.
  Future<void> relay(String sibling, String hash, Uint8List packed) =>
      sync.publishTargeted(
        SyncKind.relay,
        {'hash': hash, 'packed': packed},
        [sibling],
      );

  Future<void> publishRead(String peer) =>
      sync.publish(SyncKind.read, {'peer': peer});

  /// Uploads waiting browser data (bookmarks, favourites, settings, history)
  /// as one record and marks it as sent.
  Future<void> pumpBrowser() async {
    final b = browser;
    if (b == null || !_started) return;
    try {
      final waiting = await b.pending(
        limit: 200,
        historyMinAgeMs: const Duration(minutes: 3).inMilliseconds,
      );
      if (waiting.isEmpty) return;
      await sync.publish(SyncKind.browser, {
        'ops': [for (final w in waiting) w.op],
      });
      await BrowserSyncStore.completeMarks(b.adb.db, [
        for (final w in waiting) w.mark,
      ]);
    } on Object {
      // retried by the next round
    }
  }
}

class _RepoAttachments implements AttachmentStore {
  _RepoAttachments(this.repo);
  final Repo repo;

  @override
  Future<ServedAttachment?> attachmentBytes(String hash, int position) =>
      repo.attachmentBytes(hash, position);

  @override
  Future<String?> attachmentSource(String hash, int position) =>
      repo.attachmentSource(hash, position);

  @override
  Future<List<({String hash, int position, String source})>> remoteAttachments({
    int limit = 50,
  }) => repo.remoteAttachments(limit: limit);

  @override
  Future<bool> storeAttachmentBytes(
    String hash,
    int position,
    Uint8List bytes,
  ) => repo.storeAttachmentBytes(hash, position, bytes);
}
