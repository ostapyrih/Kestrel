import 'dart:async';
import 'dart:typed_data';

import '../crypto/hashes.dart';
import '../destination.dart';
import '../identity.dart';
import '../interfaces/interface.dart';
import '../link/link.dart';
import '../link/resource.dart';
import '../msgpack/msgpack.dart';
import '../reticulum.dart';
import '../stamps.dart';
import '../transport/receipt.dart';
import '../transport/transport.dart';
import '../util.dart';
import 'lx_message.dart';
import 'lxm_app_data.dart';
import 'lxm_propagation.dart';
import 'lxm_stamper.dart';
import 'lxm_store.dart';

part 'lxm_router_outbound.dart';
part 'lxm_router_pn.dart';
part 'lxm_router_sync.dart';

/// Outbound message state (LXMessage.GENERATING..FAILED, LXMessage.py:15-22).
enum LxmState {
  generating(0x00),
  outbound(0x01),
  sending(0x02),
  sent(0x04),
  delivered(0x08),
  rejected(0xFD),
  cancelled(0xFE),
  failed(0xFF);

  const LxmState(this.code);
  final int code;

  bool get terminal =>
      this == delivered ||
      this == rejected ||
      this == cancelled ||
      this == failed;

  static LxmState fromCode(int c) =>
      values.firstWhere((s) => s.code == c, orElse: () => outbound);
}

/// Router tuning (LXMRouter class constants; shorter values make tests fast).
class LxmRouterConfig {
  const LxmRouterConfig({
    this.maxDeliveryAttempts = 5,
    this.deliveryRetryWait = const Duration(seconds: 10),
    this.pathRequestWait = const Duration(seconds: 7),
    this.maxPathlessTries = 1,
    this.processInterval = const Duration(seconds: 2),
    this.inboundStampCost,
    this.enforceStamps = false,
    this.deliveryPerTransferLimit = 1000 * 1000,
    this.linkTimeout = const Duration(seconds: 60),
    this.fallbackToPropagation = true,
    this.autoSync = true,
    this.propagationSyncInterval = const Duration(minutes: 15),
    this.propagationNodeMaxAge = const Duration(days: 2),
    this.propagationPathWait = const Duration(seconds: 15),
    this.syncTimeout = const Duration(seconds: 120),
    this.nodeUnreachableFor = const Duration(minutes: 10),
    this.nodeWait = const Duration(seconds: 60),
    this.autoSyncMinGap = const Duration(seconds: 30),
    this.propagationStampCostOverride,
    this.slowInterfaceBitrate = 50000,
    this.slowInterfaceMaxResource = 16 * 1024,
  });

  /// Interfaces with a bitrate below this (bit/s, e.g. LoRa) count as slow.
  final int slowInterfaceBitrate;

  /// Largest outbound message sent as a Resource over a slow interface
  /// (bytes); bigger ones fail with `too_large_for_slow_link` instead of
  /// occupying the channel for minutes. 0 = no limit.
  final int slowInterfaceMaxResource;

  /// LXMRouter.MAX_DELIVERY_ATTEMPTS.
  final int maxDeliveryAttempts;

  /// LXMRouter.DELIVERY_RETRY_WAIT.
  final Duration deliveryRetryWait;

  /// LXMRouter.PATH_REQUEST_WAIT.
  final Duration pathRequestWait;

  /// LXMRouter.MAX_PATHLESS_TRIES.
  final int maxPathlessTries;

  /// How often the outbound queue is processed (PROCESSING_INTERVAL).
  final Duration processInterval;

  /// Stamp value required from senders (announced); null = none.
  final double? inboundStampCost;

  /// Drop inbound messages whose stamp is missing/invalid (default: deliver
  /// them flagged, like LXMRouter without `enforce_stamps`).
  final bool enforceStamps;

  /// Largest accepted inbound resource, bytes.
  final int deliveryPerTransferLimit;

  /// Give up on an outbound link that never became active.
  final Duration linkTimeout;

  /// Fall back to a propagation node when DIRECT/OPPORTUNISTIC delivery
  /// failed after its retries (runtime-changeable, see
  /// [LxmRouter.fallbackToPropagation]).
  final bool fallbackToPropagation;

  /// Sync the inbox on start/connect and on [propagationSyncInterval].
  final bool autoSync;

  /// Interval of the periodic inbox sync while online (null = none).
  final Duration? propagationSyncInterval;

  /// A node not heard for longer than this is not auto-selected.
  final Duration propagationNodeMaxAge;

  /// How long to wait for a path to the propagation node.
  final Duration propagationPathWait;

  /// Overall limit of one inbox sync.
  final Duration syncTimeout;

  /// How long a node that failed repeatedly is skipped by auto-selection.
  final Duration nodeUnreachableFor;

  /// How long a message forced to propagation waits for any node to appear.
  final Duration nodeWait;

  /// Minimum gap between automatic (connect/announce triggered) syncs.
  final Duration autoSyncMinGap;

  /// Use this stamp cost for propagation stamps instead of the node's
  /// announced one (tests, or deliberately cheaper stamps within the node's
  /// flexibility).
  final double? propagationStampCostOverride;
}

/// A state transition of an outbound message.
class LxmOutboundEvent {
  LxmOutboundEvent({
    required this.hash,
    required this.state,
    required this.stage,
    required this.at,
    required this.method,
    this.error,
    this.tag,
    this.attempt = 0,
    this.progress,
    this.interface,
  });

  /// The interface carrying the message (null while none is chosen).
  final RnsInterface? interface;

  final Uint8List hash;
  final LxmState state;

  /// Fine grained stage for logs: `queued`, `stamp_generated`,
  /// `path_requested`, `link_requested`, `link_established`, `sent`,
  /// `delivered`, `failed`, `retry`, ...
  final String stage;
  final DateTime at;

  /// `LxmfMethod` actually used (after size based upgrades).
  final int method;
  final String? error;
  final String? tag;
  final int attempt;
  final double? progress;

  @override
  String toString() => 'LxmOutboundEvent(${toHex(hash)} $state $stage)';
}

/// Handle for a queued outbound message.
class LxmOutbound {
  LxmOutbound._(this.message, this.tag);

  final LXMessage message;
  final String? tag;
  LxmState state = LxmState.generating;
  String? error;
  int attempts = 0;
  double progress = 0;
  double? stampValue;

  /// Value of the propagation stamp attached for the node (propagated only).
  double? propagationStampValue;

  Uint8List get hash => message.hash!;
  int get method => message.method;

  final _done = Completer<LxmOutbound>();

  /// Completes when the message reached a final state (delivered, failed,
  /// rejected, cancelled).
  Future<LxmOutbound> get done => _done.future;
}

/// A received LXMF message with delivery metadata.
class LxmReceived {
  LxmReceived({
    required this.message,
    required this.method,
    required this.receivedAt,
    this.stampValid,
    this.stampValue,
    this.interface,
  });

  /// The interface the message arrived on (null for propagation downloads).
  final RnsInterface? interface;

  final LXMessage message;

  /// `LxmfMethod.opportunistic`, `direct` or `propagated` (via a node).
  final int method;
  final DateTime receivedAt;

  /// null if no stamp was required.
  final bool? stampValid;
  final double? stampValue;
}

/// A peer learned from an `lxmf.delivery` announce.
class LxmPeer {
  LxmPeer({
    required this.hash,
    required this.displayName,
    required this.stampCost,
    required this.supportsCompression,
    required this.hops,
    required this.lastSeen,
  });

  final Uint8List hash;
  final String? displayName;
  final double? stampCost;
  final bool supportsCompression;
  final int hops;
  final DateTime lastSeen;
}

class _Out {
  _Out(this.handle, this.record);
  final LxmOutbound handle;
  final LxmOutboundRecord record;
  DateTime? nextAttempt;
  bool awaitingPath = false;
  bool sentOnPath = false;
  int maxAttempts = 5;
  DateTime? linkRequestedAt;
  Resource? resource;
  bool pathRetried = false;
  _PnPayload? pn;
  bool pnPreparing = false;
  bool fellBack = false;
  bool noFallback = false;
  DateTime queuedAt = DateTime.now();
  LXMessage get msg => handle.message;
}

class _PnPayload {
  _PnPayload(
      this.packed, this.transientId, this.stampValue, this.cost, this.node);
  final Uint8List packed;
  final String node;
  final Uint8List transientId;
  final double stampValue;
  final double cost;
}

enum _Inbound { delivered, duplicate, dropped, persistFailed, undecryptable }

/// Outcome of [LxmRouter.ingestPaperUri].
enum LxmPaperResult {
  /// Decrypted, verified and delivered like any inbound message.
  delivered,

  /// Already received (same message hash).
  duplicate,

  /// Not an `lxm://` URI, or not a readable LXMF message.
  invalid,

  /// Addressed to someone else, or not decryptable with our keys.
  notForUs,

  /// Valid, but the message store could not persist it.
  persistFailed,
}

/// A message written to paper ([LxmRouter.paperMessage]).
class LxmPaper {
  const LxmPaper(this.hash, this.uri);

  /// LXMF message hash (as the recipient will see it).
  final Uint8List hash;

  /// `lxm://...`, fits one QR code.
  final String uri;
}

class _SyncAbort implements Exception {
  const _SyncAbort(this.error);
  final LxmSyncError error;
  String? get detail => null;
}

/// LXMF delivery router (LXMF/LXMRouter.py) for one identity on top of a
/// [Reticulum] node: opportunistic and direct (link / resource) delivery,
/// delivery receipts, retries, path requests, stamps and inbound validation.
/// Offline mail goes through an LXMF propagation node (client side only):
/// [LxmfMethod.propagated] uploads, [syncInbox] downloads.
class LxmRouter {
  LxmRouter._(
    this.rns,
    this.identity,
    this.destination,
    this.config,
    this.store,
    this._displayName,
  );

  final Reticulum rns;
  final Identity identity;

  /// The `lxmf.delivery` destination of [identity].
  final Destination destination;
  final LxmRouterConfig config;
  final LxmStore store;
  String? _displayName;

  final List<_Out> _pending = [];
  final Map<String, Link> _links = {};
  final Set<String> _wired = {};
  final Map<String, Identity> _linkIdentities = {};
  final Map<String, LxmPeer> _peers = {};
  final _incoming = StreamController<LxmReceived>.broadcast();
  final _events = StreamController<LxmOutboundEvent>.broadcast();
  final _peerC = StreamController<LxmPeer>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];
  final Map<String, DateTime> _pathRequested = {};
  Timer? _timer;
  Timer? _syncTimer;
  bool _processing = false;

  // ---- propagation (client side) ----
  final Map<String, LxmPropagationNode> _nodes = {};
  Uint8List? _pinnedNode;
  Uint8List? _defaultNode;
  Uint8List? _currentNode;
  final Map<String, int> _nodeFailures = {};
  final Map<String, DateTime> _nodeUnreachable = {};
  Link? _pnLink;
  DateTime? _pnLinkRequestedAt;
  _Out? _pnInFlight;
  final _propC = StreamController<void>.broadcast();
  final _syncC = StreamController<LxmSyncProgress>.broadcast();
  LxmSyncProgress _syncProgress =
      const LxmSyncProgress(phase: LxmSyncPhase.idle);
  LxmSyncResult? _lastSync;
  Future<LxmSyncResult>? _syncing;
  bool _syncWanted = false;
  DateTime? _lastAutoSync;

  /// Fall back to the propagation node when direct/opportunistic delivery
  /// fails (setting; default from [LxmRouterConfig.fallbackToPropagation]).
  late bool fallbackToPropagation = config.fallbackToPropagation;

  /// Sync automatically on start/connect/interval.
  late bool autoSync = config.autoSync;

  /// Whether this router may sync the inbox at all.
  ///
  /// Multi-device hook (docs/spikes/device-group.md section 4): a propagation
  /// node deletes a message after the first download (the client's "haves",
  /// LXMRouter.py:1847), so with one identity shared by several devices
  /// exactly one device (the announcer, phase S) may sync. That device
  /// persists first and forwards to its siblings; all other devices set this
  /// to false. Today every device owns its identity, so it stays true.
  bool inboxSyncEnabled = true;

  /// Persists an inbound message **before** it counts as handled. When set it
  /// is awaited for every received message; if it throws, the message is not
  /// acknowledged (a propagation node keeps it) and not delivered.
  Future<void> Function(LxmReceived)? inboundPersister;

  final Set<String> _syncedTransient = {};

  /// Propagated messages this router could not decrypt: transient id ->
  /// (failed syncs, first failure). Kept on the node at first (a passing
  /// fault, or a ratchet a sibling device has not synced yet), deleted there
  /// once [undecryptableGiveUpAfter] syncs over [undecryptableGiveUpAge]
  /// failed, so one stray message is not downloaded on every check forever.
  final Map<String, (int, DateTime)> _undecryptable = {};

  /// See [_undecryptable].
  static int undecryptableGiveUpAfter = 5;

  /// See [_undecryptable].
  static Duration undecryptableGiveUpAge = const Duration(hours: 6);

  bool _again = false;
  bool _stopped = false;

  /// The node currently used for uploads and syncs: the pinned node, else
  /// the sticky automatic choice (fewest hops among recently heard, enabled,
  /// reachable nodes).
  /// When [activeNode] was last computed: the selection walks every known
  /// node (path lookups, hashes), so it is reused for a moment instead of
  /// being recomputed for every queued message.
  DateTime? _activeAt;

  final Set<Link> _pnActivated = {};

  int _pnPreparingCount = 0;

  /// LXMPeer.ERROR_* codes (LXMPeer.py:24-31).
  static const int _errNoIdentity = 0xf0;

  static const int _errNoAccess = 0xf1;

  static const int _errInvalidStamp = 0xf5;

  /// Our LXMF address (`lxmf.delivery` destination hash).
  Uint8List get address => destination.hash;

  /// Incoming messages (after signature check, dedup and stamp handling).
  Stream<LxmReceived> get incoming => _incoming.stream;

  /// Every outbound state transition.
  Stream<LxmOutboundEvent> get outboundEvents => _events.stream;

  /// Peers learned from announces (emits on each update).
  Stream<LxmPeer> get peerUpdates => _peerC.stream;

  List<LxmPeer> get knownPeers => List.unmodifiable(_peers.values);

  String? get displayName => _displayName;

  /// Creates the delivery destination, registers handlers and restores the
  /// outbound queue from [store].
  static Future<LxmRouter> start(
    Reticulum rns,
    Identity identity, {
    String? displayName,
    LxmRouterConfig config = const LxmRouterConfig(),
    LxmStore? store,
  }) async {
    final dest = await rns.createDestination(
      identity,
      'lxmf',
      const ['delivery'],
      ratchets: true,
    );
    final r = LxmRouter._(
      rns,
      identity,
      dest,
      config,
      store ?? MemoryLxmStore(),
      displayName,
    );
    await r._init();
    return r;
  }

  static final Uint8List _deliveryNameHash =
      Destination.nameHashFor('lxmf', const ['delivery']);
  static final Uint8List _propagationNameHash =
      Destination.nameHashFor('lxmf', const ['propagation']);

  Future<void> _init() async {
    destination
      ..proofStrategy = ProofStrategy.all
      ..onPacket = (data, packet) {
        _onOpportunistic(data, packet.receivingInterface);
      }
      ..onLinkEstablished = (l) {
        _wireLink(l as Link);
      }
      ..defaultAppData = _announceData();

    // Peers already known to the transport (persisted announces).
    for (final k in rns.transport.knownDestinations) {
      final id = Identity.fromPublicKey(k.publicKey);
      if (toHex(Destination.hashFor(id, 'lxmf', const ['delivery'])) ==
          toHex(k.destinationHash)) {
        _updatePeer(k.destinationHash, k.appData, 0,
            DateTime.fromMillisecondsSinceEpoch((k.timestamp * 1000).round()));
      }
    }
    for (final k in rns.transport.knownDestinations) {
      final id = Identity.fromPublicKey(k.publicKey);
      if (toHex(Destination.hashFor(id, 'lxmf', const ['propagation'])) ==
          toHex(k.destinationHash)) {
        _updateNode(
            k.destinationHash,
            k.appData,
            rns.transport.hopsTo(k.destinationHash),
            DateTime.fromMillisecondsSinceEpoch((k.timestamp * 1000).round()),
            notify: false);
      }
    }
    _subs.add(rns.announces.listen(_onAnnounce));
    _subs.add(rns.interfaceEvents.listen((e) {
      if (e.state == InterfaceState.online) {
        _kick();
        _syncWanted = true;
        _maybeAutoSync();
      }
    }));

    for (final rec in await store.loadOutbound()) {
      try {
        final m = await LXMessage.unpackFromBytes(rec.packed);
        m
          ..incoming = false
          ..desiredMethod = rec.desiredMethod;
        _classify(m);
        final h = LxmOutbound._(m, rec.tag)
          ..state = LxmState.outbound
          ..attempts = rec.attempts;
        _pending.add(_Out(h, rec));
      } on Object {
        await store.removeOutbound(rec.hash);
      }
    }
    _timer = Timer.periodic(config.processInterval, (_) => _kick());
    if (_pending.isNotEmpty) _kick();
    setSyncInterval(config.propagationSyncInterval);
    _syncWanted = true;
    scheduleMicrotask(_maybeAutoSync);
  }

  // ------------------------------------------------------------------ announce

  Uint8List? _announceData() => _displayName == null
      ? null
      : LxmAnnounceData.pack(
          displayName: _displayName,
          stampCost: config.inboundStampCost,
        );

  /// Updates the display name used in announces. Call [announce] afterwards.
  void setDisplayName(String? name) {
    _displayName = (name == null || name.trim().isEmpty) ? null : name.trim();
    destination.defaultAppData = _announceData();
  }

  /// Device-group hook: a silent router never announces and never answers
  /// path requests (only the elected announcer is audible). Inbound traffic
  /// that reaches it is still delivered.
  bool get silent => destination.silent;
  set silent(bool v) => destination.silent = v;

  /// Announces the delivery destination (LXMRouter.announce). Returns false
  /// without sending when [silent].
  Future<bool> announce() =>
      rns.announce(destination, appData: _announceData());

  void _onAnnounce(AnnounceEvent e) {
    final nh = toHex(e.announce.nameHash);
    if (nh == toHex(_propagationNameHash)) {
      _updateNode(e.destinationHash, e.appData, e.hops, DateTime.now());
      return;
    }
    if (nh != toHex(_deliveryNameHash)) return;
    _updatePeer(e.destinationHash, e.appData, e.hops, DateTime.now());
    final o = _pending.any((p) =>
        toHex(p.msg.destinationHash) == toHex(e.destinationHash) &&
        p.awaitingPath);
    if (o) _kick();
  }

  void _updatePeer(
    List<int> hash,
    List<int>? appData,
    int hops,
    DateTime seen,
  ) {
    final d = LxmAnnounceData.parse(appData);
    final p = LxmPeer(
      hash: Uint8List.fromList(hash),
      displayName: d.displayName,
      stampCost: d.stampCost,
      supportsCompression: d.supportsCompression,
      hops: hops,
      lastSeen: seen,
    );
    _peers[toHex(hash)] = p;
    if (!_peerC.isClosed) _peerC.add(p);
  }

  /// The peer for [hash] if an announce was seen.
  LxmPeer? peer(List<int> hash) => _peers[toHex(hash)];

  // ------------------------------------------------------------------- inbound

  void _onOpportunistic(Uint8List data, [RnsInterface? iface]) {
    final bytes = LXMessage.fromOpportunisticPayload(destination.hash, data);
    unawaited(_deliver(bytes, LxmfMethod.opportunistic, iface));
  }

  void _wireLink(Link link) {
    final k = toHex(link.linkId);
    if (!_wired.add(k)) return;
    link
      ..onPacket = (data, packet) {
        unawaited(_deliver(Uint8List.fromList(data), LxmfMethod.direct,
            link.attachedInterface));
      }
      ..resourceStrategy = ResourceStrategy.app
      ..onResourceAdvertised = (adv) {
        return adv.dataSize <= config.deliveryPerTransferLimit;
      }
      ..onResourceConcluded = (res) {
        if (res.status == ResourceStatus.complete && res.data != null) {
          unawaited(
              _deliver(res.data!, LxmfMethod.direct, link.attachedInterface));
        }
      }
      ..onRemoteIdentified = (l, id) {
        _linkIdentities[toHex(LXMessage.deliveryHash(id))] = id;
      };
    final prev = link.onClosed;
    link.onClosed = (l) {
      _wired.remove(k);
      prev?.call(l);
    };
  }

  Future<void> _deliver(Uint8List bytes, int method,
      [RnsInterface? iface]) async {
    await _deliverResult(bytes, method, iface);
  }

  Future<_Inbound> _deliverResult(Uint8List bytes, int method,
      [RnsInterface? iface, bool enforceStamps = true]) async {
    try {
      if (bytes.length < 16 + 16 + 64 + 1) return _Inbound.dropped;
      final dest = Uint8List.sublistView(bytes, 0, 16);
      if (toHex(dest) != toHex(destination.hash)) return _Inbound.dropped;
      final src = Uint8List.sublistView(bytes, 16, 32);
      final srcHex = toHex(src);
      final sid = rns.transport.recallIdentity(src) ??
          (srcHex == toHex(address) ? identity : _linkIdentities[srcHex]);
      if (sid == null) {
        // Learn the sender so the next message verifies.
        unawaited(rns.requestPath(src).catchError((_) {}));
      }
      final msg = await LXMessage.unpackFromBytes(bytes, sourceIdentity: sid);

      bool? stampValid;
      double? stampValue;
      final cost = config.inboundStampCost;
      if (cost != null && cost > 0) {
        final s = msg.stamp;
        stampValue =
            s == null ? null : await LxmStamper.validate(s, cost, msg.hash!);
        stampValid = stampValue != null;
        if (!stampValid && config.enforceStamps && enforceStamps) {
          return _Inbound.dropped;
        }
      }
      if (!await store.claimInbound(msg.hash!)) return _Inbound.duplicate;
      final rx = LxmReceived(
        message: msg,
        method: method,
        receivedAt: DateTime.now(),
        stampValid: stampValid,
        stampValue: stampValue,
        interface: iface,
      );
      final persist = inboundPersister;
      if (persist != null) {
        try {
          await persist(rx);
        } on Object {
          await store.releaseInbound(msg.hash!);
          return _Inbound.persistFailed;
        }
      }
      if (!_incoming.isClosed) _incoming.add(rx);
      return _Inbound.delivered;
    } on Object {
      // malformed inbound data is dropped like LXMRouter.lxmf_delivery
      return _Inbound.dropped;
    }
  }

  // ------------------------------------------------------------------ outbound

  void _classify(LXMessage m) {
    final payloadLen = m.packed!.length - 16 - 16 - 64;
    final contentSize =
        payloadLen - LXMessage.timestampSize - LXMessage.structOverhead;
    var wanted = m.desiredMethod;
    if (wanted == LxmfMethod.propagated) {
      m.method = wanted;
      m.representation = LxmfRepresentation.unknown;
      return;
    }
    if (wanted == LxmfMethod.opportunistic &&
        contentSize > LXMessage.encryptedPacketMaxContent) {
      wanted = LxmfMethod.direct;
    }
    m.method = wanted;
    m.representation = wanted == LxmfMethod.opportunistic
        ? LxmfRepresentation.packet
        : (contentSize <= LXMessage.linkPacketMaxContent
            ? LxmfRepresentation.packet
            : LxmfRepresentation.resource);
  }

  /// Writes a message as an `lxm://` paper URI for [recipient] (LXMF PAPER
  /// method): signed by us, encrypted for the recipient's identity, and
  /// small enough for one QR code. It travels out of band (QR code, print,
  /// another messenger); the recipient imports it with [ingestPaperUri].
  /// Throws [StateError] when the content is too large for paper.
  Future<LxmPaper> paperMessage({
    required Identity recipient,
    required Object content,
    Object title = '',
    Map<Object?, Object?>? fields,
  }) async {
    final msg = LXMessage(
      destinationHash: LXMessage.deliveryHash(recipient),
      sourceHash: address,
      content: content,
      title: title,
      fields: fields,
      desiredMethod: LxmfMethod.paper,
    );
    await msg.pack(identity);
    final paper = await msg.paperPacked(recipient);
    return LxmPaper(msg.hash!, LXMessage.paperUri(paper));
  }

  /// Imports a paper message (LXMRouter.ingest_lxm_uri): decrypts it with
  /// our delivery keys and delivers it through the normal inbound pipeline
  /// (signature check, dedup, persist) with [LxmfMethod.paper]. Stamps are
  /// not enforced for paper messages, like the reference.
  Future<LxmPaperResult> ingestPaperUri(String uri) async {
    final data = LXMessage.decodePaperUri(uri);
    if (data == null || data.length < LXMessage.lxmfOverhead) {
      return LxmPaperResult.invalid;
    }
    final dest = Uint8List.sublistView(data, 0, 16);
    if (toHex(dest) != toHex(destination.hash)) return LxmPaperResult.notForUs;
    final Uint8List? dec;
    try {
      dec = await destination.decrypt(
        Uint8List.sublistView(data, 16),
        ratchets: destination.ratchets,
      );
    } on Object {
      return LxmPaperResult.notForUs;
    }
    if (dec == null) return LxmPaperResult.notForUs;
    final r = await _deliverResult(
      Uint8List.fromList([...dest, ...dec]),
      LxmfMethod.paper,
      null,
      false,
    );
    return switch (r) {
      _Inbound.delivered => LxmPaperResult.delivered,
      _Inbound.duplicate => LxmPaperResult.duplicate,
      _Inbound.persistFailed => LxmPaperResult.persistFailed,
      _ => LxmPaperResult.invalid,
    };
  }

  /// Queues a message for delivery and returns its handle immediately (the
  /// hash is known; a required stamp is generated in the background).
  ///
  /// [method] is [LxmfMethod.opportunistic] (auto-upgraded to direct when it
  /// does not fit a single packet), [LxmfMethod.direct] or
  /// [LxmfMethod.propagated] ("send via node": uploaded to the selected
  /// propagation node, final state [LxmState.sent]).
  /// [tag] is an opaque value echoed in every event (e.g. a DB row id).
  Future<LxmOutbound> send({
    required List<int> destinationHash,
    required Object content,
    Object title = '',
    Map<Object?, Object?>? fields,
    int method = LxmfMethod.opportunistic,
    String? tag,
    double? stampCost,

    /// False: never re-route this message to the propagation node when
    /// direct/opportunistic delivery gives up (control messages that are
    /// worthless later; each propagated message costs a PoW stamp).
    bool fallback = true,
  }) async {
    if (method != LxmfMethod.opportunistic &&
        method != LxmfMethod.direct &&
        method != LxmfMethod.propagated) {
      throw ArgumentError('unsupported delivery method $method');
    }
    final dh = Uint8List.fromList(destinationHash);
    final msg = LXMessage(
      destinationHash: dh,
      sourceHash: address,
      content: content,
      title: title,
      fields: fields,
      desiredMethod: method,
    );
    await msg.pack(identity);
    if (method == LxmfMethod.propagated) _classify(msg);
    final handle = LxmOutbound._(msg, tag);
    final rec = LxmOutboundRecord(
      hash: msg.hash!,
      destinationHash: dh,
      packed: msg.packed!,
      desiredMethod: method,
      createdAt: DateTime.now(),
      tag: tag,
    );
    final o = _Out(handle, rec)..noFallback = !fallback;
    _emit(o, LxmState.generating, 'queued');
    unawaited(_prepare(o, stampCost));
    return handle;
  }

  /// Queues an already packed message of this router's identity (a message
  /// another holder of the same identity signed, e.g. a sibling device that
  /// has no path to the recipient). The bytes are sent unchanged, so the
  /// message hash stays the same and the recipient dedupes copies that also
  /// arrive another way. A message already queued here is returned as is.
  /// Throws [ArgumentError] when [packed] is not from [address].
  Future<LxmOutbound> sendPacked(
    Uint8List packed, {
    int method = LxmfMethod.opportunistic,
    String? tag,
    bool fallback = false,
  }) async {
    final m = await LXMessage.unpackFromBytes(packed);
    if (toHex(m.sourceHash) != toHex(address)) {
      throw ArgumentError('not a message of this identity');
    }
    final h = toHex(m.hash!);
    for (final o in _pending) {
      if (toHex(o.handle.hash) == h) return o.handle;
    }
    m
      ..incoming = false
      ..desiredMethod = method;
    _classify(m);
    final handle = LxmOutbound._(m, tag);
    final rec = LxmOutboundRecord(
      hash: m.hash!,
      destinationHash: m.destinationHash,
      packed: Uint8List.fromList(packed),
      desiredMethod: method,
      createdAt: DateTime.now(),
      tag: tag,
    );
    final o = _Out(handle, rec)..noFallback = !fallback;
    _pending.add(o);
    _emit(o, LxmState.outbound, 'ready');
    _kick();
    return handle;
  }

  Future<void> _prepare(_Out o, double? stampCost) async {
    try {
      final cost = stampCost ?? peer(o.msg.destinationHash)?.stampCost;
      if (cost != null && cost > 0) {
        final g = await LxmStamper.generate(o.msg.hash!, cost);
        o.handle.stampValue = g.value;
        await o.msg.pack(identity, stamp: g.stamp);
        o.record.packed = o.msg.packed!;
        _emit(o, LxmState.generating, 'stamp_generated');
      }
      if (_stopped || o.handle.state.terminal) return;
      _pending.add(o);
      _emit(o, LxmState.outbound, 'ready');
      _kick();
    } on Object catch (e) {
      _fail(o, 'stamp generation failed: $e');
    }
  }

  /// Cancels a queued message (LXMRouter.cancel_outbound).
  Future<void> cancel(List<int> hash) async {
    final h = toHex(hash);
    for (final o in [..._pending]) {
      if (toHex(o.handle.hash) == h && !o.handle.state.terminal) {
        await o.resource?.cancel();
        _conclude(o, LxmState.cancelled, 'cancelled');
      }
    }
  }

  /// Handles of messages still in the queue.
  List<LxmOutbound> get pending => [for (final o in _pending) o.handle];

  RnsInterface? _ifaceOf(_Out o) {
    final l = _links[toHex(o.msg.destinationHash)];
    final li = l?.attachedInterface;
    if (li != null) return li;
    final pn = o.pn?.node;
    if (pn != null) return rns.transport.nextHopInterface(fromHex(pn));
    return rns.transport.nextHopInterface(o.msg.destinationHash);
  }

  void _emit(_Out o, LxmState s, String stage, {String? error}) {
    final h = o.handle..state = s;
    if (error != null) h.error = error;
    o.record
      ..state = s.code
      ..attempts = h.attempts;
    if (!_events.isClosed) {
      _events.add(LxmOutboundEvent(
        hash: h.hash,
        state: s,
        stage: stage,
        at: DateTime.now(),
        method: h.method,
        error: error,
        tag: h.tag,
        attempt: h.attempts,
        progress: h.progress,
        interface: _ifaceOf(o),
      ));
    }
    if (_pending.contains(o) && !s.terminal) {
      unawaited(store.saveOutbound(o.record));
    }
  }

  void _conclude(_Out o, LxmState s, String stage, {String? error}) {
    if (o.handle.state.terminal) return;
    if (s == LxmState.delivered) o.handle.progress = 1;
    _emit(o, s, stage, error: error);
    _pending.remove(o);
    unawaited(store.removeOutbound(o.record.hash));
    if (!o.handle._done.isCompleted) o.handle._done.complete(o.handle);
  }

  void _fail(_Out o, String error) =>
      _conclude(o, LxmState.failed, 'failed', error: error);

  void _delivered(_Out o) {
    if (o.handle.state == LxmState.delivered) return;
    _conclude(o, LxmState.delivered, 'delivered');
    // Backchannel: reveal our identity on the link we delivered over so the
    // peer can reply on it (LXMRouter.process_outbound).
    final l = _links[toHex(o.msg.destinationHash)];
    if (l != null &&
        l.initiator &&
        l.isActive &&
        _wired.add('id-${toHex(l.linkId)}')) {
      unawaited(() async {
        try {
          await l.identify(identity);
          _wired.remove(toHex(l.linkId));
          _wireLink(l);
        } on Object {
          // best effort
        }
      }());
    }
  }

  bool get _anyOnline => rns.interfaces.any((i) => i.online);

  /// Fires whenever the node list, the selected node or the sync state
  /// changes (for UI refresh).
  Stream<void> get propagationUpdates => _propC.stream;

  /// Progress of the running inbox sync.
  Stream<LxmSyncProgress> get syncEvents => _syncC.stream;

  LxmSyncProgress get syncProgress => _syncProgress;

  /// Result of the last finished sync, if any.
  LxmSyncResult? get lastSync => _lastSync;

  /// Node pinned by the user (null = automatic selection).
  Uint8List? get pinnedNode => _pinnedNode;

  void _notify() {
    if (!_propC.isClosed) _propC.add(null);
  }

  LxmPropagationNode _fresh(LxmPropagationNode n) =>
      rns.transport.hasPath(n.hash)
          ? n.copyWith(hops: rns.transport.hopsTo(n.hash))
          : n;

  /// Propagation nodes heard so far, nearest first.
  List<LxmPropagationNode> get propagationNodes {
    final l = [for (final n in _nodes.values) _fresh(n)];
    l.sort((a, b) {
      final h = a.hops.compareTo(b.hops);
      return h != 0 ? h : b.lastSeen.compareTo(a.lastSeen);
    });
    return l;
  }

  void _invalidateActive() => _activeAt = null;

  Uint8List? get activeNode {
    final now = DateTime.now();
    final at = _activeAt;
    if (at != null && now.difference(at) < const Duration(seconds: 2)) {
      return _currentNode;
    }
    _activeAt = now;
    _nodeUnreachable.removeWhere((_, t) => t.isBefore(now));
    final nodes = [for (final n in _nodes.values) _fresh(n)];
    var n = PropagationNodeSelector.select(
      nodes,
      now: now,
      pinned: _pinnedNode,
      preferred: _defaultNode,
      current: _currentNode,
      maxAge: config.propagationNodeMaxAge,
      unreachable: _nodeUnreachable.keys.toSet(),
    );
    // Everything marked unreachable: try anyway rather than do nothing.
    n ??= PropagationNodeSelector.select(
      nodes,
      now: now,
      current: _currentNode,
      maxAge: config.propagationNodeMaxAge,
    );
    // Nothing else known: try the (unreachable) default anyway.
    n ??= _defaultNode;
    final changed = (n == null) != (_currentNode == null) ||
        (n != null && toHex(n) != toHex(_currentNode!));
    _currentNode = n;
    if (changed) _notify();
    return n;
  }

  /// Node preferred while nothing is pinned (null = none: plain automatic
  /// selection). Falls back to automatic selection for as long as it is
  /// marked unreachable, then is retried.
  Uint8List? get defaultNode => _defaultNode;

  /// Whether [hash] is currently skipped after repeated failures.
  bool isNodeUnreachable(List<int> hash) {
    final t = _nodeUnreachable[toHex(hash)];
    return t != null && t.isAfter(DateTime.now());
  }

  /// Sets the default node (see [defaultNode]); asks for a path to it if it
  /// has not been heard yet.
  void setDefaultNode(List<int>? hash) {
    _defaultNode = hash == null ? null : Uint8List.fromList(hash);
    _invalidateActive();
    _currentNode = null;
    if (_defaultNode != null &&
        _pinnedNode == null &&
        !_nodes.containsKey(toHex(_defaultNode!))) {
      unawaited(rns.requestPath(_defaultNode!).catchError((_) {}));
    }
    _notify();
    _kick();
    _maybeAutoSync();
  }

  /// Pins [hash] as the propagation node (null = automatic selection).
  void setPinnedNode(List<int>? hash) {
    _pinnedNode = hash == null ? null : Uint8List.fromList(hash);
    _invalidateActive();
    _currentNode = null;
    final l = _pnLink;
    if (l != null &&
        (_pinnedNode == null ||
            toHex(l.destination!.hash) != toHex(_pinnedNode!))) {
      unawaited(l.teardown());
      _pnLink = null;
    }
    final want = _pinnedNode ?? _defaultNode;
    if (want != null && !_nodes.containsKey(toHex(want))) {
      unawaited(rns.requestPath(want).catchError((_) {}));
    }
    _syncWanted = true;
    _notify();
    _kick();
    _maybeAutoSync();
  }

  /// Downloads the messages waiting on the propagation node (LXMRouter
  /// `request_messages_from_propagation_node`).
  ///
  /// Safety: each message is decrypted, deduplicated by LXMF message hash and
  /// persisted (see [inboundPersister]) **before** the node is told to delete
  /// it (the "haves"). A message that fails to decrypt or persist stays on the
  /// node. Concurrent calls share one run.
  Future<LxmSyncResult> syncInbox({bool force = false}) {
    final running = _syncing;
    if (running != null) return running;
    if (_stopped) {
      return Future.value(
        LxmSyncResult(error: LxmSyncError.stopped, at: DateTime.now()),
      );
    }
    if (!inboxSyncEnabled && !force) {
      return Future.value(
        LxmSyncResult(error: LxmSyncError.disabled, at: DateTime.now()),
      );
    }
    final f = _runSync().whenComplete(() => _syncing = null);
    _syncing = f;
    return f;
  }

  /// Sets the periodic sync interval (null disables it).
  void setSyncInterval(Duration? d) {
    _syncTimer?.cancel();
    _syncTimer = null;
    if (d == null || _stopped) return;
    _syncTimer = Timer.periodic(d, (_) {
      _syncWanted = true;
      _maybeAutoSync(force: true);
    });
  }

  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _syncTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    for (final l in _links.values) {
      unawaited(l.teardown());
    }
    unawaited(_pnLink?.teardown());
    await _incoming.close();
    await _events.close();
    await _peerC.close();
    await _propC.close();
    await _syncC.close();
  }
}
