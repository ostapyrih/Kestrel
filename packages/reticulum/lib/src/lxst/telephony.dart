import 'dart:async';
import 'dart:typed_data';

import '../destination.dart';
import '../identity.dart';
import '../link/link.dart';
import '../msgpack/msgpack.dart';
import '../packet.dart';
import '../transport/transport.dart';

/// LXST (Lightweight Extensible Signal Transport) telephony, wire-compatible
/// with the Python reference (LXST 0.6, `LXST/Primitives/Telephony.py` and
/// `LXST/Network.py`).
///
/// A telephone is the SINGLE destination `lxst.telephony` of an identity.
/// A call is a link to it. Every link packet is a msgpack map:
/// `{0: [signal, ...]}` for signalling and `{1: frame}` for audio, where a
/// frame is one codec byte ([LxstCodec]) followed by the codec payload.
///
/// Call setup (caller C, callee E):
/// 1. C opens a link; E answers with [LxstSignal.available].
/// 2. C identifies on the link; E rings and sends [LxstSignal.ringing].
/// 3. C sends its preferred profile and mode
///    (`preferredProfile + profile`, `preferredMode + mode`).
/// 4. E answers: [LxstSignal.connecting], then [LxstSignal.established].
/// 5. C opens its audio, sends [LxstSignal.established], and both stream.
/// Hanging up tears the link down; a declined ring sends
/// [LxstSignal.rejected] first, a busy line [LxstSignal.busy].
///
/// The class handles signalling only: audio capture, codecs and playback
/// belong to the app, which sends frames with [Telephone.sendFrame] and
/// receives them from [Telephone.frames].
abstract final class LxstSignal {
  static const int busy = 0x00;
  static const int rejected = 0x01;
  static const int calling = 0x02;
  static const int available = 0x03;
  static const int ringing = 0x04;
  static const int connecting = 0x05;
  static const int established = 0x06;
  static const int preferredMode = 0xF0;
  static const int preferredProfile = 0xFF;
}

/// Codec bytes in front of every LXST frame (`LXST/Codecs/__init__.py`).
abstract final class LxstCodec {
  static const int raw = 0x00;
  static const int opus = 0x01;
  static const int codec2 = 0x02;
  static const int none = 0xFF;
}

/// Codec2 mode bytes in front of a Codec2 payload (`Codecs/Codec2.py`),
/// keyed by bit rate (700 = 700C).
abstract final class LxstCodec2Mode {
  static const Map<int, int> headers = {
    700: 0x00,
    1200: 0x01,
    1300: 0x02,
    1400: 0x03,
    1600: 0x04,
    2400: 0x05,
    3200: 0x06,
  };

  /// Bit rate for a mode byte, null when unknown.
  static int? rateFor(int header) {
    for (final e in headers.entries) {
      if (e.value == header) return e.key;
    }
    return null;
  }
}

/// Call duplex modes (`Profiles.MODE_*`).
abstract final class LxstMode {
  static const int fullDuplex = 0x01;
  static const int halfDuplex = 0x02;
}

/// Call profiles (`Telephony.Profiles`): which codec, frame time and jitter
/// buffer both sides use.
abstract final class LxstProfile {
  static const int bandwidthUltraLow = 0x10;
  static const int bandwidthVeryLow = 0x20;
  static const int bandwidthLow = 0x30;
  static const int qualityMedium = 0x40;
  static const int qualityHigh = 0x50;
  static const int qualityMax = 0x60;
  static const int latencyUltraLow = 0x70;
  static const int latencyLow = 0x80;
  static const int streamBalanced = 0x90;
  static const int streamHigh = 0xA0;

  /// The Python default (Opus, 60 ms frames).
  static const int pythonDefault = qualityMedium;

  static const all = [
    bandwidthUltraLow,
    bandwidthVeryLow,
    bandwidthLow,
    qualityMedium,
    qualityHigh,
    qualityMax,
    latencyUltraLow,
    latencyLow,
    streamBalanced,
    streamHigh,
  ];

  /// Codec2 bit rate of a Codec2 profile, null for Opus profiles.
  static int? codec2Rate(int profile) => switch (profile) {
        bandwidthUltraLow => 700,
        bandwidthVeryLow => 1600,
        bandwidthLow => 3200,
        _ => null,
      };

  /// Frame time in milliseconds (`Profiles.get_frame_time`).
  static int frameMs(int profile) => switch (profile) {
        bandwidthUltraLow => 400,
        bandwidthVeryLow => 320,
        bandwidthLow => 200,
        latencyLow => 20,
        latencyUltraLow => 10,
        _ => 60,
      };

  /// Frames the receiver buffers before playing (`get_buffer_frames`).
  static int bufferFrames(int profile) => switch (profile) {
        bandwidthUltraLow || bandwidthVeryLow || bandwidthLow => 2,
        latencyLow => 3,
        latencyUltraLow => 2,
        streamBalanced || streamHigh => 42,
        _ => 5,
      };
}

/// One received audio frame: the codec byte and its payload.
class LxstFrame {
  const LxstFrame(this.codec, this.payload);
  final int codec;
  final Uint8List payload;
}

/// Where a call is.
enum CallPhase {
  /// No call.
  idle,

  /// Outgoing: finding a path and opening the link.
  dialing,

  /// Outgoing: the other phone rings.
  ringing,

  /// Incoming: this phone rings.
  incoming,

  /// Answered, audio is being set up.
  connecting,

  /// Talking.
  established,
}

/// Why a call ended.
enum CallEndReason {
  /// This side hung up (or declined).
  hangup,

  /// The other side hung up.
  remoteHangup,

  /// The other side is on another call or does not take calls from us.
  busy,

  /// The other side declined.
  rejected,

  /// Nobody answered in time.
  noAnswer,

  /// No path to the other side, or the link could not be opened.
  unreachable,
}

/// The call in progress.
class LxstCall {
  LxstCall._(this.link, {required this.outgoing, this.remote});

  final Link link;
  final bool outgoing;

  /// The other side (known once it identified, for incoming calls).
  Identity? remote;
  CallPhase phase = CallPhase.dialing;
  int profile = LxstProfile.pythonDefault;
  int mode = LxstMode.fullDuplex;
  DateTime? establishedAt;
  bool _answered = false;
  bool _terminating = false;
  bool _ringTimedOut = false;
  final List<Timer> _timers = [];

  /// The interface the link runs over (null until known).
  Object? get interface => link.attachedInterface;
}

/// An LXST phone for [identity].
class Telephone {
  Telephone(
    this.transport,
    this.identity, {
    this.ringTime = const Duration(seconds: 60),
    this.waitTime = const Duration(seconds: 70),
    this.pathTimeout = const Duration(seconds: 30),
    this.connectGrace = const Duration(seconds: 15),
    this.chooseProfile,
  }) : destination = Destination.single(
          identity,
          appName,
          [primitive],
          direction: DestinationDirection.inbound,
        ) {
    destination
      ..proofStrategy = ProofStrategy.none
      ..onLinkEstablished = (l) => _incomingLink(l as Link);
    transport.registerDestination(destination);
  }

  static const appName = 'lxst';
  static const primitive = 'telephony';

  final Transport transport;
  final Identity identity;
  final Destination destination;

  /// How long an incoming call rings before it is dropped.
  final Duration ringTime;

  /// How long an outgoing call waits for an answer.
  final Duration waitTime;

  /// How long to wait for a path to the other phone.
  final Duration pathTimeout;

  /// Time after the link request for the other side to start ringing.
  final Duration connectGrace;

  /// Profile to use for a call over [link], given the profile the other side
  /// asked for (null for a call we start). Returning a different profile
  /// makes both sides switch to it. Null keeps the requested one.
  final int? Function(Link link, int? requested)? chooseProfile;

  /// Accepts or refuses a caller (refused callers hear "busy").
  bool Function(Identity caller)? allowCaller;

  /// Set while the app cannot take calls (another call elsewhere).
  bool externallyBusy = false;

  LxstCall? _call;
  LxstCall? get call => _call;

  final _changes = StreamController<LxstCall?>.broadcast();
  final _ended = StreamController<(LxstCall, CallEndReason)>.broadcast();
  final _frames = StreamController<LxstFrame>.broadcast();

  /// The call after every change (null when it ends).
  Stream<LxstCall?> get changes => _changes.stream;

  /// Calls that ended and why.
  Stream<(LxstCall, CallEndReason)> get ended => _ended.stream;

  /// Audio frames of the established call.
  Stream<LxstFrame> get frames => _frames.stream;

  bool get busy => _call != null || externallyBusy;

  /// Destination hash of [identity]'s telephone.
  static Uint8List destinationHashFor(Identity identity) =>
      Destination.hashFor(identity, appName, [primitive]);

  /// Announces this phone (Python phones announce every few hours).
  Future<bool> announce() => transport.announce(destination);

  Future<void> close() async {
    await hangup();
    transport.deregisterDestination(destination);
    await _changes.close();
    await _ended.close();
    await _frames.close();
  }

  // ---------------------------------------------------------------- signals

  Future<void> _signal(Link link, List<int> signals) async {
    if (!link.isActive) return;
    await link.sendPacket(
      Packet.noneContext,
      packb({0: signals}),
    );
  }

  /// Sends one audio frame ([codec] byte + [payload]) on the established
  /// call. Returns false when there is no call to send on.
  Future<bool> sendFrame(int codec, List<int> payload) async {
    final c = _call;
    if (c == null || c.phase != CallPhase.established || !c.link.isActive) {
      return false;
    }
    await c.link.sendPacket(
      Packet.noneContext,
      packb({
        1: Uint8List.fromList([codec, ...payload]),
      }),
    );
    return true;
  }

  /// Asks both sides to switch to [profile] during a call; [force] signals
  /// it even when it is the current one (the other side sends another codec).
  Future<void> switchProfile(int profile, {bool force = false}) async {
    final c = _call;
    if (c == null || (c.profile == profile && !force)) return;
    c.profile = profile;
    _emit();
    if (c.phase == CallPhase.established ||
        c.phase == CallPhase.connecting ||
        (c.outgoing && c.phase == CallPhase.ringing)) {
      await _signal(c.link, [LxstSignal.preferredProfile + profile]);
    }
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(_call);
  }

  // --------------------------------------------------------------- incoming

  void _incomingLink(Link link) {
    if (busy) {
      unawaited(_busyAndClose(link));
      return;
    }
    link
      ..onRemoteIdentified = _callerIdentified
      ..onPacket = ((data, _) => _packet(link, data))
      ..onClosed = _linkClosed;
    unawaited(_signal(link, [LxstSignal.available]));
  }

  Future<void> _busyAndClose(Link link) async {
    await _signal(link, [LxstSignal.busy]);
    await link.teardown();
  }

  void _callerIdentified(Link link, Identity caller) {
    final allow = allowCaller;
    if (busy || (allow != null && !allow(caller))) {
      unawaited(_busyAndClose(link));
      return;
    }
    final c = LxstCall._(link, outgoing: false, remote: caller)
      ..phase = CallPhase.incoming;
    _call = c;
    c._timers.add(Timer(ringTime, () {
      if (_call == c && c.phase == CallPhase.incoming) {
        c._ringTimedOut = true;
        unawaited(_end(c, CallEndReason.noAnswer));
      }
    }));
    unawaited(_signal(link, [LxstSignal.ringing]));
    _emit();
  }

  /// Answers the ringing incoming call. Returns false if there is none.
  Future<bool> answer() async {
    final c = _call;
    if (c == null || c.outgoing || c.phase != CallPhase.incoming) {
      return false;
    }
    c._answered = true;
    final chosen = chooseProfile?.call(c.link, c.profile);
    final signals = <int>[];
    if (chosen != null && chosen != c.profile) {
      c.profile = chosen;
      signals.add(LxstSignal.preferredProfile + chosen);
    }
    c.phase = CallPhase.established;
    c.establishedAt = DateTime.now();
    await _signal(c.link, [
      ...signals,
      LxstSignal.connecting,
      LxstSignal.established,
    ]);
    _emit();
    return true;
  }

  // --------------------------------------------------------------- outgoing

  /// Calls [remote] with [profile] (or what [chooseProfile] picks once the
  /// link is up). Ends at once with [CallEndReason.unreachable] when the
  /// other phone cannot be reached. Returns false when a call is already
  /// in progress.
  Future<bool> dial(Identity remote, {int? profile}) async {
    if (busy) return false;
    final dest = Destination.single(
      remote,
      appName,
      [primitive],
      direction: DestinationDirection.outbound,
    );
    final placeholder = _Dialing(remote);
    _dialing = placeholder;
    _emitDialing(placeholder);
    if (!transport.hasPath(dest.hash)) {
      final found = await transport.awaitPath(dest.hash, timeout: pathTimeout);
      if (_dialing != placeholder) return true; // cancelled
      if (!found) {
        _dialing = null;
        _endDialing(placeholder, CallEndReason.unreachable);
        return true;
      }
    }
    if (_dialing != placeholder) return true;
    final Link link;
    try {
      link = await Link.initiate(transport, dest);
    } on Object {
      _dialing = null;
      _endDialing(placeholder, CallEndReason.unreachable);
      return true;
    }
    _dialing = null;
    final c = LxstCall._(link, outgoing: true, remote: remote)
      ..phase = CallPhase.dialing;
    if (profile != null) c.profile = profile;
    if (placeholder.cancelled) {
      _call = c;
      await _end(c, CallEndReason.hangup);
      return true;
    }
    _call = c;
    link
      ..onPacket = ((data, _) => _packet(link, data))
      ..onClosed = _linkClosed;
    final connectBy = Duration(
          milliseconds: (link.establishmentTimeout * 1000).round(),
        ) +
        connectGrace;
    c._timers
      ..add(Timer(connectBy, () {
        if (_call == c && c.phase == CallPhase.dialing) {
          unawaited(_end(c, CallEndReason.unreachable));
        }
      }))
      ..add(Timer(waitTime, () {
        if (_call == c && c.phase.index < CallPhase.connecting.index) {
          unawaited(_end(c, CallEndReason.noAnswer));
        }
      }));
    _emit();
    unawaited(link.established.then((_) {}, onError: (Object _) {
      if (_call == c && c.phase == CallPhase.dialing) {
        unawaited(_end(c, CallEndReason.unreachable));
      }
    }));
    return true;
  }

  // While a path is looked up there is no link yet: a lightweight stand-in
  // so the app can show "calling" and cancel.
  _Dialing? _dialing;

  /// The identity being dialed before the link exists.
  Identity? get dialing => _dialing?.remote;

  final _dialingC = StreamController<Identity?>.broadcast();

  /// Emits the identity while a path is looked up, null after.
  Stream<Identity?> get dialingChanges => _dialingC.stream;

  void _emitDialing(_Dialing d) {
    if (!_dialingC.isClosed) _dialingC.add(d.remote);
  }

  final _dialFailed = StreamController<(Identity, CallEndReason)>.broadcast();

  /// Calls that ended before a link was opened.
  Stream<(Identity, CallEndReason)> get dialFailed => _dialFailed.stream;

  void _endDialing(_Dialing d, CallEndReason r) {
    if (!_dialingC.isClosed) _dialingC.add(null);
    if (!_dialFailed.isClosed) _dialFailed.add((d.remote, r));
  }

  // ---------------------------------------------------------------- packets

  void _packet(Link link, Uint8List data) {
    final Object? msg;
    try {
      msg = unpackb(data);
    } on Object {
      return;
    }
    if (msg is! Map) return;
    final c = _call;
    if (c == null || c.link != link) return;
    final frames = msg[1];
    if (frames != null &&
        (c.phase == CallPhase.established || c.phase == CallPhase.connecting)) {
      // one frame is bytes, several are a list of bytes
      for (final f in frames is List<int>
          ? [frames]
          : frames is List
              ? frames
              : const []) {
        if (f is List<int> && f.isNotEmpty && !_frames.isClosed) {
          _frames.add(
            LxstFrame(f[0], Uint8List.fromList(f.sublist(1))),
          );
        }
      }
    }
    final sig = msg[0];
    if (sig != null) {
      for (final s in sig is List ? sig : [sig]) {
        if (s is int) _signalled(c, s);
        if (_call != c) return;
      }
    }
  }

  void _signalled(LxstCall c, int s) {
    // an unanswered callee only takes the caller's preferences
    if (!c.outgoing && !c._answered && s < LxstSignal.preferredMode) return;
    if (s == LxstSignal.busy) {
      unawaited(_end(c, CallEndReason.busy));
    } else if (s == LxstSignal.rejected) {
      unawaited(_end(c, CallEndReason.rejected));
    } else if (s == LxstSignal.available) {
      if (c.outgoing) unawaited(c.link.identify(identity));
    } else if (s == LxstSignal.ringing) {
      if (!c.outgoing || c.phase != CallPhase.dialing) return;
      c.phase = CallPhase.ringing;
      final chosen = chooseProfile?.call(c.link, null);
      if (chosen != null) c.profile = chosen;
      unawaited(_signal(c.link, [
        LxstSignal.preferredProfile + c.profile,
        LxstSignal.preferredMode + c.mode,
      ]));
      _emit();
    } else if (s == LxstSignal.connecting) {
      if (!c.outgoing) return;
      c.phase = CallPhase.connecting;
      unawaited(_signal(c.link, [LxstSignal.established]));
      _emit();
    } else if (s == LxstSignal.established) {
      if (!c.outgoing || c.phase == CallPhase.established) return;
      c.phase = CallPhase.established;
      c.establishedAt = DateTime.now();
      for (final t in c._timers) {
        t.cancel();
      }
      _emit();
    } else if (s >= LxstSignal.preferredProfile) {
      final p = s - LxstSignal.preferredProfile;
      if (!c.outgoing && !c._answered) {
        // the caller's wish; answer() may still override it
        c.profile = p;
        return;
      }
      // a wish we cannot follow (e.g. Opus) is answered with our choice;
      // choosers pick the lower bandwidth, so both sides settle
      final chosen = chooseProfile?.call(c.link, p) ?? p;
      c.profile = chosen;
      if (chosen != p) {
        unawaited(_signal(c.link, [LxstSignal.preferredProfile + chosen]));
      }
      _emit();
    } else if (s >= LxstSignal.preferredMode) {
      c.mode = s - LxstSignal.preferredMode;
    }
  }

  void _linkClosed(Link link) {
    final c = _call;
    if (c == null || c.link != link || c._terminating) return;
    final reason = c.outgoing && c.phase == CallPhase.dialing
        ? CallEndReason.unreachable
        : CallEndReason.remoteHangup;
    unawaited(_end(c, reason));
  }

  // ---------------------------------------------------------------- hang up

  /// Hangs up, cancels a call being dialed, or declines a ringing call.
  Future<void> hangup() async {
    final d = _dialing;
    if (d != null) {
      d.cancelled = true;
      _dialing = null;
      _endDialing(d, CallEndReason.hangup);
    }
    final c = _call;
    if (c != null) await _end(c, CallEndReason.hangup);
  }

  Future<void> _end(LxstCall c, CallEndReason reason) async {
    if (c._terminating) return;
    c._terminating = true;
    for (final t in c._timers) {
      t.cancel();
    }
    if (_call == c) _call = null;
    final declined = !c.outgoing &&
        c.phase == CallPhase.incoming &&
        reason == CallEndReason.hangup &&
        !c._ringTimedOut;
    c.phase = CallPhase.idle;
    if (!_ended.isClosed) _ended.add((c, reason));
    _emit();
    if (declined) {
      await _signal(c.link, [LxstSignal.rejected]);
      // Python handles link packets on their own threads: give REJECTED a
      // head start on the teardown so the caller hears "declined"
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if (c.link.status != LinkStatus.closed) await c.link.teardown();
  }
}

class _Dialing {
  _Dialing(this.remote);
  final Identity remote;
  bool cancelled = false;
}
