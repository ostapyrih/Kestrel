part of 'lxm_router.dart';

// Outbound delivery: the send queue, opportunistic and direct (link) delivery.
extension _Outbound on LxmRouter {
  void _kick() {
    if (_stopped) return;
    unawaited(_process());
  }

  bool _isSelfDelivery(_Out o) =>
      o.msg.method != LxmfMethod.propagated &&
      toHex(o.msg.destinationHash) == toHex(address);

  Future<void> _deliverSelf(_Out o) async {
    o.handle.attempts++;
    o.handle.progress = 0.5;
    await _deliverResult(o.msg.packed!, o.msg.method, null);
    _delivered(o);
  }

  Future<void> _process() async {
    if (_processing) {
      _again = true;
      return;
    }
    _processing = true;
    try {
      do {
        _again = false;
        // Yield to the event loop: every step below can complete without
        // real I/O, and a round that keeps re-running on microtasks alone
        // starves timers, input and frames (the UI freezes).
        await Future<void>.delayed(Duration.zero);
        final online = _anyOnline;
        var n = 0;
        for (final o in [..._pending]) {
          if (_stopped) return;
          if (++n % 20 == 0) await Future<void>.delayed(Duration.zero);
          if (!online && !_isSelfDelivery(o)) continue;
          try {
            await _processOne(o);
          } on Object catch (e) {
            _fail(o, 'internal error: $e');
          }
        }
      } while (_again);
    } finally {
      _processing = false;
    }
  }

  bool _due(_Out o, List<int> dest) {
    final n = o.nextAttempt;
    if (n == null || DateTime.now().isAfter(n)) return true;
    return o.awaitingPath && rns.transport.hasPath(dest);
  }

  /// LXMRouter.schedule_attempt (RTT estimate simplified to the configured
  /// waits).
  void _schedule(_Out o, {bool pathRequest = false}) {
    final wait =
        pathRequest ? config.pathRequestWait : config.deliveryRetryWait;
    o.nextAttempt = DateTime.now().add(wait);
    o.awaitingPath = pathRequest;
    o.maxAttempts = config.maxDeliveryAttempts;
  }

  void _requestPath(_Out o, List<int> dest) {
    final k = toHex(dest);
    final last = _pathRequested[k];
    if (last != null &&
        DateTime.now().difference(last) < config.pathRequestWait) {
      return;
    }
    _pathRequested[k] = DateTime.now();
    unawaited(rns.requestPath(dest).catchError((_) {}));
    _emit(o, o.handle.state, 'path_requested');
  }

  Future<void> _processOne(_Out o) async {
    final h = o.handle;
    if (h.state.terminal) {
      _pending.remove(o);
      return;
    }
    if (h.state == LxmState.generating) return;
    final dest = o.msg.destinationHash;
    if (h.progress < 0.01) h.progress = 0.01;

    if (_isSelfDelivery(o)) {
      await _deliverSelf(o);
      return;
    }

    final d = rns.recallDestination(dest, 'lxmf', const ['delivery']);
    final method = o.msg.method;

    if (method == LxmfMethod.propagated) {
      await _propagated(o);
    } else if (method == LxmfMethod.opportunistic) {
      await _opportunistic(o, d, dest);
    } else {
      await _direct(o, d, dest);
    }
  }

  Future<void> _opportunistic(_Out o, Destination? d, Uint8List dest) async {
    final h = o.handle;
    final limit = o.maxAttempts;
    if (h.attempts > limit) {
      if (_due(o, dest)) _failOrFallback(o, 'max delivery attempts reached');
      return;
    }
    if (!_due(o, dest)) return;
    final pathKnown = rns.transport.hasPath(dest);
    o.awaitingPath = false;
    if (d == null) {
      // Identity unknown: only a path request can teach it.
      h.attempts++;
      if (h.attempts > limit) {
        _failOrFallback(o, 'destination unknown, max attempts reached');
        return;
      }
      _requestPath(o, dest);
      _schedule(o, pathRequest: true);
      return;
    }
    if (h.attempts >= config.maxPathlessTries && !pathKnown) {
      h.attempts++;
      o.sentOnPath = false;
      _requestPath(o, dest);
      _schedule(o, pathRequest: true);
      return;
    }
    if (h.attempts == config.maxPathlessTries + 1 &&
        pathKnown &&
        o.sentOnPath) {
      // Previous attempt went out on a path but got no proof: rediscover.
      h.attempts++;
      o.sentOnPath = false;
      rns.transport.expirePath(dest);
      _pathRequested.remove(toHex(dest));
      _requestPath(o, dest);
      o.nextAttempt = DateTime.now().add(config.pathRequestWait);
      o.awaitingPath = true;
      return;
    }
    h.attempts++;
    o.sentOnPath = pathKnown;
    _schedule(o);
    final receipt = await rns.send(d, o.msg.opportunisticPayload);
    h.progress = 0.5;
    _emit(o, LxmState.sent, 'sent');
    if (receipt != null) {
      unawaited(receipt.done.then((r) {
        if (r.status == ReceiptStatus.delivered) _delivered(o);
      }));
    }
  }

  Future<void> _direct(_Out o, Destination? d, Uint8List dest) async {
    final h = o.handle;
    final limit = o.maxAttempts;
    final k = toHex(dest);
    if (h.attempts > limit) {
      if (_due(o, dest)) _failOrFallback(o, 'max delivery attempts reached');
      return;
    }
    final link = _links[k];
    if (link != null) {
      if (link.isActive) {
        if (h.state == LxmState.outbound || h.state == LxmState.sent) {
          await _sendOnLink(o, link, d);
        }
        return;
      }
      if (link.status == LinkStatus.closed) {
        _links.remove(k);
        o.resource = null;
        if (h.state == LxmState.sending) {
          _emit(o, LxmState.outbound, 'link_closed');
        }
        if (h.attempts + 1 < limit) _schedule(o);
        return;
      }
      // pending: give up on it after linkTimeout
      final t = o.linkRequestedAt;
      if (t != null && DateTime.now().difference(t) > config.linkTimeout) {
        unawaited(link.teardown());
      }
      return;
    }
    if (!_due(o, dest)) return;
    h.attempts++;
    o.awaitingPath = false;
    _schedule(o);
    if (h.attempts > limit) {
      _failOrFallback(o, 'max delivery attempts reached');
      return;
    }
    if (d != null && rns.transport.hasPath(dest)) {
      _emit(o, h.state, 'link_requested');
      o.linkRequestedAt = DateTime.now();
      final l = await Link.initiate(
        rns.transport,
        d,
        onEstablished: (_) {
          _emit(o, h.state, 'link_established');
          _kick();
        },
        onClosed: (_) => _kick(),
      );
      _links[k] = l;
      h.progress = 0.03;
    } else {
      _requestPath(o, dest);
      _schedule(o, pathRequest: true);
    }
  }

  Future<void> _sendOnLink(_Out o, Link link, Destination? d) async {
    final h = o.handle;
    _emit(o, LxmState.sending, 'sending');
    final compress = peer(o.msg.destinationHash)?.supportsCompression ?? true;
    if (o.msg.representation == LxmfRepresentation.packet) {
      final receipt = await link.send(o.msg.packed!);
      if (receipt == null) {
        await link.teardown();
        _emit(o, LxmState.outbound, 'link_send_failed');
        return;
      }
      h.progress = 0.5;
      unawaited(receipt.done.then((r) async {
        if (r.status == ReceiptStatus.delivered) {
          _delivered(o);
        } else if (!h.state.terminal) {
          await link.teardown();
          _emit(o, LxmState.outbound, 'proof_timeout');
        }
      }));
    } else {
      final ai = link.attachedInterface;
      final lim = config.slowInterfaceMaxResource;
      if (ai != null &&
          lim > 0 &&
          ai.bitrate > 0 &&
          ai.bitrate < config.slowInterfaceBitrate &&
          o.msg.packed!.length > lim) {
        await link.teardown();
        _conclude(o, LxmState.failed, 'too_large_for_slow_link',
            error: 'message is too large to send over a slow (LoRa) link');
        return;
      }
      h.progress = 0.1;
      final res = await Resource.send(
        link,
        o.msg.packed!,
        autoCompress: compress,
        progressCallback: (r) {
          h.progress = 0.1 + r.progress * 0.9;
        },
        callback: (r) {
          if (r.status == ResourceStatus.complete) {
            _delivered(o);
          } else if (r.status == ResourceStatus.rejected) {
            _conclude(o, LxmState.rejected, 'rejected',
                error: 'receiver rejected the transfer');
          } else if (!h.state.terminal) {
            unawaited(link.teardown());
            _emit(o, LxmState.outbound, 'transfer_failed');
          }
        },
      );
      if (res == null) {
        await link.teardown();
        _emit(o, LxmState.outbound, 'link_send_failed');
        return;
      }
      o.resource = res;
    }
  }

  // =============================================================== propagation
  //
  // Client side of LXMF propagation (LXMRouter.py, LXMPeer.py): node
  // discovery and selection, uploading messages (PROPAGATED method) and
  // syncing the inbox. This router never runs a propagation node.
}
