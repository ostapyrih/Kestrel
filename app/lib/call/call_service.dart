import 'dart:async';
import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import '../storage/repo.dart';
import 'call_audio.dart';
import 'call_profile.dart';
import 'lxst_codec2.dart';

/// What the call screen shows.
class CallView {
  const CallView({
    required this.phase,
    required this.peerHash,
    required this.name,
    required this.outgoing,
    this.chatId,
    this.establishedAt,
    this.profile = LxstProfile.bandwidthLow,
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

  /// Codec2 bit rate of the call (700 = 700C).
  int get codec2Rate => LxstProfile.codec2Rate(profile) ?? 3200;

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

/// Runs calls on the node's [Telephone]: tones, microphone, Codec2 and
/// playback, and the state the call screen shows.
class CallService {
  CallService({
    required this.repo,
    required Telephone? Function() telephone,
    required Stream<Telephone?> telephoneChanges,
    CallAudio Function()? audio,
    this.endedLinger = const Duration(seconds: 2),
  }) : _audioFactory = audio ?? PlatformCallAudio.new {
    _attach(telephone());
    _phoneSub = telephoneChanges.listen(_attach);
  }

  final Repo repo;
  final CallAudio Function() _audioFactory;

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
  Codec2Stream? _encoder;
  final _decoder = Codec2Receiver();
  final List<int> _micBuffer = [];
  Timer? _linger;
  DateTime? _lastOpusComplaint;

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

  Future<String> _nameFor(String peerHash) async {
    final p = await repo.peer(peerHash);
    final n = p?.displayName?.trim();
    return (n == null || n.isEmpty) ? shortHash(peerHash) : n;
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
        chatId: chatId ?? await repo.findChatId('B', peerHash),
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
        chatId: await repo.findChatId('B', hash),
        outgoing: false,
        profile: c.profile,
        viaLora: lora,
      );
      _set(v);
      try {
        await _audio?.open();
        await _audio?.tone(CallTone.ringing);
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
      await _startMedia(c.profile);
    } else if (wasEstablished && _encoder?.rate != v.codec2Rate) {
      _encoder?.close();
      _encoder = Codec2Stream(_view!.codec2Rate);
    }
  }

  Future<void> _startMedia(int profile) async {
    final audio = _audio;
    final v = _view;
    if (audio == null || v == null) return;
    await audio.tone(CallTone.none);
    _encoder?.close();
    _encoder = Codec2Stream(LxstProfile.codec2Rate(profile) ?? 3200);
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
    try {
      await audio.startMic(speaker: v.speaker, onMic: _onMic);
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
    final frameSamples =
        callSampleRate * LxstProfile.frameMs(v.profile) ~/ 1000;
    while (_micBuffer.length >= frameSamples) {
      final chunk = Int16List.fromList(_micBuffer.sublist(0, frameSamples));
      _micBuffer.removeRange(0, frameSamples);
      // muted: nothing on the air (the other side hears silence)
      if (v.muted) continue;
      unawaited(phone.sendFrame(LxstCodec.codec2, enc.encode(chunk)));
    }
  }

  void _onFrame(LxstFrame f) {
    if (f.codec == LxstCodec.codec2) {
      final pcm = _decoder.decode(f.payload);
      if (pcm != null) _audio?.play(pcm);
      return;
    }
    // Opus or raw: ask the other side to switch to our Codec2 profile
    final now = DateTime.now();
    final last = _lastOpusComplaint;
    final phone = _phone;
    final c = phone?.call;
    if (phone == null || c == null) return;
    if (last == null || now.difference(last) > const Duration(seconds: 3)) {
      _lastOpusComplaint = now;
      final p = LxstProfile.codec2Rate(c.profile) != null
          ? c.profile
          : LxstProfile.bandwidthLow;
      unawaited(phone.switchProfile(p, force: true));
    }
  }

  void _onEnded(CallEndReason reason) => unawaited(_finish(reason));

  Future<void> _finish(CallEndReason reason) async {
    final v = _view;
    final audio = _audio;
    _audio = null;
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
    await _phoneSub.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _views.close();
  }
}
