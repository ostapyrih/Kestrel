import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:kestrel_core/kestrel_core.dart';
import 'package:reticulum/reticulum.dart';

import '../bridge/bridge_connection.dart';
import '../bridge/bridge_service.dart';
import '../call/call_profile.dart';
import '../storage/chat_target.dart';
import '../storage/database.dart';
import '../storage/message_attachment.dart';
import '../storage/repo.dart';
import '../group/group_runtime.dart';
import '../group/group_service.dart';
import '../nomadnet/browser_sync.dart';
import '../platform.dart';
import 'attachment_fields.dart';
import 'location_fields.dart';
import 'identity_store.dart';
import 'reaction_fields.dart';
import 'reply_fields.dart';
import 'sqlite_lxm_store.dart';

enum NodeConnection { offline, connecting, online }

/// Default interval of the periodic mail check, minutes.
const defaultPropagationIntervalMinutes = 15;

/// Destination hash of the owner's public propagation node (a public, announced
/// address). It is the selection on a fresh install and whenever the user has
/// not chosen a node; see [PropagationChoice].
const kDefaultPropagationNode = '9e0328edbea2a4e8bae44bccb5427d5a';

/// How the propagation node is chosen. Stored in
/// `SettingKeys.propagationNode`: absent or empty = [defaultNode] (also what
/// installs that never pinned a node migrate to), `auto` = [automatic], a
/// 32-char hash = [pinned].
enum PropagationChoice { defaultNode, automatic, pinned }

const propagationAutoSetting = 'auto';

/// Snapshot of the propagation ("mail via node") state for the UI.
class PropagationView {
  const PropagationView({
    required this.nodes,
    required this.active,
    required this.pinned,
    required this.progress,
    required this.lastSync,
    required this.fallback,
    required this.intervalMinutes,
    this.defaultNode,
    this.usingDefault = false,
    this.defaultUnreachable = false,
  });

  /// The default node (null if the selection never uses one).
  final Uint8List? defaultNode;

  /// True while the user has not chosen a node, so the default is preferred.
  final bool usingDefault;

  /// The default node failed recently and is being skipped for now.
  final bool defaultUnreachable;

  /// [defaultNode], or the built-in default when the view has none.
  Uint8List get defaultNodeOrConst =>
      defaultNode ?? fromHex(kDefaultPropagationNode);

  PropagationChoice get choice => pinned != null
      ? PropagationChoice.pinned
      : (usingDefault
            ? PropagationChoice.defaultNode
            : PropagationChoice.automatic);

  final List<LxmPropagationNode> nodes;

  /// Node in use (pinned or auto-selected); null if none is known.
  final Uint8List? active;

  /// Hash pinned in Settings; null = automatic.
  final Uint8List? pinned;
  final LxmSyncProgress progress;
  final LxmSyncResult? lastSync;

  /// Fall back to the node when direct delivery fails.
  final bool fallback;

  /// Periodic sync interval in minutes; 0 = off.
  final int intervalMinutes;

  bool get syncing =>
      progress.phase != LxmSyncPhase.idle &&
      progress.phase != LxmSyncPhase.complete &&
      progress.phase != LxmSyncPhase.failed;

  LxmPropagationNode? get activeNode {
    final a = active;
    if (a == null) return null;
    final h = toHex(a);
    for (final n in nodes) {
      if (n.hashHex == h) return n;
    }
    return null;
  }
}

/// Creates the network interface for [host]:[port]. The default is a
/// `TcpClientInterface`; tests inject in-memory interfaces.
typedef InterfaceFactory = RnsInterface Function(String host, int port);

RnsInterface defaultInterfaceFactory(String host, int port) =>
    TcpClientInterface(
      host: host,
      port: port,
      reconnectDelay: const Duration(seconds: 3),
      maxReconnectDelay: const Duration(seconds: 30),
    );

/// Runs Reticulum + the LXMF router for the group identity G ("my address"), and
/// mirrors everything that happens into SQLite: incoming messages, outgoing
/// messages and every delivery state transition (`messages` + `delivery_log`).
///
/// Lives in the foreground; a background service is a later phase.
class NodeService {
  NodeService({
    required this.repo,
    required this.secrets,
    this.interfaceFactory = defaultInterfaceFactory,
    this.transportConfig = const TransportConfig(),
    this.routerConfig = const LxmRouterConfig(),
    this.announceOnConnect = true,
    this.groupSync = true,
    RnsStorage? rnsStorage,
  }) : _rnsStorage = rnsStorage ?? MemoryStorage() {
    group = GroupService(repo: repo, secrets: secrets);
  }

  final Repo repo;
  final SecretStore secrets;
  final InterfaceFactory interfaceFactory;
  final TransportConfig transportConfig;
  final LxmRouterConfig routerConfig;

  /// Announce when the connection comes up. A short background check runs
  /// with this off: the foreground instance announces.
  final bool announceOnConnect;

  /// Runs the device sync and announcer election (off in the short
  /// background check: the foreground instance owns the group role, so the
  /// background one stays silent and does not touch G's propagation inbox).
  final bool groupSync;
  final RnsStorage _rnsStorage;

  /// The device group: keys of G and of this device, device list, key chain.
  late final GroupService group;

  BridgeService? _bridge;

  /// Account A: set by `main` (null in Standalone-only setups and tests).
  BridgeService? get bridge => _bridge;
  set bridge(BridgeService? b) {
    _bridge = b;
    // another device's `delete_chat` may remove queued messages of ours
    b?.vault.cancelOutbound = cancelOutboundHashes;
    _bridgeStatusSub?.cancel();
    _bridgeStatusSub = b?.statusChanges.listen((st) {
      if (st.state == BridgeState.connected) {
        unawaited(migrateBridgeKeyIfNeeded());
      }
    });
  }

  StreamSubscription<BridgeStatus>? _bridgeStatusSub;
  bool _migratingBridgeKey = false;

  /// Moves this device's bridge registration from the legacy identity B to
  /// the hidden device key once the bridge is connected (see
  /// [BridgeService.migrateToDeviceKey]). Retried at the next connection if
  /// it fails.
  Future<void> migrateBridgeKeyIfNeeded() async {
    final b = _bridge;
    if (b == null || group.legacyIdentity == null || _migratingBridgeKey) {
      return;
    }
    _migratingBridgeKey = true;
    try {
      await b.migrateToDeviceKey(
        newKey: group.deviceIdentity,
        switchKey: () async {
          await group.bridgeMigrated();
          await b.reconnect();
        },
      );
    } on Object {
      // retried on the next connection
    } finally {
      _migratingBridgeKey = false;
    }
  }

  Reticulum? _rns;
  LxmRouter? _router;
  Telephone? _telephone;
  final _telephones = StreamController<Telephone?>.broadcast();

  /// The LXST phone of G (`lxst.telephony`); null before start.
  Telephone? get telephone => _telephone;

  /// A new phone after every identity change.
  Stream<Telephone?> get telephoneChanges => _telephones.stream;
  RnsInterface? _iface;
  Identity? _identity;
  StreamSubscription<InterfaceState>? _ifaceSub;
  final List<StreamSubscription<Object?>> _subs = [];
  final _ready = Completer<void>();
  final _connection = StreamController<NodeConnection>.broadcast();
  NodeConnection _current = NodeConnection.offline;
  Future<void> _eventTail = Future.value();
  bool _announcedThisConnection = false;
  bool _stopped = false;

  /// Completes when identity and router are running.
  Future<void> get ready => _ready.future;

  /// This device left the group or was removed: it started over with a new
  /// address and no group data (the UI says so).
  Stream<GroupLeft> get groupLeft => _groupLeft.stream;
  final _groupLeft = StreamController<GroupLeft>.broadcast();

  NodeConnection get connection => _current;
  Stream<NodeConnection> get connectionChanges => _connection.stream;

  Reticulum get rns => _rns!;

  /// The group identity G: the only identity used for chats.
  Identity get identity => _identity!;

  /// The hidden device key (never shown, never used for chats).
  Identity get deviceIdentity => group.deviceIdentity;

  /// The key this device authenticates to the bridge with: the old identity B
  /// until the bridge registration moved to the device key, then the device
  /// key.
  Identity get bridgeIdentity => group.legacyIdentity ?? group.deviceIdentity;
  LxmRouter get router => _router!;
  bool get isRunning => _router != null;

  /// Our LXMF address (destination hash), lower-case hex.
  String get addressHex => toHex(router.address);

  /// Public key of G (64 bytes), hex.
  String get publicKeyHex => toHex(identity.publicKey);

  Future<void> start() async {
    try {
      await group.init();
      _identity = group.groupIdentity;
      final host =
          await repo.getSetting(SettingKeys.serverHost) ?? defaultServerHost;
      final port =
          int.tryParse(await repo.getSetting(SettingKeys.serverPort) ?? '') ??
          defaultServerPort;
      final name = group.displayName.isNotEmpty
          ? group.displayName
          : await repo.getSetting(SettingKeys.displayName);
      _intervalMinutes = await _intervalSetting();

      final iface = interfaceFactory(host, port);
      _iface = iface;
      _rns = await Reticulum.start(
        ReticulumConfig(
          interfaces: [iface],
          storage: _rnsStorage,
          transport: transportConfig,
        ),
      );
      await _startRouter(_identity!, name);
      await startGroupRuntimeIfNeeded();
      _watchInterface(iface);
      if (!_ready.isCompleted) _ready.complete();
    } on Object catch (e, st) {
      if (!_ready.isCompleted) _ready.completeError(e, st);
      rethrow;
    }
  }

  final List<StreamSubscription<Object?>> _routerSubs = [];

  GroupRuntime? _runtime;

  /// The running device sync (null for a single-device install).
  GroupRuntime? get groupRuntime => _runtime;

  /// Starts the device sync when the group has more than one device.
  Future<void> startGroupRuntimeIfNeeded() async {
    if (!groupSync ||
        _runtime != null ||
        !group.isGroup ||
        _router == null ||
        _rns == null) {
      return;
    }
    final rt = GroupRuntime(
      rns: _rns!,
      repo: repo,
      group: group,
      groupRouter: _router!,
      storage: group.runtimeStorage(_rnsStorage),
      routerConfig: routerConfig,
      internet: () => _current == NodeConnection.online,
      onRole: setAnnouncer,
      onName: (n) {
        _router?.setDisplayName(n);
        unawaited(repo.setAccountAddress('B', displayName: n));
      },
      onIdentity: (c) async {
        // switching restarts the runtime that delivered the record: do it
        // after this record has been fully handled
        unawaited(Future<void>(() => _adoptIdentity(c)));
      },
      browser: BrowserSyncStore(repo.adb),
      lora: () => _anyExtraOnline,
      onRelay: _onRelay,
      onMessageDeleted: _cancelMessagePackets,
      onDelivered: (h) => _chain(() => _onSiblingDelivered(h)),
      onRemoved: (by) async {
        // starting over stops the runtime that delivered the record: do it
        // after this record has been fully handled
        unawaited(Future<void>(() => _startOver(removedBy: by)));
      },
    );
    _runtime = rt;
    // silent until the election says otherwise
    setAnnouncer(false);
    await rt.start();
    final iv = await _intervalSetting();
    rt.deviceRouter.setSyncInterval(iv == 0 ? null : Duration(minutes: iv));
    unawaited(rt.sync.publishDevices().catchError((Object _) {}));
  }

  Future<void> _stopRuntime() async {
    final rt = _runtime;
    _runtime = null;
    await rt?.stop();
  }

  /// Tells the siblings that [chatId] was read here.
  Future<void> publishRead(int chatId) async {
    final rt = _runtime;
    if (rt == null) return;
    final c = await repo.chat(chatId);
    if (c?.peerHash != null && c!.accountIdentity == 'B') {
      await rt.publishRead(c.peerHash!);
    }
  }

  /// Creates the LXMF router for [id] and wires it to the database.
  Future<void> _startRouter(Identity id, String? name) async {
    _router = await LxmRouter.start(
      _rns!,
      id,
      displayName: (name == null || name.isEmpty) ? null : name,
      config: routerConfig,
      store: SqliteLxmStore(repo),
    );
    _telephone = Telephone(
      _rns!.transport,
      id,
      chooseProfile: (link, requested) =>
          chooseCallProfile(link.attachedInterface, requested),
    );
    _telephones.add(_telephone);
    // group-wide monotonic announce time (shared via the group state)
    _router!.destination.announceTimebase = AnnounceTimebase(
      lastEmitted: group.state.timebase,
      onChanged: (t) {
        if (group.state.mergeTimebase(t)) unawaited(group.persist());
      },
    );
    await repo.setAccountAddress(
      'B',
      addressHash: addressHex,
      displayName: name,
    );
    await _applyPropagationSettings();
    // Persisted by the router before it counts a message as handled: a
    // propagation node only deletes its copy after this has returned.
    _router!.inboundPersister = _persistIncoming;
    _routerSubs
      ..add(
        _router!.outboundEvents.listen(
          (e) => _chain(() => _onOutboundEvent(e)),
        ),
      )
      ..add(_router!.peerUpdates.listen(_queuePeer));
    _router!.knownPeers.forEach(_queuePeer);
    applyAnnouncerRole();
  }

  /// A single device always announces; in a group the election
  /// ([GroupAnnouncer]) decides once [startGroupRuntimeIfNeeded] ran.
  void applyAnnouncerRole() {
    if (_runtime == null) setAnnouncer(groupSync || !group.isGroup);
  }

  /// Makes this device the announcer of G (or silent). The announcer alone
  /// announces, answers path requests and syncs the propagation inbox.
  void setAnnouncer(bool on) {
    final r = _router;
    if (r == null) return;
    r.silent = !on;
    _telephone?.destination.silent = !on;
    r.destination.ratchetRotationAllowed = on;
    r.inboxSyncEnabled = on;
  }

  Future<void> _stopRouter() async {
    final phone = _telephone;
    _telephone = null;
    await phone?.close();
    if (!_telephones.isClosed) _telephones.add(null);
    for (final s in _routerSubs) {
      await s.cancel();
    }
    _routerSubs.clear();
    final r = _router;
    if (r != null) {
      _rns?.transport.deregisterDestination(r.destination);
      await r.stop();
    }
    _router = null;
  }

  void _watchInterface(RnsInterface iface) {
    _ifaceSub?.cancel();
    _ifaceSub = iface.stateChanges.listen(_onInterfaceState);
    _onInterfaceState(iface.state);
  }

  void _onInterfaceState(InterfaceState s) {
    final c = switch (s) {
      InterfaceState.online => NodeConnection.online,
      InterfaceState.connecting => NodeConnection.connecting,
      InterfaceState.offline => NodeConnection.offline,
    };
    if (c == _current) return;
    _current = c;
    if (!_connection.isClosed) _connection.add(c);
    if (c == NodeConnection.online) {
      if (announceOnConnect && !_announcedThisConnection) {
        _announcedThisConnection = true;
        unawaited(announce());
      }
    } else {
      _announcedThisConnection = false;
    }
  }

  /// Announces our delivery destination (stamp generation runs off the UI
  /// isolate, so the first announce can take a while).
  Future<void> announce() async {
    await ready;
    try {
      final rt = _runtime;
      if (rt != null) {
        if (rt.isAnnouncer) {
          await rt.sync.announceGroup(router);
          await Future<void>.delayed(const Duration(seconds: 2));
        }
        unawaited(rt.announceDevice());
        unawaited(rt.announcer.nudge());
        unawaited(rt.deviceRouter.syncInbox());
        unawaited(rt.sync.announceHead(ask: true));
        // Make sure every sibling (including ones that were offline when a
        // device joined) learns the current device list.
        unawaited(rt.sync.publishDevices());
        rt.sync.rememberSiblings();
      } else {
        await router.announce();
      }
      final phone = _telephone;
      if (phone != null && !phone.destination.silent) {
        // Python phones (Sideband, MeshChatX, rnphone) find us by this
        unawaited(phone.announce().catchError((Object _) => false));
      }
    } on Object {
      // announce is best effort
    }
  }

  void _chain(Future<void> Function() f) {
    _eventTail = _eventTail.then((_) => f()).catchError((Object _) {});
  }

  /// Announced peers waiting to be written, latest per address. A busy
  /// network announces thousands of peers an hour: one write per announce
  /// backed the event chain up (and held its memory), so they are written
  /// together every [peerFlushDelay].
  final Map<String, LxmPeer> _pendingPeers = {};
  Timer? _peerFlush;
  static Duration peerFlushDelay = const Duration(seconds: 2);

  void _queuePeer(LxmPeer p) {
    _pendingPeers[toHex(p.hash)] = p;
    _peerFlush ??= Timer(peerFlushDelay, () {
      _peerFlush = null;
      _chain(_flushPeers);
    });
  }

  Future<void> _flushPeers() async {
    if (_pendingPeers.isEmpty) return;
    final batch = [..._pendingPeers.values];
    _pendingPeers.clear();
    await repo.upsertPeers([
      for (final p in batch)
        (
          hash: toHex(p.hash),
          displayName: p.displayName,
          stampCost: p.stampCost,
          hops: p.hops,
        ),
    ]);
  }

  /// Waits for all queued event handlers (tests).
  Future<void> flushEvents() async {
    await Future<void>.delayed(Duration.zero);
    _peerFlush?.cancel();
    _peerFlush = null;
    _chain(_flushPeers);
    await _eventTail;
  }

  // ------------------------------------------------------------ propagation

  Future<void> _applyPropagationSettings() async {
    final r = _router!;
    final stored = await repo.getSetting(SettingKeys.propagationNode);
    switch (propagationChoiceOf(stored)) {
      case PropagationChoice.pinned:
        r.setDefaultNode(null);
        r.setPinnedNode(fromHex(stored!.trim().toLowerCase()));
      case PropagationChoice.automatic:
        r.setDefaultNode(null);
        r.setPinnedNode(null);
      case PropagationChoice.defaultNode:
        r.setDefaultNode(fromHex(kDefaultPropagationNode));
        r.setPinnedNode(null);
    }
    // a message the recipient cannot take now always waits on the node:
    // that is what the node is for, not an option
    r.fallbackToPropagation = true;
    final iv = await _intervalSetting();
    r.setSyncInterval(iv == 0 ? null : Duration(minutes: iv));
  }

  Future<int> _intervalSetting() async {
    final v = int.tryParse(
      await repo.getSetting(SettingKeys.propagationInterval) ?? '',
    );
    return v == null || v < 0 ? defaultPropagationIntervalMinutes : v;
  }

  /// Maps the stored setting to a choice. Anything that is not `auto` or a
  /// valid hash (absent, the old "automatic" empty string) is the default.
  static PropagationChoice propagationChoiceOf(String? stored) {
    final v = stored?.trim().toLowerCase();
    if (v == propagationAutoSetting) return PropagationChoice.automatic;
    if (v != null && isValidAddress(v)) return PropagationChoice.pinned;
    return PropagationChoice.defaultNode;
  }

  int _intervalMinutes = defaultPropagationIntervalMinutes;
  Stream<PropagationView>? _propView;

  /// Current propagation state.
  PropagationView get propagation {
    final r = router;
    return PropagationView(
      nodes: r.propagationNodes,
      active: r.activeNode,
      pinned: r.pinnedNode,
      defaultNode: r.defaultNode,
      usingDefault: r.defaultNode != null && r.pinnedNode == null,
      defaultUnreachable:
          r.defaultNode != null && r.isNodeUnreachable(r.defaultNode!),
      progress: r.syncProgress,
      lastSync: r.lastSync,
      fallback: r.fallbackToPropagation,
      intervalMinutes: _intervalMinutes,
    );
  }

  /// Emits whenever nodes, selection, sync progress or settings change.
  Stream<PropagationView> get propagationChanges =>
      _propView ??= router.propagationUpdates.map((_) => propagation);

  /// "Check mail" button: syncs now (also when the periodic sync is off).
  Future<LxmSyncResult> syncMail() async {
    await ready;
    final r = await router.syncInbox();
    await repo.setSetting(
      SettingKeys.propagationLastSync,
      '${r.at.millisecondsSinceEpoch}|${r.error.name}|${r.delivered}',
    );
    return r;
  }

  /// Pins [hashHex] as the propagation node; null = automatic selection
  /// (an explicit choice that overrides the default node).
  Future<void> setPropagationNode(String? hashHex) async {
    final h = hashHex?.trim().toLowerCase();
    final valid = h != null && isValidAddress(h);
    await repo.setSetting(
      SettingKeys.propagationNode,
      valid ? h : propagationAutoSetting,
    );
    await ready;
    router.setDefaultNode(null);
    router.setPinnedNode(valid ? fromHex(h) : null);
    _runtime?.deviceRouter
      ?..setDefaultNode(null)
      ..setPinnedNode(valid ? fromHex(h) : null);
  }

  /// Back to the default node ([kDefaultPropagationNode]).
  Future<void> resetPropagationNode() async {
    await repo.setSetting(SettingKeys.propagationNode, '');
    await ready;
    router.setPinnedNode(null);
    router.setDefaultNode(fromHex(kDefaultPropagationNode));
    _runtime?.deviceRouter
      ?..setPinnedNode(null)
      ..setDefaultNode(fromHex(kDefaultPropagationNode));
  }

  /// Sets the periodic sync interval; 0 turns it off.
  Future<void> setPropagationInterval(int minutes) async {
    await repo.setSetting(SettingKeys.propagationInterval, '$minutes');
    await ready;
    _intervalMinutes = minutes;
    final iv = minutes == 0 ? null : Duration(minutes: minutes);
    router.setSyncInterval(iv);
    _runtime?.deviceRouter.setSyncInterval(iv);
    router.setPinnedNode(router.pinnedNode); // notifies listeners
  }

  // ------------------------------------------------------------------ settings

  /// Changes the display name and re-announces.
  Future<void> setDisplayName(String name) async {
    final n = name.trim();
    await group.setDisplayName(n);
    await repo.setAccountAddress('B', displayName: n);
    await ready;
    router.setDisplayName(n);
    unawaited(announce());
  }

  /// Persists the server and reconnects the interface to it.
  Future<void> setServer(String host, int port) async {
    await repo.setSetting(SettingKeys.serverHost, host.trim());
    await repo.setSetting(SettingKeys.serverPort, '$port');
    await ready;
    final rns = _rns!;
    final old = _iface;
    if (old != null) {
      await rns.transport.removeInterface(old);
      await old.stop();
    }
    final i = interfaceFactory(host.trim(), port);
    _iface = i;
    await rns.addInterface(i);
    _watchInterface(i);
  }

  // ------------------------------------------------------- extra interfaces

  final List<RnsInterface> _extra = [];
  final Map<RnsInterface, StreamSubscription<InterfaceState>> _extraSubs = {};

  /// Attaches another interface (the LoRa RNode) next to the TCP one:
  /// Transport uses all of them. Announces our address once whenever it
  /// comes online, so peers in radio range learn us.
  Future<void> addInterface(RnsInterface i) async {
    await ready;
    if (_extra.contains(i)) return;
    _extra.add(i);
    await _rns!.addInterface(i);
    _extraSubs[i] = i.stateChanges.listen((s) {
      if (s == InterfaceState.online) unawaited(announce());
    });
  }

  /// Detaches an interface added with [addInterface] (does not stop it).
  Future<void> removeInterface(RnsInterface i) async {
    if (!_extra.remove(i)) return;
    await _extraSubs.remove(i)?.cancel();
    await _rns?.transport.removeInterface(i);
  }

  /// `lora` for traffic over an RNode, `tcp` otherwise.
  static String transportOf(RnsInterface? i) =>
      i is RNodeInterface ? 'lora' : 'tcp';

  bool get _anyExtraOnline => _extra.any((i) => i.online);

  // -------------------------------------------------------------- device group

  /// Opens a pairing window: the returned host exposes the QR text
  /// (`invite.encode()`); [confirm] shows the code and asks the user.
  Future<PairingHost> startPairing({
    required Future<bool> Function(PairingRequest) confirm,
    void Function(GroupDevice)? onPaired,
  }) async {
    await ready;
    final host = await group.startPairing(
      rns,
      groupDestination: router.destination,
      confirm: confirm,
      onPaired: (d) {
        _afterPaired();
        onPaired?.call(d);
      },
    );
    unawaited(host.announce().catchError((Object _) => false));
    return host;
  }

  void _afterPaired() => unawaited(() async {
    await startGroupRuntimeIfNeeded();
    _runtime?.sync.rememberSiblings();
    await _runtime?.sync.publishDevices();
  }());

  /// Reverse pairing, this device is in the group: brings it to the new
  /// device that shows [request] (a scanned `kestrel-join:` QR).
  Future<GroupDevice> inviteDevice(
    JoinRequest request, {
    required Future<bool> Function(PairingRequest) confirm,
  }) async {
    await ready;
    return group.inviteDevice(
      rns,
      request,
      groupDestination: router.destination,
      confirm: confirm,
      onPaired: (_) => _afterPaired(),
    );
  }

  /// Reverse pairing, this is the new device: the returned host exposes the
  /// QR text (`request.encode()`); [confirm] shows the code. Pass its
  /// [JoinRequestHost.result] to [finishJoin].
  Future<JoinRequestHost> openJoinRequest({
    required Future<bool> Function(String code) confirm,
  }) async {
    await ready;
    final host = await group.openJoinRequest(rns, confirm: confirm);
    unawaited(host.announce().catchError((Object _) => false));
    return host;
  }

  /// Adopts the group a member brought ([openJoinRequest]).
  Future<void> finishJoin(PairingResult result) async {
    await _adoptGroup(result.bundle);
    await _runtime?.backfill.start(from: result.host?.id);
  }

  /// Joins the group of the device that shows [invite]. On success this
  /// device uses the group identity G from now on: its old chats become
  /// read-only history labelled with this device's name, the old identity B
  /// is retired (kept only as the legacy bridge key until the bridge knows
  /// the device key).
  Future<void> joinGroup(
    PairingInvite invite, {
    required void Function(String code) onCode,
    required Future<bool> Function(String code) confirm,
  }) async {
    await ready;
    final result = await PairingClient.join(
      rns,
      group.deviceIdentity,
      invite,
      name: group.self.name,
      platform: platformId(),
      onCode: onCode,
      confirm: confirm,
    );
    await _adoptGroup(result.bundle);
    // the new device receives the group's existing history from the host
    await _runtime?.backfill.start(from: result.host?.id);
  }

  /// A sibling changed the address: this device moves to the new G, keeps the
  /// old chats as history and stops answering for the old G. The announcer
  /// re-announces the new G once the election ran again.
  Future<void> _adoptIdentity(IdentityChange c) async {
    if (_stopped) return;
    final fresh = await group.applyIdentity(c);
    await _swapIdentity(fresh, ratchets: c.ratchets, stamp: c.stamp);
  }

  Future<void> _adoptGroup(PairingBundle b) async {
    // unsent messages of the old identity cannot be sent as G
    final own = await repo.chats(accountIdentity: 'B');
    for (final c in own) {
      if (c.peerHash != null) {
        await cancelOutboundHashes(
          await repo.unsentHashes(c.peerHash!, 1 << 52),
        );
      }
    }
    final oldId = toHex(identity.hash);
    final bridgePaired =
        (await repo.getSetting(SettingKeys.bridgePubkey))?.isNotEmpty ?? false;
    await repo.retireOwnHistory(oldId, group.self.name);
    await group.applyJoin(b, bridgePaired: bridgePaired);
    await _swapIdentity(
      group.groupIdentity,
      ratchets: b.ratchets,
      stamp: b.stamp,
    );
  }

  /// Replaces the running router by one for [id].
  Future<void> _swapIdentity(
    Identity id, {
    List<RatchetEntry> ratchets = const [],
    Uint8List? stamp,
  }) async {
    await _stopRuntime();
    await _stopRouter();
    _identity = id;
    await _startRouter(
      id,
      group.displayName.isEmpty ? null : group.displayName,
    );
    if (ratchets.isNotEmpty) {
      await router.destination.mergeRatchets(ratchets);
    }
    if (stamp != null) {
      await rns.transport.importStamp(router.destination, stamp);
    }
    final b = bridge;
    if (b != null) {
      // the connection holds the old router: reconnect with the new one
      try {
        await b.stop();
        await b.start();
      } on Object {
        // the bridge reconnects on its own schedule
      }
    }
    await startGroupRuntimeIfNeeded();
    unawaited(announce());
  }

  /// Leaves the group: tells the other devices (they remove this one and
  /// keep everything), then starts over with a new address and without the
  /// group's chats and history. A device alone in its group has nothing to
  /// leave.
  Future<void> leaveGroup() async {
    await ready;
    if (!group.isGroup) return;
    final rt = _runtime;
    if (rt != null) {
      try {
        await rt.sync.leave();
      } on Object {
        // the others can still remove this device by hand
      }
    }
    await _startOver();
  }

  bool _startingOver = false;

  Future<void> _startOver({String? removedBy}) async {
    if (_startingOver) return;
    _startingOver = true;
    try {
      final by = removedBy == null
          ? null
          : group.state.devices[removedBy]?.name ?? removedBy;
      await _stopRuntime();
      // unsent messages of the group address are never sent from here
      for (final c in await repo.chats(accountIdentity: 'B')) {
        if (c.peerHash != null) {
          await cancelOutboundHashes(
            await repo.unsentHashes(c.peerHash!, 1 << 52),
          );
        }
      }
      final bridgePaired =
          (await repo.getSetting(SettingKeys.bridgePubkey))?.isNotEmpty ??
          false;
      if (bridgePaired) {
        try {
          await bridge?.forget();
        } on Object {
          // the bridge belongs to the group: its settings go either way
        }
      }
      await repo.wipeGroupData();
      await group.startOver();
      await _swapIdentity(group.groupIdentity);
      if (!_groupLeft.isClosed) _groupLeft.add(GroupLeft(removedBy: by));
    } finally {
      _startingOver = false;
    }
  }

  /// Removes another device from the group: it stops receiving syncs and the
  /// sync key rotates. It still holds G; offer [changeAddress] afterwards.
  Future<GroupDevice?> removeDevice(String id) async {
    final rt = _runtime;
    if (rt != null) {
      final d = await rt.sync.removeDevice(id);
      if (d != null) await group.persist();
      return d;
    }
    return group.removeDevice(id);
  }

  DateTime? _lastCatchUp;

  /// Catches up with the other devices of the group in both directions:
  /// fresh paths, our device announce and presence, the device and group
  /// inboxes on the propagation node, and a head exchange with every sibling
  /// (each side then asks the other for the records it misses). Cheap: no
  /// history is re-sent. Runs on "Sync now" and when the app returns to the
  /// foreground (a phone misses everything while suspended, and its socket
  /// may have died without an offline event). At most every 15 s unless
  /// [force].
  Future<void> catchUp({bool force = false}) async {
    await ready;
    final rt = _runtime;
    if (rt == null) {
      unawaited(router.syncInbox());
      return;
    }
    final now = DateTime.now();
    final last = _lastCatchUp;
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastCatchUp = now;
    await rt.announceDevice(immediate: true);
    unawaited(rt.announcer.nudge());
    await rt.ensureSiblingPaths();
    unawaited(rt.pumpBrowser());
    unawaited(rt.deviceRouter.syncInbox());
    // only the elected device may fetch the group inbox (the node deletes a
    // message after the first download)
    if (rt.isAnnouncer) unawaited(router.syncInbox());
    unawaited(rt.sync.announceHead(ask: true));
    rt.sync.rememberSiblings();
  }

  /// Saves state that is written lazily (learned destinations). Called when
  /// the app goes to the background, where the OS may end it without notice.
  Future<void> persist() async {
    try {
      await _rns?.transport.flush();
    } on Object {
      // best effort
    }
  }

  /// Raw 64-byte RNS private key of the main identity G (compatible with
  /// MeshChatX, rettui and Python RNS).
  Uint8List exportGroupKeyBytes() =>
      Uint8List.fromList(group.groupIdentity.privateKey!);

  /// Parses an RNS identity key from either a 64-byte raw key file or a
  /// 128-char hex string. Throws [FormatException] when invalid.
  static Future<Identity> parseImportedKey(List<int> raw) async {
    if (raw.length == 64) {
      return Identity.fromPrivateKey(Uint8List.fromList(raw));
    }
    final text = utf8.decode(raw, allowMalformed: true).trim();
    if (RegExp(r'^[0-9a-fA-F]{128}$').hasMatch(text)) {
      return Identity.fromPrivateKey(fromHex(text));
    }
    throw const FormatException('Expected a 64-byte RNS identity key');
  }

  /// "Change address": a new group identity G, announced, with an LXMF notice
  /// ("my new address is ...") from the old G to recent contacts. Old chats
  /// stay. Returns how many contacts were notified (delivery or hand-over to
  /// the network within [noticeTimeout]).
  Future<int> changeAddress({
    int maxContacts = 50,
    Duration noticeTimeout = const Duration(seconds: 30),
  }) async {
    await ready;
    return _switchGroupIdentity(
      await Identity.generate(),
      notifyContacts: true,
      maxContacts: maxContacts,
      noticeTimeout: noticeTimeout,
    );
  }

  /// Imports [fresh] as the group identity G and propagates it to all paired
  /// devices instead of the current main identity.
  Future<int> importGroupIdentity(
    Identity fresh, {
    bool notifyContacts = false,
    int maxContacts = 50,
    Duration noticeTimeout = const Duration(seconds: 30),
  }) async {
    await ready;
    return _switchGroupIdentity(
      fresh,
      notifyContacts: notifyContacts,
      maxContacts: maxContacts,
      noticeTimeout: noticeTimeout,
    );
  }

  Future<int> _switchGroupIdentity(
    Identity fresh, {
    required bool notifyContacts,
    int maxContacts = 50,
    Duration noticeTimeout = const Duration(seconds: 30),
  }) async {
    final oldHash = toHex(identity.hash);
    final newHex = toHex(LXMessage.deliveryHash(fresh));
    var ok = 0;
    if (notifyContacts) {
      final chats = [...await repo.chats(accountIdentity: 'B')]
        ..sort((a, b) => (b.lastTs ?? 0).compareTo(a.lastTs ?? 0));
      final text = addressChangeNotice(newHex, name: group.displayName);
      final sent = <LxmOutbound>[];
      for (final c in chats) {
        final p = c.peerHash;
        if (p == null || c.kind != 'lxmf') continue;
        if (sent.length >= maxContacts) break;
        sent.add(
          await router.send(
            destinationHash: fromHex(p),
            content: text,
            method: LxmfMethod.opportunistic,
          ),
        );
      }
      await Future.wait([
        for (final o in sent)
          o.done
              .timeout(noticeTimeout)
              .then((h) {
                if (h.state == LxmState.delivered || h.state == LxmState.sent) {
                  ok++;
                }
              })
              .catchError((Object _) {}),
      ]);
    }
    await group.replaceGroupIdentity(fresh);
    final ratchets = <RatchetEntry>[];
    await _swapIdentity(fresh);
    // move the other devices: the new key, name, ratchets and stamp (sent by
    // this device only; the notice above also went out once, from the old G)
    final rt = _runtime;
    if (rt != null) {
      ratchets.addAll(router.destination.exportRatchets());
      await rt.sync.publishIdentity(
        IdentityChange(
          privateKey: fresh.privateKey!,
          gen: group.state.identityGen,
          replaces: oldHash,
          name: group.displayName,
          nameRev: group.state.nameRev,
          ratchets: ratchets,
          stamp: await rns.transport.exportStamp(router.destination),
          timebase: group.state.timebase,
        ),
      );
    }
    return ok;
  }

  // ------------------------------------------------------------------ chats

  /// Resolves the conversation with [peerHashHex] under account B, or under
  /// account A when [identity] is `'A'` (bridge mode only). Never stores
  /// anything: when no chat exists yet the result is a draft (see
  /// [ChatTarget.isDraft]); the first [sendToPeer] creates the chat.
  Future<ChatTarget> openChat(
    String peerHashHex, {
    String? name,
    String identity = 'B',
  }) async {
    final h = peerHashHex.trim().toLowerCase();
    if (identity == 'A') {
      final b = bridge;
      if (b == null) throw StateError('bridge is not available');
      return b.openAChat(h, name: name);
    }
    return ChatTarget(
      chatId: await repo.findChatId('B', h),
      identity: 'B',
      peer: h,
      name: name,
    );
  }

  /// Sends the first (or any) message to [t]'s peer. For a draft the chat row,
  /// the message and its outbox entry are created in one transaction. Returns
  /// chat and message ids.
  Future<({int chatId, int messageId})> sendToPeer(
    ChatTarget t,
    String text, {
    bool viaNode = false,
  }) async {
    await ready;
    if (t.identity == 'A') {
      final b = bridge;
      if (b == null) throw StateError('bridge is not available');
      return b.sendToPeer(t.peer, text, name: t.name);
    }
    final ids = await _sendB(
      chatId: t.chatId,
      peer: t.peer,
      title: t.name,
      text: text,
      viaNode: viaNode,
    );
    return ids;
  }

  /// Cancels queued messages in the LXMF router (no-op while it is down).
  Future<void> cancelOutboundHashes(List<String> hashes) async {
    if (!isRunning) return;
    for (final h in hashes) {
      try {
        await router.cancel(fromHex(h));
      } on Object {
        // already gone
      }
    }
  }

  /// Unsent messages that deleting [chatIds] would cancel.
  Future<int> unsentCount(Iterable<int> chatIds) => repo.unsentCount(chatIds);

  /// Why [chatIds] cannot be deleted right now (`null` = they can):
  /// `delete_a_offline` / `delete_a_upstream` (MeshChatX down) /
  /// `delete_a_old_bridge` for account A chats,
  /// `delete_remote_no_vault` for chats of other devices.
  Future<String?> deleteBlockReason(Iterable<int> chatIds) async {
    var a = false;
    var remote = false;
    for (final id in chatIds) {
      if (isRemoteId(id)) {
        final c = await repo.remoteChat(id);
        // histories of this very device (retired identity B) need no vault
        if (c?.remoteDeviceId == null ||
            !await repo.isLegacyDevice(c!.remoteDeviceId!)) {
          remote = true;
        }
      } else if ((await repo.chat(id))?.accountIdentity == 'A') {
        a = true;
      }
    }
    final b = bridge;
    if (a) {
      if (b == null || !(b.api?.linkUp ?? false)) return 'delete_a_offline';
      if (!b.upstreamOk) return 'delete_a_upstream';
      if (!b.canDeleteChat) return 'delete_a_old_bridge';
    }
    if (remote && !(b?.vault.canDeleteRemote ?? false)) {
      return 'delete_remote_no_vault';
    }
    return null;
  }

  /// Deletes chats of every kind (the confirmation was shown by the UI):
  ///  * B chats of this device: hard delete here, unsent messages cancelled;
  ///    a `delete_chat` vault blob lets the other devices drop their copy;
  ///  * A chats: deleted in MeshChatX through the bridge for all devices;
  ///  * read-only chats of another device: deleted on every device, the
  ///    owner included (vault blob naming it as `owner_device`).
  /// Throws before changing anything when [deleteBlockReason] is non-null.
  Future<void> deleteChats(Iterable<int> chatIds) async {
    final ids = chatIds.toSet();
    if (await deleteBlockReason(ids) != null) {
      throw StateError('chats cannot be deleted now');
    }
    final a = <int>[];
    final own = <int>[];
    final remote = <int>[];
    for (final id in ids) {
      if (isRemoteId(id)) {
        remote.add(id);
        continue;
      }
      final c = await repo.chat(id);
      if (c == null || c.kind != 'lxmf') continue;
      (c.accountIdentity == 'A' ? a : own).add(id);
    }
    for (final id in own) {
      final c = await repo.chat(id);
      if (c?.peerHash != null && isRunning) {
        await cancelOutboundHashes(
          await repo.unsentHashes(c!.peerHash!, 1 << 52),
        );
      }
    }
    final deleted = await repo.deleteChats(own);
    for (final d in deleted) {
      if (d.peerHash != null) {
        unawaited(
          _runtime?.publishDelete(
                d.peerHash!,
                DateTime.now().millisecondsSinceEpoch,
              ) ??
              Future<void>.value(),
        );
      }
    }
    for (final id in remote) {
      final c = await repo.remoteChat(id);
      if (c?.remoteDeviceId == null || c?.peerHash == null) continue;
      final legacy = await repo.isLegacyDevice(c!.remoteDeviceId!);
      await repo.removeVaultHistory(
        c.remoteDeviceId!,
        c.peerHash!,
        uploadDelete: !legacy || (bridge?.vault.canDeleteRemote ?? false),
      );
    }
    Object? failure;
    for (final id in a) {
      try {
        await bridge!.deleteAChat(id);
      } on Object catch (e) {
        failure ??= e;
      }
    }
    if (failure != null) throw failure;
  }

  static final _hexHash = RegExp(r'^[0-9a-fA-F]{32}$');

  Future<void> deleteMessage(MessageRow message) async {
    final keys = await repo.deleteMessage(message.id);
    for (final hash in keys) {
      if (message.senderIdentity == 'B') await _cancelMessagePackets(hash);
      await _runtime?.publishMessageDeletion(message.senderIdentity, hash);
    }
  }

  Future<void> _cancelMessagePackets(String hash) async {
    if (!isRunning) return;
    await cancelOutboundHashes([
      hash,
      for (final packet in router.pending)
        if (packet.tag == '$reactionTag$hash') toHex(packet.hash),
    ]);
  }

  // Successive taps must see the selection written by the previous tap.
  Future<void> _reactionTail = Future<void>.value();

  Future<void> toggleReaction(MessageRow message, String emoji) {
    final result = _reactionTail.then((_) => _toggleReaction(message, emoji));
    _reactionTail = result.catchError((Object _) {});
    return result;
  }

  Future<void> _toggleReaction(MessageRow message, String emoji) async {
    await ready;
    final target = message.lxmfHash;
    final chat = await repo.chat(message.chatId);
    if (target == null ||
        target.length != 64 ||
        chat?.peerHash == null ||
        await repo.message(message.id) == null) {
      throw StateError('message cannot receive reactions');
    }
    final peer = chat!.peerHash!;
    if (chat.accountIdentity == 'A') {
      final service = bridge;
      if (service == null) throw StateError('bridge is not available');
      return service.addReaction(peer, target, emoji);
    }
    final reactions = (await repo.chatReactions(peer))[target] ?? [];
    final removed = reactions.any((r) => r.mine && r.emoji == emoji);
    final sent = await router.send(
      destinationHash: fromHex(peer),
      content: '',
      fields: reactionFields((target: target, emoji: emoji, removed: removed)),
      tag: '$reactionTag$target',
    );
    final event = _reactionEvent(sent.message, peer, (
      target: target,
      emoji: emoji,
      removed: removed,
    ), outgoing: true);
    if (await repo.applyReaction(event, pending: !sent.state.terminal)) {
      // On loopback the proof can arrive while SQLite is writing the reaction.
      // The outbound event may have had no row to update yet.
      if (sent.state.terminal ||
          (sent.state == LxmState.sent &&
              sent.method == LxmfMethod.propagated)) {
        await repo.reactionDelivered(toHex(sent.hash));
      }
      await _runtime?.publishReaction(event);
    }
  }

  Map<String, Object?> _reactionEvent(
    LXMessage message,
    String peer,
    WireReaction reaction, {
    bool outgoing = false,
  }) => {
    'peer': peer,
    'target': reaction.target,
    'emoji': reaction.emoji,
    'removed': reaction.removed,
    'outgoing': outgoing,
    'ts': (message.timestamp! * 1000000).round(),
    'event': toHex(message.hash!),
  };

  /// True if [s] is a 16 byte hash in hex (an LXMF address).
  static bool isValidAddress(String s) => _hexHash.hasMatch(s.trim());

  // ------------------------------------------------------------------ sending

  /// Sends [text] in [chatId] from identity B. The message and its outbox
  /// entry (frozen sender and route) are written before anything touches the
  /// network, so nothing is lost if the app dies or the network is down.
  ///
  /// With [viaNode] the message goes straight to the propagation node
  /// ("send via node") instead of trying the recipient first.
  Future<int> sendMessage(
    int chatId,
    String text, {
    bool viaNode = false,
    MessageRow? replyTo,
  }) async {
    await ready;
    final chat = await repo.chat(chatId);
    if (chat == null || chat.peerHash == null) {
      throw StateError('unknown chat');
    }
    if (replyTo != null && replyTo.chatId != chatId) {
      throw ArgumentError('reply must target the same chat');
    }
    final original = replyTo?.text ?? '';
    final quote = replyExcerpt(splitQuotedReply(original)?.body ?? original);
    final displayText = quotedReplyText(quote, text);
    if (chat.accountIdentity != 'B') {
      final b = bridge;
      if (b == null) throw StateError('bridge is not available');
      return b.sendMessage(chatId, displayText);
    }
    final hash = replyTo?.lxmfHash;
    final nativeReply =
        hash != null &&
        hash.length == 64 &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(hash);
    return (await _sendB(
      chatId: chatId,
      peer: chat.peerHash!,
      text: displayText,
      wireText: nativeReply ? text : null,
      fields: nativeReply
          ? {
              LxmfField.replyTo: fromHex(hash),
              if (quote.isNotEmpty)
                LxmfField.replyQuote: Uint8List.fromList(utf8.encode(quote)),
            }
          : null,
      viaNode: viaNode,
    )).messageId;
  }

  /// Queues files in an existing direct LXMF chat. The file names act as a
  /// readable fallback on clients that only display the message body.
  Future<int> sendAttachments(
    int chatId,
    List<MessageAttachment> files, {
    String caption = '',
  }) async {
    final attachments = List<MessageAttachment>.of(files);
    final fields = encodeFileAttachments(attachments);
    await ready;
    final chat = await repo.chat(chatId);
    final peer = chat?.peerHash;
    if (chat != null && chat.accountIdentity == 'A' && chat.kind == 'lxmf') {
      final b = bridge;
      if (b == null) throw StateError('bridge is not available');
      return b.sendAttachments(chatId, attachments, caption: caption);
    }
    if (chat == null ||
        chat.accountIdentity != 'B' ||
        chat.kind != 'lxmf' ||
        chat.isRemote ||
        peer == null) {
      throw StateError('attachments require a direct LXMF chat');
    }
    if (_current != NodeConnection.online &&
        attachments.any((file) => file.kind == AttachmentKind.photo)) {
      throw const AttachmentFastLinkRequired();
    }
    return (await _sendB(
      chatId: chatId,
      peer: peer,
      text: caption.trim().isEmpty
          ? attachments.map((file) => '📎 ${file.name}').join('\n')
          : caption,
      fields: fields,
      attachments: attachments,
    )).messageId;
  }

  /// Writes [text] to [t]'s peer as a paper message: an `lxm://` link that
  /// fits one QR code and only the peer can read (LXMF PAPER). It goes into
  /// the chat (created for a draft) as written to paper; nothing is sent
  /// over the network. Throws [PaperRecipientUnknown] while the peer's key
  /// is not known (it never announced) and [PaperTooLong] above one QR code.
  Future<({String uri, int chatId})> writePaperMessage(
    ChatTarget t,
    String text,
  ) async {
    if (t.identity != 'B') {
      throw StateError('paper messages go from our own address');
    }
    await ready;
    final peer = t.peer;
    final recipient = rns.transport.recallIdentity(fromHex(peer));
    if (recipient == null) throw const PaperRecipientUnknown();
    final LxmPaper paper;
    try {
      paper = await router.paperMessage(recipient: recipient, content: text);
    } on StateError {
      throw const PaperTooLong();
    }
    final chatId =
        t.chatId ?? await repo.findOrCreateChat('B', peer, title: t.name);
    final hash = toHex(paper.hash);
    final at = DateTime.now();
    await repo.insertPaperMessage(
      chatId: chatId,
      lxmfHash: hash,
      text: text,
      ts: at,
    );
    unawaited(
      _runtime?.publishMessage(
            hash: hash,
            peer: peer,
            peerName: t.name,
            incoming: false,
            text: text,
            tsMs: at.millisecondsSinceEpoch,
            state: MsgStatus.sent,
          ) ??
          Future<void>.value(),
    );
    return (uri: paper.uri, chatId: chatId);
  }

  /// Moves a live location: sends [fix] to [chatId]'s peer as telemetry
  /// only (no text, like Sideband's updates, which it shows on its map
  /// without a notification) and updates the location of [messageId], the
  /// bubble that started the sharing, instead of adding a new one. Updates
  /// are not retried or sent through a propagation node: the next one
  /// replaces a lost one.
  Future<void> sendLocationUpdate(int chatId, int messageId, GeoFix fix) async {
    await ready;
    final chat = await repo.chat(chatId);
    final peer = chat?.peerHash;
    if (chat == null || chat.accountIdentity != 'B' || peer == null) return;
    final bytes = encodeTelemetry(fix);
    await repo.replaceLocation(messageId, bytes);
    await router.send(
      destinationHash: fromHex(peer),
      content: '',
      fields: {LxmfField.telemetry: bytes},
      fallback: false,
    );
  }

  /// Reads a paper message (`lxm://`, from a QR code or pasted) into its
  /// chat like any received message.
  Future<LxmPaperResult> readPaperMessage(String uri) async {
    await ready;
    return router.ingestPaperUri(uri);
  }

  /// Sends [files] to [t]'s peer; for a draft (no chat row yet) the row is
  /// created with the message, like [sendToPeer]. Returns chat and message ids.
  Future<({int chatId, int messageId})> sendAttachmentsToPeer(
    ChatTarget t,
    List<MessageAttachment> files, {
    String caption = '',
  }) async {
    final id = t.chatId;
    if (id != null) {
      final messageId = await sendAttachments(id, files, caption: caption);
      return (chatId: id, messageId: messageId);
    }
    if (t.identity != 'B') {
      throw StateError('attachments to a new chat need our own address');
    }
    final attachments = List<MessageAttachment>.of(files);
    await ready;
    if (_current != NodeConnection.online &&
        attachments.any((file) => file.kind == AttachmentKind.photo)) {
      throw const AttachmentFastLinkRequired();
    }
    return _sendB(
      peer: t.peer,
      title: t.name,
      text: caption.trim().isEmpty
          ? attachments.map((file) => '📎 ${file.name}').join('\n')
          : caption,
      fields: encodeFileAttachments(attachments),
      attachments: attachments,
    );
  }

  /// Fetches the bytes of attachment [position] of message [messageId]
  /// from the device of the group that has them. False when no sibling is
  /// online or none had them.
  Future<bool> downloadAttachment(int messageId, int position) async {
    final rt = _runtime;
    final hash = (await repo.message(messageId))?.lxmfHash;
    if (rt == null || hash == null) return false;
    return rt.fetchAttachment(hash, position);
  }

  Future<({int messageId, int chatId})> _sendB({
    int? chatId,
    required String peer,
    String? title,
    required String text,
    String? wireText,
    Map<Object?, Object?>? fields,
    bool viaNode = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    final method = viaNode ? LxmfMethod.propagated : LxmfMethod.opportunistic;
    final ids = await repo.insertOutgoing(
      identity: 'B',
      chatId: chatId,
      newChatTitle: title,
      destinationHash: peer,
      text: text,
      route: _routeName(method),
      attachments: attachments,
      transport: _current == NodeConnection.online
          ? 'tcp'
          : (_anyExtraOnline ? 'lora' : 'none'),
    );
    final o = await router.send(
      destinationHash: fromHex(peer),
      content: wireText ?? text,
      fields: fields,
      method: method,
      tag: '${ids.outboxId}',
    );
    await repo.updateMessage(
      ids.messageId,
      lxmfHash: toHex(o.hash),
      route: _routeName(o.method),
    );
    unawaited(
      _runtime?.publishMessage(
            hash: toHex(o.hash),
            peer: peer,
            incoming: false,
            text: text,
            tsMs: DateTime.now().millisecondsSinceEpoch,
            route: _routeName(o.method),
            state: MsgStatus.sent,
            withAttachments: attachments.isNotEmpty,
          ) ??
          Future<void>.value(),
    );
    return (messageId: ids.messageId, chatId: ids.chatId);
  }

  static String _routeName(int method) => switch (method) {
    LxmfMethod.direct => 'direct',
    LxmfMethod.propagated => 'propagated',
    // paper messages have no route of their own in the database: read in
    // like a single packet
    _ => 'opportunistic',
  };

  // ------------------------------------------------------------------ events

  /// Stores an inbound message. Throws on any real failure so the router
  /// does not acknowledge it to a propagation node; an already stored message
  /// (same LXMF hash) counts as persisted.
  Future<void> _persistIncoming(LxmReceived r) async {
    final m = r.message;
    // Service messages from the bridge (LXMF fallback) are not chat messages.
    if (bridge?.handleLxmf(m) ?? false) return;
    final hash = toHex(m.hash!);
    if (await repo.hasMessageHash('B', hash) ||
        await repo.isMessageDeleted('B', hash)) {
      return;
    }
    final peerHex = toHex(m.sourceHash);
    final reaction = readReaction(m.fields);
    if (reaction != null) {
      if (!m.signatureValidated ||
          m.timestamp == null ||
          !m.timestamp!.isFinite) {
        return;
      }
      final event = _reactionEvent(m, peerHex, reaction);
      if (await repo.applyReaction(event)) {
        await _runtime?.publishReaction(event);
      }
      return;
    }
    final tsMs =
        ((m.timestamp ?? DateTime.now().millisecondsSinceEpoch / 1000) * 1000)
            .round();
    // a late copy of a message from a chat the user deleted (an offline
    // sibling or the propagation node catching up) stays deleted
    final cut = await repo.groupTombstone(peerHex);
    if (cut != null && tsMs <= cut) return;
    final peer = router.peer(m.sourceHash);
    final chatId = await repo.findOrCreateChat(
      'B',
      peerHex,
      title: peer?.displayName,
    );
    final reply = m.signatureValidated ? readReply(m.fields) : null;
    var quote = reply?.quote ?? '';
    if (reply != null && quote.isEmpty) {
      final original =
          await repo.messageTextByHash(chatId, reply.target) ?? '…';
      quote = replyExcerpt(splitQuotedReply(original)?.body ?? original);
    }
    final attachments = m.signatureValidated
        ? readFileAttachments(m.fields)
        : const <MessageAttachment>[];
    final body = m.contentAsString;
    // a live location update (telemetry only, from Kestrel or Sideband)
    // moves the newest location bubble of the last [liveLocationWindow]
    // instead of adding one per update
    if (body.trim().isEmpty &&
        m.title.isEmpty &&
        reply == null &&
        attachments.length == 1 &&
        attachments.single.kind == AttachmentKind.location) {
      final live = await repo.liveLocationMessage(
        chatId,
        outgoing: false,
        since: DateTime.now().subtract(liveLocationWindow),
      );
      if (live != null) {
        await repo.replaceLocation(live, attachments.single.bytes);
        return;
      }
    }
    final text = quotedReplyText(
      quote,
      body.isEmpty && attachments.isNotEmpty
          ? attachments.map(attachmentFallbackText).join('\n')
          : body,
    );
    final id = await repo.insertIncoming(
      identity: 'B',
      chatId: chatId,
      lxmfHash: hash,
      text: text,
      title: m.title.isEmpty ? null : m.titleAsString,
      ts: DateTime.fromMillisecondsSinceEpoch(tsMs),
      route: _routeName(r.method),
      transport: transportOf(r.interface),
      signatureValid: m.signatureValidated,
      attachments: attachments,
    );
    if (id < 0) return;
    // forward to the siblings (the receiver dedupes by message hash)
    final rt = _runtime;
    if (rt != null) {
      final ts =
          ((m.timestamp ?? DateTime.now().millisecondsSinceEpoch / 1000) * 1000)
              .round();
      await rt.publishMessage(
        hash: hash,
        peer: peerHex,
        peerName: peer?.displayName,
        incoming: true,
        text: text,
        title: m.title.isEmpty ? null : m.titleAsString,
        tsMs: ts,
        route: _routeName(r.method),
        withAttachments: attachments.isNotEmpty,
      );
    }
  }

  Future<void> _onOutboundEvent(LxmOutboundEvent e) async {
    final tag = e.tag;
    if (tag != null && tag.startsWith(reactionTag)) {
      if (e.stage == 'ready' &&
          await repo.isMessageDeleted('B', tag.substring(reactionTag.length))) {
        await router.cancel(e.hash);
      }
      if (e.state.terminal || e.stage == 'propagated') {
        await repo.reactionDelivered(toHex(e.hash));
      }
      return;
    }
    if (e.tag?.startsWith(_relayTag) ?? false) return _onRelayEvent(e);
    final oid = int.tryParse(e.tag ?? '');
    if (oid == null) return;
    final ob = await repo.outbox(oid);
    if (ob == null) {
      if (e.stage == 'ready') await router.cancel(e.hash);
      return;
    }
    if (e.stage == 'ready') unawaited(_maybeRelay(e.hash, ob.messageId));
    // a sibling already delivered it (relayed over LoRa): never step back
    if ((await repo.message(ob.messageId))?.status == MsgStatus.delivered &&
        e.state != LxmState.delivered) {
      if (e.stage != 'queued') {
        await repo.addLog(ob.messageId, e.stage, detail: e.error, at: e.at);
      }
      return;
    }
    final status = switch (e.state) {
      LxmState.generating || LxmState.outbound => MsgStatus.queued,
      LxmState.sending => MsgStatus.sending,
      LxmState.sent => MsgStatus.sent,
      LxmState.delivered => MsgStatus.delivered,
      _ => MsgStatus.failed,
    };
    final onWire =
        e.state == LxmState.sent ||
        e.state == LxmState.sending ||
        e.state == LxmState.delivered;
    await repo.updateMessage(
      ob.messageId,
      lxmfHash: toHex(e.hash),
      status: status,
      route: _routeName(e.method),
      transport: onWire ? transportOf(e.interface) : null,
      error: e.error,
    );
    if (_runtime != null &&
        (status == MsgStatus.delivered || status == MsgStatus.failed)) {
      final msg = await repo.message(ob.messageId);
      final chat = msg == null ? null : await repo.chat(msg.chatId);
      if (msg != null && chat?.peerHash != null) {
        unawaited(
          _runtime!.publishMessage(
            hash: toHex(e.hash),
            peer: chat!.peerHash!,
            incoming: false,
            text: msg.text,
            tsMs: msg.ts,
            state: status,
          ),
        );
      }
    }
    // The creation of the outbox row already logged "queued".
    if (e.stage != 'queued') {
      await repo.addLog(ob.messageId, e.stage, detail: e.error, at: e.at);
    }
  }

  // ------------------------------------------------------------ LoRa relay

  static const _relayTag = 'relay:';

  /// How long a device without a radio waits for a path to the recipient
  /// before it hands the message to a sibling that has LoRa.
  static Duration relayPathWait = const Duration(seconds: 6);
  final Set<String> _relayed = {};
  final Map<String, LxmOutbound> _relaying = {};

  /// This device has no radio and no path to the recipient, but a sibling
  /// has LoRa online: hand it the packed message to send too. The bytes are
  /// the same, so the recipient dedupes whichever copy arrives second.
  Future<void> _maybeRelay(Uint8List hash, int messageId) async {
    final rt = _runtime;
    final rns = _rns;
    if (rt == null || rns == null || _anyExtraOnline) return;
    final h = toHex(hash);
    if (_relayed.contains(h)) return;
    LxmOutbound? o;
    for (final p in router.pending) {
      if (toHex(p.hash) == h) o = p;
    }
    if (o == null || o.method == LxmfMethod.propagated) return;
    final dest = o.message.destinationHash;
    if (!rns.transport.hasPath(dest)) {
      await rns.transport
          .awaitPath(dest, timeout: relayPathWait)
          .catchError((Object _) => false);
    }
    if (rns.transport.hasPath(dest) || o.state.terminal) return;
    final sib = rt.loraSibling;
    final packed = o.message.packed;
    if (sib == null || packed == null || !_relayed.add(h)) return;
    try {
      await rt.relay(sib, h, packed);
      await repo.addLog(messageId, 'relay', detail: rt.deviceName(sib));
    } on Object {
      _relayed.remove(h);
    }
  }

  /// A sibling without a path asks this device to send its message over LoRa
  /// (the `relay` record; public for tests).
  Future<void> relayForSibling(Uint8List packed, String fromDevice) =>
      _onRelay(packed, fromDevice);

  Future<void> _onRelay(Uint8List packed, String fromDevice) async {
    if (!_anyExtraOnline || _router == null) return;
    try {
      final o = await router.sendPacked(packed, tag: '$_relayTag$fromDevice');
      _relaying[toHex(o.hash)] = o;
    } on Object {
      // not ours or malformed: ignore
    }
  }

  /// A relayed message was delivered: record it and tell the group (the
  /// sender stops trying and shows it as delivered over LoRa).
  Future<void> _onRelayEvent(LxmOutboundEvent e) async {
    final h = toHex(e.hash);
    final o = _relaying[h];
    if (e.state.terminal) _relaying.remove(h);
    if (o == null || e.state != LxmState.delivered) return;
    final m = o.message;
    final d = <String, Object?>{
      'hash': h,
      'peer': toHex(m.destinationHash),
      'incoming': false,
      'text': m.contentAsString,
      if (m.title.isNotEmpty) 'title': m.titleAsString,
      'ts':
          ((m.timestamp ?? DateTime.now().millisecondsSinceEpoch / 1000) * 1000)
              .round(),
      'state': MsgStatus.delivered,
      'transport': transportOf(e.interface),
    };
    await repo.applySyncedMessage(d);
    await _runtime?.publishMessage(
      hash: h,
      peer: d['peer']! as String,
      incoming: false,
      text: d['text']! as String,
      title: d['title'] as String?,
      tsMs: d['ts']! as int,
      state: MsgStatus.delivered,
      transport: d['transport']! as String,
    );
  }

  /// A sibling delivered one of our outgoing messages: stop sending it.
  Future<void> _onSiblingDelivered(String hash) async {
    if (_router == null) return;
    await router.cancel(fromHex(hash));
  }

  // ---------------------------------------------------------------- lifecycle

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    await _bridgeStatusSub?.cancel();
    await _ifaceSub?.cancel();
    for (final s in _extraSubs.values) {
      await s.cancel();
    }
    for (final s in [..._subs, ..._routerSubs]) {
      await s.cancel();
    }
    _peerFlush?.cancel();
    _peerFlush = null;
    await _flushPeers().catchError((Object _) {});
    await _stopRuntime();
    await _telephone?.close();
    _telephone = null;
    await _router?.stop();
    await _rns?.stop();
    await _telephones.close();
    await _connection.close();
    await _groupLeft.close();
  }
}

/// This device is out of its group ([NodeService.groupLeft]).
class GroupLeft {
  const GroupLeft({this.removedBy});

  /// The name of the device that removed this one; null when it left itself.
  final String? removedBy;
}
