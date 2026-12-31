import 'dart:async';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';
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
    this.interval,
    this.lora = false,
  });
  final String id;

  /// Local receive time from the announcer's time source (unix seconds),
  /// for liveness only; [heardWall] is the wall clock for skew.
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

  /// The sibling's own presence interval in seconds (`iv`), when it sent one:
  /// a LoRa-only sibling ticks much slower than a TCP one, so its liveness
  /// window is derived from its interval, not ours.
  final int? interval;

  /// The sibling has a LoRa radio online (`lr`): it can send for the group
  /// to peers only reachable over LoRa.
  final bool lora;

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
    this.lora,
    this.interval = const Duration(seconds: 8),
    this.deadAfter = const Duration(seconds: 25),
    this.clockTolerance = 30,
    this.startupGrace,
    this.reannounceGap = const Duration(seconds: 5),
    this.presenceAnnounceEvery = const Duration(minutes: 10),
    this.presenceAnnounceRetry = const Duration(seconds: 8),
    this.presenceAnnounceMax = const Duration(minutes: 5),
    this.loraInterval = const Duration(minutes: 2),
    this.loraAnnounceRetry = const Duration(minutes: 1),
    this.loraAnnounceEvery = const Duration(minutes: 30),
    this.pathRequestGap = const Duration(seconds: 30),
    this.clock,
    DateTime Function()? now,
  }) : _time = now ?? DateTime.now;

  static const String app = 'kestrel';
  static const List<String> aspects = ['group', 'presence'];

  final Reticulum rns;
  final Identity deviceKey;
  final GroupState state;

  /// True while this device has an internet (TCP) path, false when it only
  /// reaches the network over LoRa or nothing.
  final bool Function() internet;

  /// True while this device has a LoRa radio online (advertised as `lr`).
  final bool Function()? lora;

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

  /// How often the presence destination is re-announced while at least one
  /// sibling is alive. Announces are flooded through the whole network, so
  /// this is rare: liveness comes from presence data packets, the announce
  /// only refreshes discovery and paths (edge case E35).
  final Duration presenceAnnounceEvery;

  /// First re-announce delay while no sibling is alive; it doubles after each
  /// announce up to [presenceAnnounceMax] and starts over when a sibling is
  /// lost, on [nudge] or when the device list changes.
  final Duration presenceAnnounceRetry;

  /// Cap of the back-off while no sibling is alive.
  final Duration presenceAnnounceMax;

  /// Presence packet interval while the only path to the network is LoRa
  /// (replaces [interval] there; airtime is scarce).
  final Duration loraInterval;

  /// LoRa-only: first re-announce delay while alone (back-off start).
  final Duration loraAnnounceRetry;

  /// LoRa-only: re-announce period while siblings are alive, and the cap of
  /// the back-off while alone.
  final Duration loraAnnounceEvery;

  /// Minimum time between two path requests for the same destination (×10
  /// on LoRa). Path requests are forwarded by transports, like announces.
  final Duration pathRequestGap;

  /// Wall clock in unix seconds, sent to siblings and compared with theirs
  /// (tests simulate skew). Defaults to the time source.
  int Function()? clock;

  /// Time source for every local interval: liveness ([SiblingInfo.heardAt]),
  /// the startup grace, re-announce, back-off, path request and LoRa gaps.
  /// One source, so a test that moves it moves all of them; a skewed [clock]
  /// does not change how long a sibling stays alive.
  final DateTime Function() _time;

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
  Duration? _backoff;
  String? _devicesKey;
  final Map<String, DateTime> _pathAsked = {};
  final Map<String, DateTime> _slowAsked = {};
  final Map<String, DateTime> _firstAsked = {};
  DateTime? _lastSlowPresence;

  /// A radio link (an RNode over LoRa): kilobits per second, where every
  /// broadcast costs airtime that is limited by law.
  static bool _slow(RnsInterface i) => i.bitrate > 0 && i.bitrate < 50000;
  String? _ownersKey;
  Map<String, String> _owners = const {};

  bool get _lora => !internet();

  Duration _max(Duration a, Duration b) => a > b ? a : b;
  Duration _min(Duration a, Duration b) => a < b ? a : b;

  /// Presence packet interval for the current transport.
  Duration get effectiveInterval =>
      _lora ? _max(interval, loraInterval) : interval;

  Duration get _effDeadAfter => _lora
      ? _max(deadAfter, loraInterval * 3 + const Duration(seconds: 10))
      : deadAfter;

  Duration get _retryStart => _lora
      ? _max(presenceAnnounceRetry, loraAnnounceRetry)
      : presenceAnnounceRetry;

  Duration get _retryCap => _lora
      ? _max(presenceAnnounceMax, loraAnnounceEvery)
      : presenceAnnounceMax;

  Duration get _aliveGap => _lora
      ? _max(presenceAnnounceEvery, loraAnnounceEvery)
      : presenceAnnounceEvery;

  /// The delay before the next presence announce (diagnostics and tests).
  Duration get nextPresenceAnnounceGap =>
      alive.isEmpty ? (_backoff ?? _retryStart) : _aliveGap;

  /// Requests a path to [hash], internet first.
  ///
  /// The internet interfaces are asked at most once per [pathRequestGap].
  /// The radio is asked only when there is no internet, or when the internet
  /// has not found the path for one [pathRequestGap]; then at most once per
  /// ten gaps. A sibling that is simply off must not keep the radio busy.
  void _askPath(Uint8List hash) {
    final k = toHex(hash);
    final now = _time();
    final online = rns.interfaces.where((i) => i.online).toList();
    final fast = online.where((i) => !_slow(i)).toList();
    final slow = online.where(_slow).toList();
    final first = _firstAsked.putIfAbsent(k, () => now);
    if (fast.isNotEmpty) {
      final last = _pathAsked[k];
      if (last == null || now.difference(last) >= pathRequestGap) {
        _pathAsked[k] = now;
        _requestOn(hash, fast);
      }
    }
    if (slow.isEmpty) return;
    if (fast.isNotEmpty && now.difference(first) < pathRequestGap) return;
    final last = _slowAsked[k];
    if (last != null && now.difference(last) < pathRequestGap * 10) return;
    _slowAsked[k] = now;
    _requestOn(hash, slow);
  }

  void _requestOn(Uint8List hash, List<RnsInterface> on) {
    for (final i in on) {
      unawaited(
        rns.transport.requestPath(hash, on: i).catchError((Object _) {}),
      );
    }
  }

  /// The path to [hash] is known again: the next miss starts over on the
  /// internet.
  void _found(Uint8List hash) => _firstAsked.remove(toHex(hash));

  String get ownId => toHex(deviceKey.hash);
  bool get isAnnouncer => _announcing;

  /// Wall clock (unix seconds): skew and the `t` of presence.
  int _now() => clock?.call() ?? _local();

  /// Local time (unix seconds) for liveness.
  int _local() => _time().millisecondsSinceEpoch ~/ 1000;

  /// Siblings currently considered alive.
  ///
  /// A sibling last heard through a presence packet must be within
  /// [deadAfter]; one last heard only through its announce (no data path
  /// yet) stays alive for three announce periods, so a missing path does not
  /// turn a live sibling into an absent one.
  Map<String, SiblingInfo> get alive {
    final now = _local();
    return {
      for (final e in _seen.entries)
        if (state.devices.isActive(e.key) && _fresh(e.value, now))
          e.key: e.value,
    };
  }

  /// Every sibling ever heard (diagnostics: last sign of life, source).
  Map<String, SiblingInfo> get heard => Map.unmodifiable(_seen);

  /// A sibling heard by presence packet is alive for three of its own
  /// intervals (at least [deadAfter]); one heard only by announce gets twice
  /// that, enough for the path request and the first data packets.
  bool _fresh(SiblingInfo s, int now) {
    var window = _effDeadAfter.inSeconds;
    final iv = s.interval;
    if (iv != null && iv > 0 && iv * 3 + 1 > window) window = iv * 3 + 1;
    if (s.viaAnnounce) window *= 2;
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
        'iv': effectiveInterval.inSeconds,
        if (!offline && (lora?.call() ?? false)) 'lr': true,
        if (offline) 'bye': true,
      });

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _startedAt = _time();
    presence = await rns.createDestination(deviceKey, app, aspects);
    presence.defaultAppData = presenceAppData();
    presence.onPacket = (data, _) => _onPacket(data);
    _announces = rns.announces.listen(_onAnnounce);
    await tick();
    _scheduleTick();
  }

  /// Self-rescheduling tick, so the cadence follows the transport (TCP vs
  /// LoRa-only) without a restart.
  void _scheduleTick() {
    _timer?.cancel();
    if (!_started) return;
    _timer = Timer(effectiveInterval, () {
      unawaited(tick().catchError((Object _) {}).whenComplete(_scheduleTick));
    });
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
    _lastPresenceAnnounce = _time();
    _backoff = null;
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
  Map<String, String> _presenceOwners() {
    final devs = [
      for (final d in state.devices.active)
        if (d.id != ownId) d,
    ];
    final key = devs.map((d) => d.id).join(',');
    if (key == _ownersKey) return _owners;
    _ownersKey = key;
    return _owners = {
      for (final d in devs)
        toHex(rns.rememberDestination(d.publicKey, app, aspects)): d.id,
    };
  }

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
    final now = _local();
    final prev = _seen[id];
    final wasOnline = prev != null && _fresh(prev, now);
    // The announce just gave us a path to the sibling's presence; the sync
    // channel is a different destination, so ask for its path right away
    // if missing or if the sibling just came back online.
    if (!wasOnline || !rns.transport.hasPath(dev.lxmfAddress)) {
      if (!wasOnline) {
        _pathAsked.remove(toHex(dev.lxmfAddress));
        _firstAsked.remove(toHex(dev.lxmfAddress));
      }
      _askPath(dev.lxmfAddress);
    }
    _seen[id] = SiblingInfo(
      id: id,
      heardAt: now,
      wall: o['t']! as int,
      heardWall: _now(),
      internet: o['net'] == true,
      announcing: o['ann'] == true,
      viaAnnounce: true,
      interval: o['iv'] is int ? o['iv']! as int : null,
      lora: o['lr'] == true,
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
        final now = _time();
        final key = state.devices.active.map((d) => d.id).join(',');
        if (key != _devicesKey) {
          // new pairing or removal: discover quickly again
          _devicesKey = key;
          _backoff = null;
        }
        final lonely = alive.isEmpty;
        if (!lonely) _backoff = null;
        final gap = lonely ? (_backoff ?? _retryStart) : _aliveGap;
        if (_lastPresenceAnnounce == null ||
            now.difference(_lastPresenceAnnounce!) >= gap) {
          _lastPresenceAnnounce = now;
          if (lonely) _backoff = _min(gap * 2, _retryCap);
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
    final now = _time();
    final slowDue = offline ||
        _lastSlowPresence == null ||
        now.difference(_lastSlowPresence!) >=
            loraInterval - const Duration(seconds: 1);
    if (slowDue) _lastSlowPresence = now;
    for (final d in state.devices.active) {
      if (d.id == ownId) continue;
      final h = rns.rememberDestination(d.publicKey, app, aspects);
      final dest = rns.recallDestination(h, app, aspects);
      if (dest == null) continue;
      if (!offline &&
          (!rns.transport.hasPath(dest.hash) ||
              _seen[d.id]?.viaAnnounce == true)) {
        // No path (or only heard via flooded announce): ask for a fresh path
        // (throttled) while still sending so data packets can reach it.
        _askPath(dest.hash);
      }
      try {
        if (rns.transport.hasPath(dest.hash)) {
          // the known way, internet or radio
          _found(dest.hash);
          await rns.transport.sendData(dest, packet, createReceipt: false);
        } else {
          // Pathless: the packet is broadcast and only reaches a sibling on
          // the same segment. With the internet up it goes there only (the
          // radio waits for a path); without, on the radio at most every
          // LoRa interval.
          final online = rns.interfaces.where((i) => i.online).toList();
          final fast = online.where((i) => !_slow(i)).toList();
          final targets = fast.isNotEmpty
              ? fast
              : (slowDue ? online : const <RnsInterface>[]);
          for (final i in targets) {
            await rns.transport.sendData(
              dest,
              packet,
              createReceipt: false,
              attached: i,
            );
          }
        }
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
      final now = _local();
      final prev = _seen[id];
      final wasOnline = prev != null && _fresh(prev, now);
      _seen[id] = SiblingInfo(
        id: id,
        heardAt: now,
        wall: b['t']! as int,
        heardWall: _now(),
        internet: b['net'] == true,
        announcing: b['ann'] == true,
        interval: b['iv'] is int ? b['iv']! as int : null,
        lora: b['lr'] == true,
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

  /// The evaluation running now; calls during it wait for it and run once
  /// more after it ([_again]), so two packets arriving while [onRole] is
  /// awaited never interleave their role changes.
  Future<void>? _evaluating;
  bool _again = false;

  /// Decides the role from what is known now. Serialized: concurrent calls
  /// (presence packets, announces, the tick) share one run plus one rerun.
  Future<void> evaluate() {
    final running = _evaluating;
    if (running != null) {
      _again = true;
      return running;
    }
    return _evaluating = _evaluateLoop();
  }

  Future<void> _evaluateLoop() async {
    try {
      do {
        _again = false;
        await _decide();
      } while (_again);
    } finally {
      _evaluating = null;
    }
  }

  /// One decision. A device that ranks after a live sibling never promotes
  /// and steps down if it announces: "heard recently" is the [alive] window
  /// (docs/device-sync.md), so a better device that went quiet for longer
  /// than that no longer blocks a takeover.
  Future<void> _decide() async {
    final e = elected;
    if (e != ownId) {
      // the elected sibling is alive (it comes from [alive]): make way
      if (_announcing) await _setRole(false);
      return;
    }
    if (_announcing) {
      // A sibling announces too (it was promoted before it heard us, or it
      // is a handover in progress): its announce may now hold the path, so
      // announce again. The monotonic timebase makes ours the newest.
      final conflict = alive.values.any((i) => i.announcing);
      final now = _time();
      if (conflict &&
          (_lastReannounce == null ||
              now.difference(_lastReannounce!) >= reannounceGap)) {
        _lastReannounce = now;
        await onRole(true);
      }
      return;
    }
    final iv = effectiveInterval;
    final grace = startupGrace ?? iv * 2;
    // Stagger promotion by election rank so the winner promotes first and
    // the others hear it before promoting themselves.
    final wait = grace + Duration(milliseconds: iv.inMilliseconds * _rank);
    final waiting = state.devices.active.length > 1 &&
        alive.isEmpty &&
        _time().difference(_startedAt) < wait;
    if (!waiting) await _setRole(true);
  }

  /// Role change; rolled back if [onRole] fails, so `ann` in presence never
  /// claims a role this device does not hold (edge case E3). The next tick
  /// retries.
  Future<void> _setRole(bool on) async {
    final prev = _announcing;
    _announcing = on;
    try {
      await onRole(on);
    } on Object {
      _announcing = prev;
    }
  }
}
