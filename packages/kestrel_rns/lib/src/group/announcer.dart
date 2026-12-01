import 'dart:async';
import 'dart:typed_data';

import '../destination.dart';
import '../identity.dart';
import '../msgpack/msgpack.dart';
import '../reticulum.dart';
import '../transport/transport.dart' show AnnounceEvent;
import '../util.dart';
import 'group_state.dart';

/// What a device knows about a sibling from its presence packets.
class SiblingInfo {
  SiblingInfo({
    required this.id,
    required this.heardAt,
    required this.wall,
    required this.heardWall,
    required this.internet,
    required this.announcing,
    this.viaAnnounce = false,
  });
  final String id;

  /// Local monotonic-ish receive time (unix seconds).
  final int heardAt;

  /// The sibling's own wall clock at sending, unix seconds.
  final int wall;

  /// Our wall clock when we received it.
  final int heardWall;
  final bool internet;
  final bool announcing;

  /// True when the last sign of life came from an announce (flooded, needs no
  /// path) rather than a presence data packet (needs a path to the device).
  final bool viaAnnounce;

  /// How far the sibling's clock is ahead of ours (negative = behind).
  int get offset => wall - heardWall;
}

/// Announcer election (docs/device-sync.md): pure and deterministic.
///
/// Candidates are the devices heard within the window plus this device.
/// A candidate whose clock is ahead of the group median by more than
/// [clockTolerance] is excluded (an early clock would push the announce
/// timebase into the future and block every takeover). Among the rest,
/// devices with an internet (TCP) path come before LoRa-only ones, then the
/// lowest device id wins.
String electAnnouncer({
  required String self,
  required bool selfInternet,
  required Map<String, SiblingInfo> alive,
  int clockTolerance = 30,
}) {
  final offsets = <String, int>{
    self: 0,
    for (final e in alive.entries) e.key: e.value.offset,
  };
  final sorted = offsets.values.toList()..sort();
  final median = sorted[sorted.length ~/ 2];
  bool eligible(String id) => offsets[id]! <= median + clockTolerance;
  final cands = <({String id, bool net})>[
    (id: self, net: selfInternet),
    for (final e in alive.entries) (id: e.key, net: e.value.internet),
  ].where((c) => eligible(c.id)).toList();
  if (cands.isEmpty) return self;
  cands.sort((a, b) {
    if (a.net != b.net) return a.net ? -1 : 1;
    return a.id.compareTo(b.id);
  });
  return cands.first.id;
}

/// Presence + announcer role of one device.
///
/// Presence is learned from two sources: presence data packets (fast, but
/// they need a path to the sibling's presence destination) and the sibling's
/// presence announce (flooded by every transport, so it arrives even when no
/// path exists yet). Liveness falls back to the announce when the data path
/// is missing, and each announce also creates the path the data needs.
///
/// The elected device announces G; the others are held silent. Handover is
/// make-before-break: a newly elected device starts announcing at once and
/// the previous announcer steps down as soon as it hears a device that ranks
/// before it. A device that hears nobody announces itself.
class GroupAnnouncer {
  GroupAnnouncer({
    required this.rns,
    required this.deviceKey,
    required this.state,
    required this.internet,
    required this.onRole,
    this.onSiblingOnline,
    this.interval = const Duration(seconds: 8),
    this.deadAfter = const Duration(seconds: 25),
    this.clockTolerance = 30,
    this.startupGrace,
    this.reannounceGap = const Duration(seconds: 5),
    this.presenceAnnounceEvery = const Duration(seconds: 15),
    this.presenceAnnounceRetry = const Duration(seconds: 8),
    this.clock,
  });

  static const String app = 'kestrel';
  static const List<String> aspects = ['group', 'presence'];

  final Reticulum rns;
  final Identity deviceKey;
  final GroupState state;

  /// True while this device has an internet (TCP) path, false when it only
  /// reaches the network over LoRa or nothing.
  final bool Function() internet;

  /// Called when the role changes: true = announce G, answer path requests
  /// for it and sync its inbox; false = silent. Announce immediately when it
  /// turns true.
  final FutureOr<void> Function(bool announcing) onRole;

  /// Called when a sibling transitions from offline/unheard to online.
  final FutureOr<void> Function(String deviceId)? onSiblingOnline;
  final Duration interval;
  final Duration deadAfter;
  final int clockTolerance;

  /// A device that knows siblings waits this long (default 2 intervals)
  /// before it promotes itself because it has not heard anyone yet.
  final Duration? startupGrace;

  /// Minimum time between conflict re-announces.
  final Duration reannounceGap;

  /// How often the presence destination is announced while siblings exist.
  /// Announces are flooded, so this is what keeps presence (and the data path
  /// the presence packets need) alive when a data packet cannot be delivered.
  final Duration presenceAnnounceEvery;

  /// Faster presence re-announce while no sibling has been heard at all.
  final Duration presenceAnnounceRetry;

  /// Wall clock in unix seconds (tests simulate skew).
  int Function()? clock;

  late final Destination presence;
  final Map<String, SiblingInfo> _seen = {};
  StreamSubscription<AnnounceEvent>? _announces;
  Timer? _timer;
  bool _announcing = false;
  bool _started = false;
  bool _ticking = false;
  late DateTime _startedAt;
  DateTime? _lastReannounce;
  DateTime? _lastPresenceAnnounce;

  String get ownId => toHex(deviceKey.hash);
  bool get isAnnouncer => _announcing;

  int _now() =>
      (clock ?? () => DateTime.now().millisecondsSinceEpoch ~/ 1000)();

  /// Siblings currently considered alive.
  ///
  /// A sibling last heard through a presence packet must be within
  /// [deadAfter]; one last heard only through its announce (no data path
  /// yet) stays alive for three announce periods, so a missing path does not
  /// turn a live sibling into an absent one.
  Map<String, SiblingInfo> get alive {
    final now = _now();
    return {
      for (final e in _seen.entries)
        if (state.devices.isActive(e.key) && _fresh(e.value, now))
          e.key: e.value,
    };
  }

  /// Every sibling ever heard (diagnostics: last sign of life, source).
  Map<String, SiblingInfo> get heard => Map.unmodifiable(_seen);

  bool _fresh(SiblingInfo s, int now) {
    final announceWindow = presenceAnnounceEvery.inSeconds + 10;
    final window = s.viaAnnounce
        ? (announceWindow > deadAfter.inSeconds
            ? announceWindow
            : deadAfter.inSeconds)
        : deadAfter.inSeconds;
    return now - s.heardAt <= window;
  }

  /// The currently elected announcer (what [evaluate] acts on).
  String get elected => electAnnouncer(
        self: ownId,
        selfInternet: internet(),
        alive: alive,
        clockTolerance: clockTolerance,
      );

  /// The presence app_data: what a sibling needs to know, carried by the
  /// announce itself so presence works before any path exists.
  Uint8List presenceAppData({bool offline = false}) => packb({
        'v': 1,
        'dev': ownId,
        't': _now(),
        'net': offline ? false : internet(),
        'ann': offline ? false : _announcing,
        'ep': state.epoch,
        if (offline) 'bye': true,
      });

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _startedAt = DateTime.now();
    presence = await rns.createDestination(deviceKey, app, aspects);
    presence.defaultAppData = presenceAppData();
    presence.onPacket = (data, _) => _onPacket(data);
    _announces = rns.announces.listen(_onAnnounce);
    _timer = Timer.periodic(interval, (_) => tick());
    await tick();
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _timer?.cancel();
    await _announces?.cancel();
    _announces = null;
    if (state.devices.active.length > 1) {
      try {
        await sendPresence(offline: true)
            .timeout(const Duration(milliseconds: 500));
      } on Object {
        // best effort
      }
    }
    rns.transport.deregisterDestination(presence);
  }

  /// Immediately announces presence and sends a presence round (e.g. after
  /// reconnecting to the network).
  Future<void> nudge() async {
    if (!_started) return;
    _lastPresenceAnnounce = DateTime.now();
    try {
      await announcePresence();
    } on Object {
      // best effort
    }
    await tick();
  }

  /// Announces the presence destination so siblings learn a path to it and
  /// see us alive even when no path existed before (once per announce period;
  /// the stamp is generated once and reused).
  Future<bool> announcePresence() {
    presence.defaultAppData = presenceAppData();
    return rns.announce(presence, appData: presence.defaultAppData);
  }

  /// Maps a sibling's presence destination hash (hex) to its device id.
  Map<String, String> _presenceOwners() => {
        for (final d in state.devices.active)
          if (d.id != ownId)
            toHex(rns.rememberDestination(d.publicKey, app, aspects)): d.id,
      };

  /// A sibling announce carries its presence (device id, role, clock) in
  /// app_data; the announce is signed by the device key, so no extra
  /// signature is needed. This is the source that works without any path.
  void _onAnnounce(AnnounceEvent e) {
    // A path response is a cached announce replayed by a transport node, not
    // live proof that the sibling is currently online and responding.
    if (e.isPathResponse) return;
    final id = _presenceOwners()[toHex(e.destinationHash)];
    if (id == null || id == ownId) return;
    final dev = state.devices[id];
    if (dev == null || dev.removed) return;
    final Object? o;
    try {
      o = unpackb(e.appData);
    } on Object {
      return;
    }
    if (o is! Map || o['v'] != 1 || o['dev'] != id || o['t'] is! int) return;
    final now = _now();
    final prev = _seen[id];
    final wasOnline = prev != null && _fresh(prev, now);
    // The announce just gave us a path to the sibling's presence; the sync
    // channel is a different destination, so ask for its path right away
    // if missing or if the sibling just came back online.
    if (!wasOnline || !rns.transport.hasPath(dev.lxmfAddress)) {
      unawaited(rns.requestPath(dev.lxmfAddress).catchError((Object _) {}));
    }
    _seen[id] = SiblingInfo(
      id: id,
      heardAt: now,
      wall: o['t']! as int,
      heardWall: now,
      internet: o['net'] == true,
      announcing: o['ann'] == true,
      viaAnnounce: true,
    );
    unawaited(evaluate());
    if (!wasOnline) {
      unawaited(Future<void>.sync(() => onSiblingOnline?.call(id))
          .catchError((Object _) {}));
    }
  }

  /// One round: send presence, then decide the role.
  ///
  /// The presence destination is re-announced periodically while siblings
  /// exist: an announce is flooded by the transports, so it reaches a sibling
  /// that has no path to us yet (data packets cannot) and it refreshes the
  /// path the presence packets need. While nothing has been heard at all the
  /// re-announce is faster, so a freshly paired device converges in seconds.
  Future<void> tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      if (state.devices.active.length > 1) {
        final now = DateTime.now();
        final gap = alive.isEmpty ? presenceAnnounceRetry : presenceAnnounceEvery;
        if (_lastPresenceAnnounce == null ||
            now.difference(_lastPresenceAnnounce!) >= gap) {
          _lastPresenceAnnounce = now;
          unawaited(Future<void>.delayed(
            // Spaced away from the sync-destination announce at startup.
            const Duration(seconds: 3),
            () async {
              try {
                await announcePresence();
              } on Object {
                // best effort
              }
            },
          ));
        }
      }
      await sendPresence();
      await evaluate();
    } finally {
      _ticking = false;
    }
  }

  Future<void> sendPresence({bool offline = false}) async {
    final body = presenceAppData(offline: offline);
    final sig = await deviceKey.sign(body);
    final packet = packb([body, sig]);
    for (final d in state.devices.active) {
      if (d.id == ownId) continue;
      final h = rns.rememberDestination(d.publicKey, app, aspects);
      final dest = rns.recallDestination(h, app, aspects);
      if (dest == null) continue;
      if (!offline &&
          (!rns.transport.hasPath(dest.hash) ||
              _seen[d.id]?.viaAnnounce == true)) {
        // No path (or only heard via flooded announce): ask for a fresh path
        // while still sending so data packets can reach the sibling.
        unawaited(rns.requestPath(dest.hash).catchError((Object _) {}));
      }
      try {
        await rns.transport.sendData(dest, packet, createReceipt: false);
      } on Object {
        // best effort
      }
    }
  }

  void _onPacket(Uint8List data) {
    unawaited(_handle(data));
  }

  Future<void> _handle(Uint8List data) async {
    try {
      final o = unpackb(data);
      if (o is! List ||
          o.length != 2 ||
          o[0] is! Uint8List ||
          o[1] is! Uint8List) {
        return;
      }
      final body = o[0] as Uint8List;
      final b = unpackb(body);
      if (b is! Map || b['v'] != 1 || b['dev'] is! String || b['t'] is! int) {
        return;
      }
      final id = b['dev']! as String;
      final dev = state.devices[id];
      if (dev == null || dev.removed || id == ownId) return;
      final pub = Identity.fromPublicKey(dev.publicKey);
      if (!await pub.validate(o[1] as Uint8List, body)) return;
      if (b['bye'] == true) {
        _seen.remove(id);
        await evaluate();
        return;
      }
      final now = _now();
      final prev = _seen[id];
      final wasOnline = prev != null && _fresh(prev, now);
      _seen[id] = SiblingInfo(
        id: id,
        heardAt: now,
        wall: b['t']! as int,
        heardWall: now,
        internet: b['net'] == true,
        announcing: b['ann'] == true,
      );
      await evaluate();
      if (!wasOnline) {
        unawaited(Future<void>.sync(() => onSiblingOnline?.call(id))
            .catchError((Object _) {}));
      }
    } on Object {
      // ignore malformed presence
    }
  }

  /// True if a sibling that ranks before us was heard recently (even if it
  /// has since dropped out of [alive]): such a device must win, otherwise two
  /// devices trade the role on every lost packet. Uses the same ordering as
  /// [electAnnouncer] (internet first, then lowest id), so a lower-id device
  /// that only reaches the network over LoRa never blocks a TCP sibling.
  bool _betterHeardRecently() {
    final now = _now();
    final recent = <String, SiblingInfo>{
      for (final e in _seen.entries)
        if (state.devices.isActive(e.key) && _fresh(e.value, now))
          e.key: e.value,
    };
    if (recent.isEmpty) return false;
    return electAnnouncer(
          self: ownId,
          selfInternet: internet(),
          alive: recent,
          clockTolerance: clockTolerance,
        ) !=
        ownId;
  }

  /// Position of this device in the election order of the active devices
  /// (0 = first). Used to stagger promotions so the winner promotes first.
  int get _rank {
    final net = <String, bool>{
      for (final d in state.devices.active)
        d.id: d.id == ownId ? internet() : (_seen[d.id]?.internet ?? false),
    };
    final ids = net.keys.toList()
      ..sort((a, b) {
        if (net[a] != net[b]) return net[a]! ? -1 : 1;
        return a.compareTo(b);
      });
    final i = ids.indexOf(ownId);
    return i < 0 ? ids.length : i;
  }

  /// Decides the role from what is known now.
  Future<void> evaluate() async {
    final betterRecent = _betterHeardRecently();
    final e = elected;
    if (e == ownId && !betterRecent) {
      if (_announcing) {
        // A sibling announces too (it was promoted before it heard us, or it
        // is a handover in progress): its announce may now hold the path, so
        // announce again. The monotonic timebase makes ours the newest.
        final conflict = alive.values.any((i) => i.announcing);
        final now = DateTime.now();
        if (conflict &&
            (_lastReannounce == null ||
                now.difference(_lastReannounce!) >= reannounceGap)) {
          _lastReannounce = now;
          await onRole(true);
        }
      }
      if (!_announcing) {
        final grace = startupGrace ?? interval * 2;
        // Stagger promotion by election rank so the winner promotes first and
        // the others hear it before promoting themselves.
        final wait =
            grace + Duration(milliseconds: interval.inMilliseconds * _rank);
        final waiting = state.devices.active.length > 1 &&
            (alive.isEmpty || betterRecent) &&
            DateTime.now().difference(_startedAt) < wait;
        if (!waiting && !betterRecent) await _setRole(true);
      }
      return;
    }
    if (_announcing) {
      // Step down if the elected sibling is alive, or if any better-ranked
      // device has been heard recently: it must win.
      final other = alive[e];
      if (other != null || betterRecent) await _setRole(false);
    }
  }

  Future<void> _setRole(bool on) async {
    _announcing = on;
    await onRole(on);
  }
}
