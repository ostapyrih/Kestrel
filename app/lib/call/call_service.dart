import 'dart:async';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import '../storage/repo.dart';
import 'call_audio.dart';
import 'call_profile.dart';
import 'call_codec.dart';
import 'system_call_ui.dart';

/// What the call screen shows.
class CallView {
  const CallView({
    required this.phase,
    required this.peerHash,
    required this.name,
    required this.outgoing,
    this.chatId,
    this.establishedAt,
    this.profile = LxstProfile.qualityHigh,
    this.viaLora = false,
    this.muted = false,
    this.speaker = false,
    this.ended,
    this.noMicrophone = false,
  });

  /// [CallPhase.idle] with [ended] set: the call just ended (shown briefly).
  final CallPhase phase;

  /// LXMF address of the other side (hex).
  final String peerHash;
  final String name;
  final bool outgoing;

  /// The chat with the other side, if there is one.
  final int? chatId;
  final DateTime? establishedAt;
  final int profile;

  /// The call runs over an RNode.
  final bool viaLora;
  final bool muted;
  final bool speaker;
  final CallEndReason? ended;

  /// The microphone was refused: the other side hears nothing.
  final bool noMicrophone;

  bool get active => phase != CallPhase.idle;

  /// Codec2 bit rate of the call (700 = 700C), null for Opus.
  int? get codec2Rate => LxstProfile.codec2Rate(profile);

  /// The codec as the call screen shows it (`Opus 16k`, `Codec2 700C`).
  String get codecLabel => callCodecLabel(profile);

  CallView copyWith({
    CallPhase? phase,
    String? name,
    int? chatId,
    DateTime? establishedAt,
    int? profile,
    bool? viaLora,
    bool? muted,
    bool? speaker,
    CallEndReason? ended,
    bool? noMicrophone,
  }) => CallView(
    phase: phase ?? this.phase,
    peerHash: peerHash,
    name: name ?? this.name,
    outgoing: outgoing,
    chatId: chatId ?? this.chatId,
    establishedAt: establishedAt ?? this.establishedAt,
    profile: profile ?? this.profile,
    viaLora: viaLora ?? this.viaLora,
    muted: muted ?? this.muted,
    speaker: speaker ?? this.speaker,
    ended: ended ?? this.ended,
    noMicrophone: noMicrophone ?? this.noMicrophone,
  );
}

/// Why a call could not start.
enum CallStartError {
  /// Another call is in progress.
  busy,

  /// The contact's key is unknown (no announce heard yet).
  unknownKey,
}

/// Runs calls on the node's [Telephone]: tones, microphone, Opus or Codec2
/// and playback, and the state the call screen shows.
class CallService {
  CallService({
    required this.repo,
    required Telephone? Function() telephone,
    required Stream<Telephone?> telephoneChanges,
    CallAudio Function()? audio,
    this.system,
    this.endedLinger = const Duration(seconds: 2),
    this.ringTime = const Duration(seconds: 60),
    this.sessionWait = const Duration(seconds: 3),
  }) : _audioFactory =
           audio ??
           (() => PlatformCallAudio(
             systemSession: system?.ownsAudioSession ?? false,
           )) {
    _attach(telephone());
    _phoneSub = telephoneChanges.listen(_attach);
    _systemSub = system?.events.listen(_onSystem);
  }

  final Repo repo;
  final CallAudio Function() _audioFactory;

  /// The phone's own call screen (CallKit, Telecom); null on desktops.
  final SystemCallUi? system;

  /// How long the system screen rings an incoming call.
  final Duration ringTime;

  /// iOS: how long the microphone waits for CallKit's audio session.
  final Duration sessionWait;
  StreamSubscription<SystemCallEvent>? _systemSub;

  /// The call's id in [system].
  String? _systemId;
  Completer<void>? _session;
  bool _answering = false;

  /// How long the "call ended" screen stays.
  final Duration endedLinger;

  late final StreamSubscription<Telephone?> _phoneSub;
  final List<StreamSubscription<Object?>> _subs = [];
  Telephone? _phone;

  CallView? _view;
  final _views = StreamController<CallView?>.broadcast();

  /// The call (or the call that just ended), null when there is none.
  CallView? get view => _view;
  Stream<CallView?> get views => _views.stream;

  CallAudio? _audio;
  CallEncoder? _encoder;
  final _decoder = CallDecoder();
  final List<int> _micBuffer = [];
  Timer? _linger;
  DateTime? _lastRawComplaint;

  void _set(CallView? v) {
    _view = v;
    if (!_views.isClosed) _views.add(v);
  }

  void _attach(Telephone? phone) {
    if (identical(phone, _phone)) return;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    _phone = phone;
    if (phone == null) {
      if (_view?.active ?? false) unawaited(_finish(CallEndReason.hangup));
      return;
    }
    _subs
      ..add(phone.changes.listen(_onCall))
      ..add(phone.ended.listen((e) => _onEnded(e.$2)))
      ..add(phone.dialFailed.listen((e) => _onEnded(e.$2)))
      ..add(phone.frames.listen(_onFrame));
  }

  /// LXMF delivery address of [identity] (hex).
  static String lxmfAddressOf(Identity identity) =>
      toHex(Destination.hashFor(identity, 'lxmf', ['delivery']));

  // The database may be closing (the app shuts down while a call comes
  // in): the call still rings with the short address and no chat.
  Future<String> _nameFor(String peerHash) async {
    try {
      final p = await repo.peer(peerHash);
      final n = p?.displayName?.trim();
      if (n != null && n.isNotEmpty) return n;
    } on Object {
      // no database
    }
    return shortHash(peerHash);
  }

  Future<int?> _chatFor(String peerHash) async {
    try {
      return await repo.findChatId('B', peerHash);
    } on Object {
      return null;
    }
  }

  // ------------------------------------------------------------------ dial

  /// Calls the owner of LXMF address [peerHash].
  Future<CallStartError?> call(
    String peerHash, {
    String? name,
    int? chatId,
  }) async {
    final phone = _phone;
    if (phone == null || phone.busy || (_view?.active ?? false)) {
      return CallStartError.busy;
    }
    final id = phone.transport.recallIdentity(fromHex(peerHash));
    if (id == null) return CallStartError.unknownKey;
    _linger?.cancel();
    final audio = _audio = _audioFactory();
    _set(
      CallView(
        phase: CallPhase.dialing,
        peerHash: peerHash,
        name: name ?? await _nameFor(peerHash),
        chatId: chatId ?? await _chatFor(peerHash),
        outgoing: true,
      ),
    );
    // ask for the microphone before the other side answers
    final mic = await audio.hasPermission();
    if (!mic) _set(_view?.copyWith(noMicrophone: true));
    try {
      await audio.open();
    } on Object {
      // no speaker: the call still carries our voice
    }
    final ui = system;
    final v = _view;
    if (ui != null && v != null) {
      final sid = _systemId = newCallUuid();
      _session = Completer<void>();
      await ui.outgoing(id: sid, name: v.name, handle: peerHash);
    }
    await phone.dial(id, profile: chooseProfileFor(phone, id));
    return null;
  }

  /// The profile for our own call: what the path's first hop allows.
  static int chooseProfileFor(Telephone phone, Identity remote) =>
      chooseCallProfile(
        phone.transport.nextHopInterface(Telephone.destinationHashFor(remote)),
        null,
      );

  // ---------------------------------------------------------------- events

  Future<void> _onCall(LxstCall? c) async {
    if (c == null) return;
    final remote = c.remote;
    if (remote == null) return;
    final lora = c.link.attachedInterface is RNodeInterface;
    var v = _view;
    if (v == null || !v.active) {
      // a new incoming call
      if (c.outgoing || c.phase != CallPhase.incoming) return;
      _linger?.cancel();
      final hash = lxmfAddressOf(remote);
      _audio = _audioFactory();
      v = CallView(
        phase: CallPhase.incoming,
        peerHash: hash,
        name: await _nameFor(hash),
        chatId: await _chatFor(hash),
        outgoing: false,
        profile: c.profile,
        viaLora: lora,
      );
      _set(v);
      _answering = false;
      final ui = system;
      if (ui != null) {
        final sid = _systemId = newCallUuid();
        _session = Completer<void>();
        await ui.incoming(
          id: sid,
          name: v.name,
          handle: hash,
          ringTime: ringTime,
        );
      }
      try {
        await _audio?.open();
        // the system screen rings with the phone's own ringtone
        if (!(ui?.ringsItself ?? false)) await _audio?.tone(CallTone.ringing);
      } on Object {
        // no speaker
      }
      return;
    }
    final wasEstablished = v.phase == CallPhase.established;
    _set(
      v.copyWith(
        phase: c.phase,
        profile: c.profile,
        viaLora: lora,
        establishedAt: c.establishedAt,
      ),
    );
    if (c.phase == CallPhase.ringing) {
      await _audio?.tone(CallTone.ringback);
    } else if (c.phase == CallPhase.established && !wasEstablished) {
      final sid = _systemId;
      if (v.outgoing && sid != null) {
        await system?.connected(sid, outgoing: true);
      }
      await _startMedia(c.profile);
    } else if (wasEstablished && _encoder?.profile != c.profile) {
      // the profile switched mid-call
      _encoder?.close();
      _encoder = CallEncoder(c.profile);
      _micBuffer.clear();
    }
  }

  Future<void> _startMedia(int profile) async {
    final audio = _audio;
    final v = _view;
    if (audio == null || v == null) return;
    await audio.tone(CallTone.none);
    _encoder?.close();
    _encoder = CallEncoder(profile);
    _micBuffer.clear();
    try {
      audio.startPlayback(
        bufferMs:
            LxstProfile.frameMs(profile) * LxstProfile.bufferFrames(profile),
      );
    } on Object {
      // no speaker
    }
    if (v.noMicrophone) return;
    final session = _session;
    if ((system?.ownsAudioSession ?? false) && session != null) {
      // iOS: CallKit activates the session after the answer/start action
      await session.future.timeout(sessionWait, onTimeout: () {});
      if (!identical(_audio, audio)) return;
    }
    try {
      await audio.startMic(speaker: _view?.speaker ?? v.speaker, onMic: _onMic);
    } on Object {
      _set(_view?.copyWith(noMicrophone: true));
    }
  }

  void _onMic(Int16List pcm) {
    final v = _view;
    final enc = _encoder;
    final phone = _phone;
    if (v == null || enc == null || phone == null) return;
    if (v.phase != CallPhase.established) return;
    _micBuffer.addAll(pcm);
    final frameSamples = enc.frameSamples;
    while (_micBuffer.length >= frameSamples) {
      final chunk = Int16List.fromList(_micBuffer.sublist(0, frameSamples));
      _micBuffer.removeRange(0, frameSamples);
      // muted: nothing on the air (the other side hears silence)
      if (_view?.muted ?? v.muted) continue;
      final frame = enc.encode(chunk);
      if (frame != null) unawaited(phone.sendFrame(frame.$1, frame.$2));
    }
  }

  void _onFrame(LxstFrame f) {
    if (f.codec == LxstCodec.codec2 || f.codec == LxstCodec.opus) {
      final pcm = _decoder.decode(f);
      if (pcm != null) _audio?.play(pcm);
      return;
    }
    // raw audio: ask the other side to switch to our profile
    final now = DateTime.now();
    final last = _lastRawComplaint;
    final phone = _phone;
    final c = phone?.call;
    if (phone == null || c == null) return;
    if (last == null || now.difference(last) > const Duration(seconds: 3)) {
      _lastRawComplaint = now;
      unawaited(phone.switchProfile(c.profile, force: true));
    }
  }

  void _onEnded(CallEndReason reason) => unawaited(_finish(reason));

  Future<void> _finish(CallEndReason reason) async {
    final v = _view;
    final audio = _audio;
    _audio = null;
    final sid = _systemId;
    _systemId = null;
    _session = null;
    _answering = false;
    if (sid != null) unawaited(system?.ended(sid));
    _encoder?.close();
    _encoder = null;
    _decoder.close();
    _micBuffer.clear();
    if (v == null) {
      await audio?.close();
      return;
    }
    _set(v.copyWith(phase: CallPhase.idle, ended: reason));
    if (audio != null) {
      if ((reason == CallEndReason.busy || reason == CallEndReason.rejected) &&
          v.outgoing) {
        try {
          await audio.tone(CallTone.busy);
          await Future<void>.delayed(endedLinger);
        } on Object {
          // no speaker
        }
      }
      await audio.close();
    }
    _linger?.cancel();
    _linger = Timer(endedLinger, () {
      if (!(_view?.active ?? true)) _set(null);
    });
  }

  // --------------------------------------------------------------- actions

  Future<void> answer() async {
    final phone = _phone;
    final v = _view;
    if (phone == null || v == null || v.phase != CallPhase.incoming) return;
    if (_answering) return;
    _answering = true;
    final sid = _systemId;
    // answered here or in the system screen: the system shows the call as
    // ongoing (iOS: CallKit answers, which activates the audio session)
    if (sid != null) unawaited(system?.connected(sid, outgoing: false));
    await _audio?.tone(CallTone.none);
    final audio = _audio;
    if (audio != null && !await audio.hasPermission()) {
      _set(_view?.copyWith(noMicrophone: true));
    }
    await phone.answer();
  }

  Future<void> hangup() async {
    final phone = _phone;
    if (phone == null) {
      await _finish(CallEndReason.hangup);
      return;
    }
    await phone.hangup();
    // the phone may hold nothing (e.g. the link never came up)
    if (_view?.active ?? false) await _finish(CallEndReason.hangup);
  }

  void toggleMute() {
    final v = _view;
    if (v == null || !v.active) return;
    _set(v.copyWith(muted: !v.muted));
    final sid = _systemId;
    if (sid != null) unawaited(system?.muted(sid, muted: !v.muted));
  }

  void _onSystem(SystemCallEvent e) {
    if (e is SystemCallAudioSession) {
      final s = _session;
      if (e.active && s != null && !s.isCompleted) s.complete();
      return;
    }
    if (e.id != _systemId) return;
    final v = _view;
    if (v == null || !v.active) return;
    switch (e) {
      case SystemCallAnswered():
        unawaited(answer());
      case SystemCallEnded():
        unawaited(hangup());
      case SystemCallMuted(:final muted):
        if (muted != v.muted) _set(v.copyWith(muted: muted));
      case SystemCallAudioSession():
        break;
    }
  }

  Future<void> toggleSpeaker() async {
    final v = _view;
    if (v == null || !v.active) return;
    _set(v.copyWith(speaker: !v.speaker));
    await _audio?.setSpeaker(!v.speaker);
  }

  /// Hides the "call ended" screen.
  void dismiss() {
    if (!(_view?.active ?? true)) _set(null);
  }

  Future<void> close() async {
    await hangup();
    _linger?.cancel();
    await _systemSub?.cancel();
    await _phoneSub.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _views.close();
  }
}
