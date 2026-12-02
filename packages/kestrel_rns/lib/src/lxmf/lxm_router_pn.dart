part of 'lxm_router.dart';

// Sending through a propagation node: node choice, fallback, stamps and upload.
extension _PropagationOut on LxmRouter {
  void _updateNode(
    List<int> hash,
    List<int>? appData,
    int hops,
    DateTime seen, {
    bool notify = true,
  }) {
    final d = PropagationNodeData.parse(appData);
    if (d == null) return;
    final k = toHex(hash);
    _invalidateActive();
    _nodes[k] = LxmPropagationNode(
      hash: Uint8List.fromList(hash),
      data: d,
      hops: hops,
      lastSeen: seen,
    );
    if (notify) {
      // Heard from it: it is reachable again.
      _nodeUnreachable.remove(k);
      _nodeFailures.remove(k);
      _notify();
      _kick();
      _maybeAutoSync();
    }
  }

  void _noteNode(String key, bool ok) {
    _invalidateActive();
    if (ok) {
      _nodeFailures.remove(key);
      _nodeUnreachable.remove(key);
      return;
    }
    final n = (_nodeFailures[key] ?? 0) + 1;
    _nodeFailures[key] = n;
    if (n >= 2) {
      _nodeUnreachable[key] = DateTime.now().add(config.nodeUnreachableFor);
      _nodeFailures.remove(key);
      _notify();
    }
  }

  // ---- fallback --------------------------------------------------------

  void _failOrFallback(_Out o, String error) {
    if (!_tryFallback(o, error)) _fail(o, error);
  }

  /// Re-routes a message whose direct/opportunistic delivery gave up to the
  /// propagation node (once).
  bool _tryFallback(_Out o, String error) {
    if (!fallbackToPropagation || o.fellBack || o.noFallback) return false;
    if (o.msg.desiredMethod == LxmfMethod.propagated) return false;
    if (activeNode == null) return false;
    // Encrypting for the node needs the recipient's public key.
    if (rns.transport.recallIdentity(o.msg.destinationHash) == null) {
      return false;
    }
    o
      ..fellBack = true
      ..pn = null
      ..resource = null
      ..nextAttempt = null
      ..awaitingPath = false
      ..queuedAt = DateTime.now();
    o.msg
      ..desiredMethod = LxmfMethod.propagated
      ..method = LxmfMethod.propagated
      ..representation = LxmfRepresentation.unknown;
    o.record.desiredMethod = LxmfMethod.propagated;
    o.handle
      ..attempts = 0
      ..error = error;
    _emit(o, LxmState.outbound, 'fallback_propagated');
    _kick();
    return true;
  }

  // ---- upload ----------------------------------------------------------

  Future<void> _propagated(_Out o) async {
    final h = o.handle;
    if (h.state == LxmState.sending) return; // transfer in flight
    if (o.pnPreparing) return;
    final nodeHash = activeNode;
    if (nodeHash == null) {
      if (DateTime.now().difference(o.queuedAt) > config.nodeWait) {
        _fail(o, 'no propagation node available');
      }
      return;
    }
    if (h.attempts > o.maxAttempts) {
      if (_due(o, nodeHash)) _fail(o, 'max delivery attempts reached');
      return;
    }
    final nk = toHex(nodeHash);
    final node = _nodes[nk];

    // 1. payload: encrypted for the recipient and stamped for the node.
    final pn = o.pn;
    if (pn == null || pn.node != nk) {
      o.pn = null;
      final data = node?.data;
      if (data == null) {
        // Node configuration (stamp cost, limits) unknown: a path request
        // makes it re-announce.
        if (_due(o, nodeHash)) {
          h.attempts++;
          _requestPath(o, nodeHash);
          _schedule(o, pathRequest: true);
        }
        return;
      }
      if (!data.enabled) {
        _fail(o, 'propagation node is not accepting messages');
        return;
      }
      // One propagation stamp at a time: each is a PoW on its own isolate,
      // and a queue of them in parallel starves every core (and the UI).
      if (_pnPreparingCount > 0) return;
      unawaited(_preparePn(o, data, nk));
      return;
    }

    // 2. link to the node.
    final link = _pnLink;
    if (link != null && link.isActive) {
      if (_pnInFlight == null && h.state == LxmState.outbound) {
        await _sendToNode(o, link, node!.data);
      }
      return;
    }
    if (link != null && link.status != LinkStatus.closed) {
      final t = _pnLinkRequestedAt;
      if (t != null && DateTime.now().difference(t) > config.linkTimeout) {
        unawaited(link.teardown());
      }
      return;
    }
    _pnLink = null;
    if (!_due(o, nodeHash)) return;
    h.attempts++;
    o.awaitingPath = false;
    _schedule(o);
    if (h.attempts > o.maxAttempts) {
      _noteNode(nk, false);
      _fail(o, 'max delivery attempts reached');
      return;
    }
    final nd = rns.recallDestination(nodeHash, 'lxmf', const ['propagation']);
    if (nd != null && rns.transport.hasPath(nodeHash)) {
      _emit(o, h.state, 'link_requested');
      await _startPnLink(nd);
    } else {
      _requestPath(o, nodeHash);
      _schedule(o, pathRequest: true);
    }
  }

  Future<Link> _startPnLink(Destination nd) async {
    _pnLinkRequestedAt = DateTime.now();
    Link? self;
    final l = await Link.initiate(
      rns.transport,
      nd,
      onEstablished: (l) {
        _pnActivated.add(l);
        _kick();
      },
      onClosed: (l) => _pnLinkClosed(l),
    );
    self = l;
    l.onPacket = _pnSignal;
    _pnLink = self;
    return l;
  }

  void _pnLinkClosed(Link l) {
    if (identical(_pnLink, l)) _pnLink = null;
    final activated = _pnActivated.remove(l);
    if (!activated && l.destination != null) {
      _noteNode(toHex(l.destination!.hash), false);
    }
    final f = _pnInFlight;
    if (f != null && f.handle.state == LxmState.sending) {
      f.resource = null;
      _pnInFlight = null;
      _emit(f, LxmState.outbound, 'link_closed');
    }
    _kick();
  }

  /// Signalling packets from the node on the upload link
  /// (`propagation_transfer_signalling_packet`, LXMRouter.py:3042).
  void _pnSignal(Uint8List data, Object packet) {
    try {
      final u = unpackb(data);
      if (u is List<Object?> &&
          u.isNotEmpty &&
          u[0] == LxmRouter._errInvalidStamp) {
        final f = _pnInFlight;
        _pnInFlight = null;
        if (f != null) {
          _conclude(f, LxmState.rejected, 'rejected',
              error: 'propagation node rejected the stamp');
        }
      }
    } on Object {
      // ignore malformed signalling
    }
  }

  Future<void> _preparePn(
    _Out o,
    PropagationNodeData data,
    String nodeKey,
  ) async {
    o.pnPreparing = true;
    _pnPreparingCount++;
    try {
      final dest = o.msg.destinationHash;
      final recipient = rns.transport.recallIdentity(dest);
      if (recipient == null) {
        _fail(o, 'recipient identity unknown, cannot encrypt');
        return;
      }
      final pp = await o.msg.propagationPacked(
        recipient,
        now: unixNow(),
        ratchet: rns.transport.recallRatchet(dest),
      );
      final size = pp.lxmfData.length + LxmStamper.stampSize;
      if (size > data.transferLimitKb * 1000) {
        _fail(
          o,
          'message too large for the propagation node '
          '($size bytes > ${data.transferLimitKb} kB)',
        );
        return;
      }
      final cost = (config.propagationStampCostOverride ?? data.stampCost)
          .clamp(0, Stamps.costCap)
          .toDouble();
      final g = await LxmStamper.generatePn(pp.transientId, cost);
      if (_stopped || o.handle.state.terminal) return;
      o.handle.propagationStampValue = g.value;
      o.pn = _PnPayload(
        pp.withStamp(g.stamp),
        pp.transientId,
        g.value,
        cost,
        nodeKey,
      );
      _emit(o, o.handle.state, 'pn_stamp_generated');
    } on Object catch (e) {
      _fail(o, 'propagation preparation failed: $e');
    } finally {
      o.pnPreparing = false;
      _pnPreparingCount--;
      _kick();
    }
  }

  Future<void> _sendToNode(_Out o, Link link, PropagationNodeData data) async {
    final h = o.handle;
    final pn = o.pn!;
    _pnInFlight = o;
    _emit(o, LxmState.sending, 'sending');
    if (pn.packed.length <= LXMessage.linkPacketMaxContent) {
      final receipt = await link.send(pn.packed);
      if (receipt == null) {
        _pnInFlight = null;
        await link.teardown();
        _emit(o, LxmState.outbound, 'link_send_failed');
        return;
      }
      h.progress = 0.5;
      unawaited(receipt.done.then((r) async {
        if (h.state.terminal) return;
        if (r.status == ReceiptStatus.delivered) {
          _propagatedSent(o);
        } else {
          if (identical(_pnInFlight, o)) _pnInFlight = null;
          await link.teardown();
          _emit(o, LxmState.outbound, 'proof_timeout');
        }
      }));
    } else {
      if (pn.packed.length > data.syncLimitKb * 1000) {
        _pnInFlight = null;
        _fail(
          o,
          'transfer exceeds the propagation node sync limit '
          '(${data.syncLimitKb} kB)',
        );
        return;
      }
      h.progress = 0.1;
      final res = await Resource.send(
        link,
        pn.packed,
        appFlag: true,
        progressCallback: (r) {
          h.progress = 0.1 + r.progress * 0.9;
        },
        callback: (r) {
          if (h.state.terminal) return;
          if (r.status == ResourceStatus.complete) {
            _propagatedSent(o);
          } else if (r.status == ResourceStatus.rejected) {
            if (identical(_pnInFlight, o)) _pnInFlight = null;
            _conclude(o, LxmState.rejected, 'rejected',
                error: 'propagation node refused the transfer');
          } else {
            if (identical(_pnInFlight, o)) _pnInFlight = null;
            unawaited(link.teardown());
            _emit(o, LxmState.outbound, 'transfer_failed');
          }
        },
      );
      if (res == null) {
        _pnInFlight = null;
        await link.teardown();
        _emit(o, LxmState.outbound, 'link_send_failed');
        return;
      }
      o.resource = res;
    }
  }

  /// The node holds the message: final state [LxmState.sent] (LXMessage
  /// `__mark_propagated`).
  void _propagatedSent(_Out o) {
    if (o.handle.state.terminal || !_pending.contains(o)) return;
    if (identical(_pnInFlight, o)) _pnInFlight = null;
    final pn = o.pn;
    if (pn != null) _noteNode(pn.node, true);
    o.handle.progress = 1;
    _pending.remove(o);
    _emit(o, LxmState.sent, 'propagated');
    unawaited(store.removeOutbound(o.record.hash));
    if (!o.handle._done.isCompleted) o.handle._done.complete(o.handle);
    _kick();
  }

  // ---- inbox sync ------------------------------------------------------
}
