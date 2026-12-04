import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../transport/receipt.dart';

/// A message type carried over a [Channel] (Channel.py `MessageBase`).
///
/// Subclasses define a unique [msgType] (below `0xf000`; the range above is
/// reserved for system types such as [StreamDataMessage]) and pack/unpack
/// themselves. Every message must fit one link packet ([Channel.mdu]).
abstract class ChannelMessage {
  int get msgType;
  Uint8List pack();
  void unpack(Uint8List raw);
}

/// Creates an empty message of one type, to unpack a received one into.
typedef ChannelMessageFactory = ChannelMessage Function();

/// Returns true to stop later handlers from seeing the message.
typedef ChannelMessageHandler = bool Function(ChannelMessage message);

/// Channel error kinds (Channel.py `CEType`).
enum ChannelError {
  noMsgType,
  invalidMsgType,
  notRegistered,
  linkNotReady,
  alreadySent,
  tooBig,
}

class ChannelException implements Exception {
  ChannelException(this.type, this.message);
  final ChannelError type;
  final String message;

  @override
  String toString() => 'ChannelException(${type.name}): $message';
}

/// What a [Channel] sends through: normally a link
/// (`LinkChannelOutlet`), a fake in tests.
abstract class ChannelOutlet {
  /// Link MDU (bytes per packet).
  int get mdu;

  /// Link round-trip time in seconds (0 when unknown).
  double get rtt;

  /// Sends [raw] as one CHANNEL packet; returns its receipt, or null if it
  /// was not sent.
  Future<PacketReceipt?> send(Uint8List raw);

  /// The peer never acknowledged a message: the link is given up.
  void timedOut();
}

class _Envelope {
  _Envelope(this.sequence, this.raw, [this.message]);
  final int sequence;
  final Uint8List raw;
  ChannelMessage? message;
  PacketReceipt? receipt;
  int tries = 0;
  DateTime sentAt = DateTime.now();
  double timeout = 0;
  Timer? timer;

  bool get delivered => receipt?.status == ReceiptStatus.delivered;
}

/// Reliable, ordered delivery of small messages over a link in both
/// directions (RNS/Channel.py, wire-compatible with the reference).
///
/// Envelope: `msgtype(u16) || sequence(u16) || length(u16) || data`, sent as
/// a link DATA packet with context CHANNEL and proved by the receiver; lost
/// packets are resent with a backoff, and a sliding window adapts to the
/// link speed. Obtain one with `Link.channel`.
class Channel {
  Channel(this._outlet) {
    if (_outlet.rtt > rttSlow) {
      window = 1;
      windowMax = 1;
      windowMin = 1;
      windowFlexibility = 1;
    } else {
      window = initialWindow;
      windowMax = windowMaxSlow;
      windowMin = windowMinimum;
      windowFlexibility = windowFlexibilityMin;
    }
  }

  static const int initialWindow = 2;
  static const int windowMinimum = 2;
  static const int windowMinLimitSlow = 2;
  static const int windowMinLimitMedium = 5;
  static const int windowMinLimitFast = 16;
  static const int windowMaxSlow = 5;
  static const int windowMaxMedium = 12;
  static const int windowMaxFast = 48;
  static const int windowMaxGlobal = windowMaxFast;
  static const int fastRateThreshold = 10;
  static const double rttFast = 0.18;
  static const double rttMedium = 0.75;
  static const double rttSlow = 1.45;
  static const int windowFlexibilityMin = 4;
  static const int seqMax = 0xFFFF;
  static const int seqModulus = seqMax + 1;

  /// System message types start here; applications must stay below.
  static const int systemTypes = 0xf000;

  final ChannelOutlet _outlet;
  final List<_Envelope> _tx = [];
  final List<_Envelope> _rx = [];
  final List<ChannelMessageHandler> _handlers = [];
  final Map<int, ChannelMessageFactory> _factories = {};
  final List<Completer<void>> _readyWaiters = [];
  int _nextSequence = 0;
  int _nextRxSequence = 0;
  bool _closed = false;

  final int maxTries = 5;
  late int window;
  late int windowMax;
  late int windowMin;
  late int windowFlexibility;
  int fastRateRounds = 0;
  int mediumRateRounds = 0;

  bool get isClosed => _closed;

  /// Bytes available to one message (link MDU minus the 6-byte envelope).
  int get mdu => min(_outlet.mdu - 6, 0xFFFF);

  /// Registers a message type for reception (Channel.register_message_type).
  void registerMessageType(
    int msgType,
    ChannelMessageFactory factory, {
    bool isSystemType = false,
  }) {
    if (msgType < 0 || msgType > 0xFFFF) {
      throw ChannelException(
        ChannelError.invalidMsgType,
        'message type $msgType out of range',
      );
    }
    if (msgType >= systemTypes && !isSystemType) {
      throw ChannelException(
        ChannelError.invalidMsgType,
        'message type 0x${msgType.toRadixString(16)} is system-reserved',
      );
    }
    _factories[msgType] = factory;
  }

  void addMessageHandler(ChannelMessageHandler handler) {
    if (!_handlers.contains(handler)) _handlers.add(handler);
  }

  void removeMessageHandler(ChannelMessageHandler handler) =>
      _handlers.remove(handler);

  /// Fewer unacknowledged messages than the window (Channel.is_ready_to_send).
  bool get isReadyToSend {
    if (_closed) return false;
    var outstanding = 0;
    for (final e in _tx) {
      if (!e.delivered) outstanding++;
    }
    return outstanding < window;
  }

  /// Completes when [isReadyToSend] (true) or after [timeout] / when the
  /// channel closes (false).
  ///
  /// A wake-up that finds the channel still not ready (another sender took
  /// the window, or the link is between states) waits again until [timeout].
  Future<bool> whenReady({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!isReadyToSend) {
      if (_closed) return false;
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) return false;
      final c = Completer<void>();
      _readyWaiters.add(c);
      try {
        await c.future.timeout(left);
      } on TimeoutException {
        _readyWaiters.remove(c);
        return isReadyToSend;
      }
    }
    return true;
  }

  void _wakeReady() {
    if (_readyWaiters.isEmpty) return;
    final ws = [..._readyWaiters];
    _readyWaiters.clear();
    for (final w in ws) {
      if (!w.isCompleted) w.complete();
    }
  }

  /// Number of messages waiting for an acknowledgement.
  int get outstanding => _tx.length;

  /// Sends [message] (Channel.send). Throws [ChannelException] with
  /// [ChannelError.linkNotReady] when the window is full or the link did not
  /// send, [ChannelError.tooBig] when it does not fit one packet.
  Future<void> send(ChannelMessage message) async {
    if (!isReadyToSend) {
      throw ChannelException(ChannelError.linkNotReady, 'Link is not ready');
    }
    final seq = _nextSequence;
    final data = message.pack();
    final raw = (BytesBuilder(copy: false)
          ..add(_u16(message.msgType))
          ..add(_u16(seq))
          ..add(_u16(data.length))
          ..add(data))
        .toBytes();
    if (raw.length > _outlet.mdu) {
      throw ChannelException(
        ChannelError.tooBig,
        'Packed message too big for packet: ${raw.length} > ${_outlet.mdu}',
      );
    }
    _nextSequence = (seq + 1) % seqModulus;
    final e = _Envelope(seq, raw, message);
    final receipt = await _outlet.send(raw);
    if (receipt == null) {
      if (_nextSequence == (seq + 1) % seqModulus) _nextSequence = seq;
      throw ChannelException(
        ChannelError.linkNotReady,
        'Outlet did not transmit packet',
      );
    }
    _emplace(e, _tx);
    e.tries += 1;
    _track(e, receipt);
    _updateTimeouts();
  }

  void _track(_Envelope e, PacketReceipt receipt) {
    e.receipt = receipt;
    e.sentAt = DateTime.now();
    e.timeout = _timeoutFor(e.tries);
    receipt.timeout = e.timeout;
    receipt.onDelivered = (_) => _delivered(e);
    receipt.onTimedOut = null;
    _arm(e);
    if (receipt.status == ReceiptStatus.delivered) _delivered(e);
  }

  void _arm(_Envelope e) {
    e.timer?.cancel();
    final left = e.sentAt
        .add(Duration(microseconds: (e.timeout * 1e6).round()))
        .difference(DateTime.now());
    e.timer = Timer(left.isNegative ? Duration.zero : left, () => _timeout(e));
  }

  double _timeoutFor(int tries) =>
      pow(1.5, tries - 1) * max(_outlet.rtt * 2.5, 0.025) * (_tx.length + 1.5);

  void _updateTimeouts() {
    for (final e in _tx) {
      final t = _timeoutFor(e.tries);
      if (e.receipt != null && t > e.timeout) {
        e.timeout = t;
        e.receipt!.timeout = t;
        _arm(e);
      }
    }
  }

  void _delivered(_Envelope e) {
    e.timer?.cancel();
    if (!_tx.remove(e)) return;
    if (window < windowMax) window += 1;
    final rtt = _outlet.rtt;
    if (rtt != 0) {
      if (rtt > rttFast) {
        fastRateRounds = 0;
        if (rtt > rttMedium) {
          mediumRateRounds = 0;
        } else {
          mediumRateRounds += 1;
          if (windowMax < windowMaxMedium &&
              mediumRateRounds == fastRateThreshold) {
            windowMax = windowMaxMedium;
            windowMin = windowMinLimitMedium;
          }
        }
      } else {
        fastRateRounds += 1;
        if (windowMax < windowMaxFast && fastRateRounds == fastRateThreshold) {
          windowMax = windowMaxFast;
          windowMin = windowMinLimitFast;
        }
      }
    }
    _wakeReady();
  }

  Future<void> _timeout(_Envelope e) async {
    if (_closed || e.delivered || !_tx.contains(e)) return;
    if (e.tries >= maxTries) {
      shutdown();
      _outlet.timedOut();
      return;
    }
    e.tries += 1;
    if (window > windowMin) {
      window -= 1;
      if (windowMax > windowMin + windowFlexibility) windowMax -= 1;
    }
    // a resend is a new packet (fresh IV, new hash, new receipt)
    final r = await _outlet.send(e.raw);
    if (_closed || !_tx.contains(e)) return;
    if (r == null) {
      // could not send now: try again after the next timeout
      e.sentAt = DateTime.now();
      e.timeout = _timeoutFor(e.tries);
      _arm(e);
      return;
    }
    _track(e, r);
    _updateTimeouts();
  }

  bool _emplace(_Envelope e, List<_Envelope> ring) {
    for (var i = 0; i < ring.length; i++) {
      final x = ring[i];
      if (e.sequence == x.sequence) return false;
      if (e.sequence < x.sequence &&
          !((_nextRxSequence - e.sequence) > seqMax ~/ 2)) {
        ring.insert(i, e);
        return true;
      }
    }
    ring.add(e);
    return true;
  }

  /// Processes a decrypted CHANNEL packet payload (Channel._receive).
  void receive(Uint8List raw) {
    if (_closed || raw.length < 6) return;
    final msgType = (raw[0] << 8) | raw[1];
    final seq = (raw[2] << 8) | raw[3];
    final ChannelMessage message;
    try {
      message = _unpack(msgType, Uint8List.sublistView(raw, 6));
    } on Object {
      return;
    }
    if (seq < _nextRxSequence) {
      final overflow = (_nextRxSequence + windowMaxGlobal) % seqModulus;
      if (overflow < _nextRxSequence) {
        if (seq > overflow) return;
      } else {
        return;
      }
    } else if (seq > _nextRxSequence + windowMaxGlobal) {
      return;
    }
    final e = _Envelope(seq, raw, message);
    if (!_emplace(e, _rx)) return; // duplicate
    final contiguous = <_Envelope>[];
    for (final x in [..._rx]) {
      if (x.sequence == _nextRxSequence) {
        contiguous.add(x);
        _nextRxSequence = (_nextRxSequence + 1) % seqModulus;
        if (_nextRxSequence == 0) {
          for (final y in [..._rx]) {
            if (y.sequence == _nextRxSequence) {
              contiguous.add(y);
              _nextRxSequence = (_nextRxSequence + 1) % seqModulus;
            }
          }
        }
      }
    }
    for (final x in contiguous) {
      _rx.remove(x);
      _runHandlers(x.message!);
    }
  }

  ChannelMessage _unpack(int msgType, Uint8List data) {
    final f = _factories[msgType];
    if (f == null) {
      throw ChannelException(
        ChannelError.notRegistered,
        'Unable to find constructor for Channel MSGTYPE '
        '0x${msgType.toRadixString(16)}',
      );
    }
    return f()..unpack(data);
  }

  void _runHandlers(ChannelMessage m) {
    for (final h in [..._handlers]) {
      try {
        if (h(m)) return;
      } on Object {
        // a failing handler never breaks the channel
      }
    }
  }

  /// Stops the channel: pending messages are dropped, handlers removed.
  void shutdown() {
    if (_closed) return;
    _closed = true;
    _handlers.clear();
    for (final e in _tx) {
      e.timer?.cancel();
      e.receipt?.onDelivered = null;
    }
    _tx.clear();
    _rx.clear();
    _wakeReady();
  }

  static Uint8List _u16(int v) =>
      Uint8List.fromList([(v >> 8) & 0xFF, v & 0xFF]);
}
