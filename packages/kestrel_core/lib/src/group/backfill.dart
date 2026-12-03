import 'dart:async';
import 'dart:developer' as developer;

import 'package:reticulum/reticulum.dart';
import 'device_sync.dart';

/// One batch of history served to a newly paired device.
class BackfillBatch {
  BackfillBatch({
    required this.phase,
    required this.items,
    this.nextPhase,
    this.nextCursor = 0,
    this.total,
  });

  /// The phase these [items] belong to (the sink interprets them).
  final String phase;
  final List<Object?> items;

  /// Where the next request continues; a null [nextPhase] ends the stream.
  final String? nextPhase;
  final int nextCursor;

  /// Total number of items of the whole stream, when known (progress).
  final int? total;
}

/// The history of the group on an existing device (the serving side).
abstract class BackfillSource {
  /// Reads the batch at ([phase], [cursor]); a null [phase] starts the stream.
  /// Cursors are positions in the source's own order (e.g. a message id), so a
  /// repeated request returns the same batch.
  Future<BackfillBatch> read(String? phase, int cursor);
}

/// Applies a received batch on the new device. Must be idempotent (dedupe by
/// message hash): a batch may arrive twice.
abstract class BackfillSink {
  Future<void> apply(String phase, List<Object?> items);
}

/// A recoverable issue seen while requesting or serving history.
enum BackfillIssue {
  noSibling,
  requestFailed,
  noResponse,
  applyFailed,
  serveFailed,
  stateSaveFailed,
}

/// What the new device shows ("Syncing history...").
class BackfillProgress {
  const BackfillProgress({
    this.active = false,
    this.done = false,
    this.applied = 0,
    this.total = 0,
    this.retries = 0,
    this.issue,
  });
  final bool active;
  final bool done;
  final int applied;
  final int total;
  final int retries;
  final BackfillIssue? issue;

  double? get fraction =>
      total > 0 ? (applied / total).clamp(0.0, 1.0).toDouble() : null;
}

/// History backfill over the device sync channel (docs/device-sync.md).
///
/// Symmetric: every device pulls the full history once from every sibling
/// (the newly paired device from the host first, then the others; the host
/// from the new device when it comes online), so chats that only one side
/// had before pairing reach the other too. Items are upserts, so a pull that
/// overlaps the live sync changes nothing.
///
/// Pull model, resumable: the new device asks a sibling for the batch at
/// `(phase, cursor)` with a targeted `backfill_req` record; the sibling answers
/// with a targeted `backfill` record that carries the items and where the next
/// request continues. The new device persists the position after each applied
/// batch (restarts resume), re-asks when no answer arrives (rotating through the
/// other siblings) and ignores answers for positions it already passed. The
/// records are encrypted like all sync records; the router sends them directly
/// when the sibling is online and via the propagation node otherwise.
class DeviceBackfill {
  DeviceBackfill({
    required this.sync,
    required this.storage,
    this.source,
    this.sink,
    this.isOnline,
    this.retry = const Duration(seconds: 20),
    this.maxRetries = 6,
  });

  final DeviceSync sync;
  final RnsStorage storage;

  /// Serves requests of siblings (null: this device never serves).
  final BackfillSource? source;

  /// Applies received history (null: this device never requests).
  final BackfillSink? sink;

  /// Optional liveness predicate so backfill prefers online siblings.
  final bool Function(String deviceId)? isOnline;
  final Duration retry;
  final int maxRetries;

  static const _key = 'sync/backfill';

  final _progress = StreamController<BackfillProgress>.broadcast();
  StreamSubscription<SyncRecord>? _sub;
  Timer? _timer;
  Future<void> _tail = Future.value();
  bool _stopped = false;

  // client state
  bool _active = false;
  bool _done = false;
  String? _from;
  String? _phase;
  int _cursor = 0;
  int _applied = 0;
  int _total = 0;
  int _tries = 0;
  BackfillIssue? _issue;

  /// Siblings whose full history this device has pulled.
  final _pulled = <String>{};

  /// The last run stopped by itself (no sibling online, or no answer after
  /// [maxRetries]) rather than finishing or being cancelled: it resumes when
  /// a sibling comes online, also after an app restart (E19, E32).
  bool _stalled = false;

  /// True when an unfinished backfill should resume once a sibling is online.
  bool get resumable => sink != null && !_done && !_active && _stalled;

  BackfillProgress get progress => BackfillProgress(
        active: _active,
        done: _done,
        applied: _applied,
        total: _total,
        retries: _tries,
        issue: _issue,
      );
  Stream<BackfillProgress> get progressChanges => _progress.stream;

  /// Loads the persisted position, listens for records and resumes an
  /// unfinished backfill.
  Future<void> init() async {
    final m = await storage.read(_key);
    if (m != null) {
      _active = m['active'] == true;
      _done = m['done'] == true;
      // older state files have no 'stalled': an unfinished run that once
      // started (it has a source) resumes too
      _stalled = m['stalled'] == true ||
          (m['stalled'] == null &&
              m['active'] != true &&
              m['done'] != true &&
              m['from'] != null);
      _from = m['from'] as String?;
      _phase = m['p'] as String?;
      _cursor = (m['c'] as int?) ?? 0;
      _applied = (m['applied'] as int?) ?? 0;
      _total = (m['total'] as int?) ?? 0;
      final pulled = m['pulled'];
      if (pulled is List) _pulled.addAll(pulled.whereType<String>());
      // state files from before the symmetric pull: the finished run counts
      if (_done && _from != null) _pulled.add(_from!);
    }
    _sub = sync.records.listen((r) {
      if (r.kind == SyncKind.backfillRequest) {
        _enqueue(
          () => _serve(r),
          failure: BackfillIssue.serveFailed,
        );
      } else if (r.kind == SyncKind.backfill) {
        _enqueue(
          () => _receive(r),
          failure: BackfillIssue.applyFailed,
        );
      }
    });
    if (_active && !_done) {
      _enqueue(
        _request,
        failure: BackfillIssue.requestFailed,
      );
    }
  }

  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    await _sub?.cancel();
    await _progress.close();
  }

  void _enqueue(
    Future<void> Function() f, {
    required BackfillIssue failure,
  }) {
    _tail = _tail.then((_) async {
      try {
        await f();
      } on Object catch (error, stackTrace) {
        developer.log(
          'Device history backfill failed (${failure.name})',
          name: 'kestrel_rns.group.backfill',
          error: error,
          stackTrace: stackTrace,
        );
        _issue = failure;
        _emit();
        if (failure != BackfillIssue.serveFailed) _scheduleRetry();
      }
    });
  }

  /// Waits for queued handling (tests).
  Future<void> flush() => _tail;

  Future<void> _save() => storage.write(_key, {
        'active': _active,
        'done': _done,
        'from': _from,
        'p': _phase,
        'c': _cursor,
        'applied': _applied,
        'total': _total,
        'stalled': _stalled,
        'pulled': _pulled.toList()..sort(),
      });

  void _emit() {
    if (!_progress.isClosed) _progress.add(progress);
  }

  // ------------------------------------------------------------ new device

  /// Starts requesting the history from [from] (device id, normally the
  /// pairing host). A finished backfill is not repeated.
  Future<void> start({String? from}) async {
    if (sink == null || _done) return;
    _active = true;
    _stalled = false;
    _from = from ?? _from ?? _nextSibling(null);
    _tries = 0;
    _issue = null;
    try {
      await _save();
    } on Object catch (error, stackTrace) {
      developer.log(
        'Could not save device history backfill state',
        name: 'kestrel_rns.group.backfill',
        error: error,
        stackTrace: stackTrace,
      );
      _active = false;
      _issue = BackfillIssue.stateSaveFailed;
      _emit();
      return;
    }
    _emit();
    _enqueue(
      _request,
      failure: BackfillIssue.requestFailed,
    );
  }

  /// Siblings this device has pulled the full history from.
  Set<String> get pulledFrom => Set.unmodifiable(_pulled);

  /// The sibling to pull the history from next: an active (and online, when
  /// known) sibling never pulled from, [prefer] first. Null while a run is
  /// going, resumable, or was cancelled by the user before it finished.
  String? nextPull({String? prefer}) {
    if (sink == null || _active || _stalled) return null;
    if (!_done && _from != null) return null; // cancelled: the user decides
    final onlineCheck = isOnline;
    bool wanted(String id) =>
        id != sync.ownId &&
        !_pulled.contains(id) &&
        sync.state.devices.isActive(id) &&
        (onlineCheck == null || onlineCheck(id));
    if (prefer != null && wanted(prefer)) return prefer;
    final ids = [
      for (final d in sync.state.devices.active)
        if (wanted(d.id)) d.id
    ]..sort();
    return ids.isEmpty ? null : ids.first;
  }

  /// Starts pulling the history from the next sibling never pulled from
  /// ([nextPull]); returns whether a run started.
  Future<bool> pullNext({String? prefer}) async {
    final id = nextPull(prefer: prefer);
    if (id == null) return false;
    await restart(from: id);
    return true;
  }

  /// Cancels an active backfill without discarding already applied items.
  Future<void> cancel() async {
    _timer?.cancel();
    _active = false;
    _stalled = false;
    _issue = null;
    await _save();
    _emit();
  }

  /// Restarts history backfill from scratch (even if a previous run finished).
  Future<void> restart({String? from}) async {
    if (sink == null) return;
    _timer?.cancel();
    _done = false;
    _from = from;
    _phase = null;
    _cursor = 0;
    _applied = 0;
    _total = 0;
    _tries = 0;
    _issue = null;
    await start(from: from);
  }

  String? _nextSibling(String? after) {
    final all = [
      for (final d in sync.state.devices.active)
        if (d.id != sync.ownId) d.id
    ]..sort();
    if (all.isEmpty) return null;
    final onlineCheck = isOnline;
    final ids = onlineCheck == null
        ? all
        : [
            for (final id in all)
              if (onlineCheck(id)) id
          ];
    if (ids.isEmpty) return null;
    if (after == null) return ids.first;
    final i = ids.indexOf(after);
    return ids[(i + 1) % ids.length];
  }

  Future<void> _request() async {
    if (_stopped || !_active || _done) return;
    final onlineCheck = isOnline;
    var from = _from;
    if (from == null ||
        !sync.state.devices.isActive(from) ||
        (onlineCheck != null && !onlineCheck(from))) {
      from = _from = _nextSibling(null);
    }
    if (from == null) {
      _timer?.cancel();
      _active = false;
      _stalled = true;
      _issue = BackfillIssue.noSibling;
      await _save();
      _emit();
      return;
    }
    await sync.publishTargeted(
      SyncKind.backfillRequest,
      {'p': _phase, 'c': _cursor},
      [from],
    );
    _issue = null;
    _emit();
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_stopped || !_active || _done) return;
    _timer?.cancel();
    _timer = Timer(retry, () {
      if (_stopped || !_active || _done) return;
      _tries++;
      if (_tries >= maxRetries) {
        _active = false;
        _stalled = true;
        _issue = BackfillIssue.noResponse;
        unawaited(_save());
        _emit();
        return;
      }
      _from = _nextSibling(_from);
      _issue = BackfillIssue.noResponse;
      _emit();
      _enqueue(
        _request,
        failure: BackfillIssue.requestFailed,
      );
    });
  }

  Future<void> _receive(SyncRecord r) async {
    final s = sink;
    final d = r.data;
    if (s == null || !_active || _done || d is! Map) return;
    // an answer for a position we already passed (or never asked for)
    if (d['rp'] != _phase || d['rc'] != _cursor) return;
    final sp = d['sp'];
    final items = d['items'];
    if (sp is! String || items is! List) return;
    _timer?.cancel();
    await s.apply(sp, items.cast<Object?>());
    _applied += items.length;
    if (d['total'] is int) _total = d['total']! as int;
    final np = d['np'];
    _tries = 0;
    _issue = null;
    _from = r.origin;
    if (np is String) {
      _phase = np;
      _cursor = (d['nc'] as int?) ?? 0;
      await _save();
      _emit();
      await _request();
    } else {
      _done = true;
      _active = false;
      _stalled = false;
      _pulled.add(r.origin);
      await _save();
      _emit();
      // then the next sibling whose history this device has not got yet
      await pullNext();
    }
  }

  // ------------------------------------------------------------ serving

  Future<void> _serve(SyncRecord r) async {
    final src = source;
    final d = r.data;
    if (src == null || d is! Map) return;
    final p = d['p'];
    final c = d['c'];
    if ((p != null && p is! String) || c is! int) return;
    final phase = p == null ? null : p as String;
    final b = await src.read(phase, c);
    await sync.publishTargeted(
      SyncKind.backfill,
      {
        'rp': p,
        'rc': c,
        'sp': b.phase,
        'items': b.items,
        'np': b.nextPhase,
        'nc': b.nextCursor,
        if (b.total != null) 'total': b.total,
      },
      [r.origin],
    );
    _issue = null;
    _emit();
  }
}
