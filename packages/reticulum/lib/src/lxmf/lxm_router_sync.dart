part of 'lxm_router.dart';

// Downloading the inbox from a propagation node.
extension _InboxSync on LxmRouter {
  void _setSync(
    LxmSyncPhase phase, {
    Uint8List? node,
    double progress = 0,
    int listed = 0,
    int downloaded = 0,
  }) {
    _syncProgress = LxmSyncProgress(
      phase: phase,
      node: node,
      progress: progress,
      listed: listed,
      downloaded: downloaded,
    );
    if (!_syncC.isClosed) _syncC.add(_syncProgress);
    _notify();
  }

  LxmSyncResult _finishSync(LxmSyncResult r) {
    _lastSync = r;
    _setSync(
      r.ok ? LxmSyncPhase.complete : LxmSyncPhase.failed,
      node: r.node,
      progress: r.ok ? 1 : 0,
      listed: r.listed,
      downloaded: r.downloaded,
    );
    return r;
  }

  Future<LxmSyncResult> _runSync() async {
    final started = DateTime.now();
    final nodeHash = activeNode;
    LxmSyncResult early(LxmSyncError e, {String? detail}) => _finishSync(
          LxmSyncResult(
              error: e, at: DateTime.now(), node: nodeHash, detail: detail),
        );
    if (nodeHash == null) return early(LxmSyncError.noNode);
    final nk = toHex(nodeHash);
    final info = _nodes[nk];
    if (info != null && !info.enabled) return early(LxmSyncError.nodeDisabled);
    if (!_anyOnline) return early(LxmSyncError.noPath, detail: 'offline');

    var listed = 0, downloaded = 0, delivered = 0, duplicates = 0;
    var undecryptable = 0, persistFailed = 0, purged = 0, remaining = 0;
    LxmSyncResult result(LxmSyncError e, {String? detail}) => _finishSync(
          LxmSyncResult(
            error: e,
            at: DateTime.now(),
            node: nodeHash,
            listed: listed,
            downloaded: downloaded,
            delivered: delivered,
            duplicates: duplicates,
            undecryptable: undecryptable,
            persistFailed: persistFailed,
            purged: purged,
            remaining: remaining,
            detail: detail,
          ),
        );

    Link? link;
    try {
      final deadline = started.add(config.syncTimeout);
      double secondsLeft() {
        final ms = deadline.difference(DateTime.now()).inMilliseconds;
        return ms <= 0 ? 0.001 : ms / 1000;
      }

      _setSync(LxmSyncPhase.pathRequested, node: nodeHash);
      if (!rns.transport.hasPath(nodeHash)) {
        final ok = await rns.awaitPath(
          nodeHash,
          timeout: config.propagationPathWait,
        );
        if (!ok) {
          _noteNode(nk, false);
          return result(LxmSyncError.noPath);
        }
      }
      final nd = rns.recallDestination(
        nodeHash,
        'lxmf',
        const ['propagation'],
      );
      if (nd == null) {
        _noteNode(nk, false);
        return result(LxmSyncError.noPath, detail: 'node identity unknown');
      }

      _setSync(LxmSyncPhase.linkEstablishing, node: nodeHash);
      link = await _syncLink(nd);
      if (link == null) {
        _noteNode(nk, false);
        return result(LxmSyncError.linkFailed);
      }
      await link.identify(identity);

      final skip = <String>{};
      final limitKb = config.deliveryPerTransferLimit ~/ 1000;
      for (var round = 0; round < 20; round++) {
        if (_stopped) return result(LxmSyncError.stopped);
        _setSync(LxmSyncPhase.listing,
            node: nodeHash, listed: listed, downloaded: downloaded);
        final listResp = await _syncRequest(
          link,
          <Object?>[null, null],
          secondsLeft(),
        );
        if (listResp is! List<Object?>) {
          throw const _SyncAbort(LxmSyncError.invalidResponse);
        }
        final ids = [
          for (final e in listResp)
            if (e is Uint8List && e.length == 32) e,
        ];
        if (round == 0) listed = ids.length;
        final haves = <Uint8List>[];
        final wants = <Uint8List>[];
        for (final id in ids) {
          final hx = toHex(id);
          if (skip.contains(hx)) continue;
          (_syncedTransient.contains(hx) ? haves : wants).add(id);
        }
        remaining = skip.length;
        if (wants.isEmpty && haves.isEmpty) break;

        if (wants.isEmpty) {
          // Already persisted earlier but never confirmed: confirm now.
          await _syncRequest(link, <Object?>[null, haves], secondsLeft());
          purged += haves.length;
          for (final id in haves) {
            _syncedTransient.remove(toHex(id));
          }
          break;
        }

        _setSync(LxmSyncPhase.receiving,
            node: nodeHash, listed: listed, downloaded: downloaded);
        final got = await _syncRequest(
          link,
          <Object?>[wants, haves, limitKb],
          secondsLeft(),
          onProgress: (rr) => _setSync(LxmSyncPhase.receiving,
              node: nodeHash,
              progress: rr.progress,
              listed: listed,
              downloaded: downloaded),
        );
        if (got is! List<Object?>) {
          throw const _SyncAbort(LxmSyncError.invalidResponse);
        }
        purged += haves.length; // purged by the node with this request
        for (final id in haves) {
          _syncedTransient.remove(toHex(id));
        }

        // Persist first ...
        _setSync(LxmSyncPhase.persisting,
            node: nodeHash, listed: listed, downloaded: downloaded);
        final confirm = <Uint8List>[];
        var returned = 0;
        for (final item in got) {
          if (item is! Uint8List) continue;
          returned++;
          downloaded++;
          final tid = sha256(item);
          switch (await _ingestPropagated(item)) {
            case _Inbound.delivered:
              delivered++;
              confirm.add(tid);
            case _Inbound.duplicate:
              duplicates++;
              confirm.add(tid);
            case _Inbound.dropped:
              confirm.add(tid); // never deliverable: do not loop on it
            case _Inbound.undecryptable:
              undecryptable++;
              final k = toHex(tid);
              final now = DateTime.now();
              final (n, first) = _undecryptable[k] ?? (0, now);
              _undecryptable[k] = (n + 1, first);
              if (n + 1 >= LxmRouter.undecryptableGiveUpAfter &&
                  now.difference(first) >= LxmRouter.undecryptableGiveUpAge) {
                // given up: delete it on the node
                _undecryptable.remove(k);
                confirm.add(tid);
              } else {
                skip.add(k);
              }
            case _Inbound.persistFailed:
              persistFailed++;
              skip.add(toHex(tid));
          }
        }
        // ... then tell the node what we have (this deletes them there).
        if (confirm.isNotEmpty) {
          for (final id in confirm) {
            _syncedTransient.add(toHex(id));
          }
          _setSync(LxmSyncPhase.confirming,
              node: nodeHash, listed: listed, downloaded: downloaded);
          try {
            await _syncRequest(link, <Object?>[null, confirm], secondsLeft());
            purged += confirm.length;
            for (final id in confirm) {
              _syncedTransient.remove(toHex(id));
            }
          } on _SyncAbort {
            // Persisted but unconfirmed: retried (as haves) next time.
          }
        }
        remaining = skip.length + (wants.length - returned);
        // Everything we asked for came back: no need to list again.
        if (returned >= wants.length) break;
        if (returned == 0) break;
      }
      _noteNode(nk, true);
      return result(LxmSyncError.none);
    } on _SyncAbort catch (e) {
      if (link != null) _dropPnLink(link);
      if (e.error != LxmSyncError.noAccess &&
          e.error != LxmSyncError.noIdentity) {
        _noteNode(nk, false);
      }
      return result(e.error, detail: e.detail);
    } on Object catch (e) {
      if (link != null) _dropPnLink(link);
      _noteNode(nk, false);
      return result(LxmSyncError.transferFailed, detail: '$e');
    }
  }

  void _dropPnLink(Link l) {
    if (identical(_pnLink, l)) _pnLink = null;
    unawaited(l.teardown());
  }

  Future<Link?> _syncLink(Destination nd) async {
    var l = _pnLink;
    if (l != null && l.status == LinkStatus.closed) {
      _pnLink = null;
      l = null;
    }
    l ??= await _startPnLink(nd);
    try {
      await l.established.timeout(config.linkTimeout);
    } on Object {
      _dropPnLink(l);
      return null;
    }
    return l.isActive ? l : null;
  }

  /// One request/response on the node link; throws [_SyncAbort] on failure.
  Future<Object?> _syncRequest(
    Link link,
    Object? data,
    double timeoutSeconds, {
    void Function(RequestReceipt)? onProgress,
  }) async {
    final rr = await link.request(
      '/get',
      data: data,
      timeout: timeoutSeconds,
      onProgress: onProgress,
    );
    if (rr == null) throw const _SyncAbort(LxmSyncError.transferFailed);
    await rr.done;
    if (rr.status != RequestStatus.ready) {
      throw _SyncAbort(
        rr.status == RequestStatus.failed
            ? LxmSyncError.timeout
            : LxmSyncError.transferFailed,
      );
    }
    final r = rr.response;
    if (r == LxmRouter._errNoIdentity) {
      throw const _SyncAbort(LxmSyncError.noIdentity);
    }
    if (r == LxmRouter._errNoAccess) {
      throw const _SyncAbort(LxmSyncError.noAccess);
    }
    return r;
  }

  /// Decrypts one `destination_hash || encrypted` blob from the node and runs
  /// it through the normal delivery pipeline (signature, stamp, dedup by
  /// message hash, persist).
  Future<_Inbound> _ingestPropagated(Uint8List lxmfData) async {
    try {
      if (lxmfData.length < LXMessage.lxmfOverhead) return _Inbound.dropped;
      final dest = Uint8List.sublistView(lxmfData, 0, 16);
      if (toHex(dest) != toHex(destination.hash)) return _Inbound.dropped;
      final dec = await destination.decrypt(
        Uint8List.sublistView(lxmfData, 16),
        ratchets: destination.ratchets,
        enforceRatchets: destination.enforceRatchets,
      );
      if (dec == null) return _Inbound.undecryptable;
      return await _deliverResult(
        Uint8List.fromList([...dest, ...dec]),
        LxmfMethod.propagated,
      );
    } on Object {
      return _Inbound.undecryptable;
    }
  }

  void _maybeAutoSync({bool force = false}) {
    if (_stopped || !autoSync || !inboxSyncEnabled || !_syncWanted) return;
    if (!_anyOnline || _syncing != null) return;
    if (activeNode == null) return; // wait until a node is heard
    final last = _lastAutoSync;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < config.autoSyncMinGap) {
      return;
    }
    _lastAutoSync = DateTime.now();
    _syncWanted = false;
    unawaited(syncInbox());
  }

  // ------------------------------------------------------------------ lifecycle
}
