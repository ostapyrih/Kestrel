import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:record/record.dart';

import 'lxst_codec2.dart';
import 'lxst_opus.dart';

/// The tone a call plays before or after the talking.
enum CallTone {
  /// Silence.
  none,

  /// Outgoing call: the other phone rings.
  ringback,

  /// Incoming call: this phone rings.
  ringing,

  /// The other side is busy or declined.
  busy,
}

/// Microphone and speaker of a call: 16-bit mono PCM at [callAudioRate].
abstract class CallAudio {
  /// Asks for the microphone; false when the user refused.
  Future<bool> hasPermission();

  /// Opens the speaker (playback and tones). Cheap to call again.
  Future<void> open();

  /// Starts the microphone; [onMic] receives PCM chunks of any length.
  /// [speaker] routes a phone's audio to the loudspeaker instead of the
  /// earpiece (desktops always use their output device).
  Future<void> startMic({
    required bool speaker,
    required void Function(Int16List pcm) onMic,
  });

  /// Moves a phone's audio between earpiece and loudspeaker.
  Future<void> setSpeaker(bool on);

  /// Starts playing received audio, buffering [bufferMs] before it starts
  /// and after every underrun (the jitter buffer).
  void startPlayback({required int bufferMs});

  /// Queues received PCM.
  void play(Int16List pcm);

  Future<void> tone(CallTone tone);

  /// Stops everything.
  Future<void> close();
}

/// [CallAudio] with `record` for the microphone (with the platform's echo
/// canceller) and SoLoud for playback.
class PlatformCallAudio implements CallAudio {
  /// [systemSession]: iOS CallKit owns the audio session (category, mode,
  /// activation); the recorder must leave it alone.
  PlatformCallAudio({this.systemSession = false});

  final bool systemSession;

  final _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _mic;
  void Function(Int16List)? _onMic;
  int? _odd; // a byte left over from an odd-length chunk
  AudioSource? _stream;
  SoundHandle? _streamHandle;
  AudioSource? _toneSource;
  SoundHandle? _toneHandle;
  CallTone _tone = CallTone.none;
  bool _speaker = false;
  bool _opened = false;

  /// This call started SoLoud (else desktop voice playback did, and keeps
  /// it).
  bool _ownsEngine = false;

  static bool get _phone => Platform.isAndroid || Platform.isIOS;

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<void> open() async {
    if (_opened) return;
    _opened = true;
    final s = SoLoud.instance;
    if (!s.isInitialized) {
      _ownsEngine = true;
      await s.init(
        sampleRate: 48000,
        bufferSize: 1024,
        channels: Channels.mono,
        // the far end of a call: Android's echo canceller listens to it
        androidAAudioAttributes: AndroidAAudioAttributes.voiceCommunication,
      );
    }
  }

  RecordConfig _config(bool speaker) => RecordConfig(
    encoder: AudioEncoder.pcm16bits,
    sampleRate: callAudioRate,
    numChannels: 1,
    echoCancel: true,
    noiseSuppress: true,
    autoGain: true,
    androidConfig: AndroidRecordConfig(
      audioSource: AndroidAudioSource.voiceCommunication,
      audioManagerMode: AudioManagerMode.modeInCommunication,
      speakerphone: speaker,
    ),
    iosConfig: IosRecordConfig(
      categoryOptions: [
        if (speaker) IosAudioCategoryOption.defaultToSpeaker,
        IosAudioCategoryOption.allowBluetooth,
      ],
    ),
  );

  @override
  Future<void> startMic({
    required bool speaker,
    required void Function(Int16List pcm) onMic,
  }) async {
    _onMic = onMic;
    _speaker = speaker;
    await _mic?.cancel();
    if (systemSession && Platform.isIOS) {
      await _recorder.ios?.manageAudioSession(false);
      if (speaker) await _route(true);
    }
    final stream = await _recorder.startStream(_config(speaker));
    _mic = stream.listen(_chunk);
  }

  void _chunk(Uint8List bytes) {
    final cb = _onMic;
    if (cb == null || bytes.isEmpty) return;
    var b = bytes;
    final odd = _odd;
    if (odd != null) {
      b = Uint8List(bytes.length + 1)
        ..[0] = odd
        ..setRange(1, bytes.length + 1, bytes);
      _odd = null;
    }
    if (b.length.isOdd) {
      _odd = b.last;
      b = Uint8List.sublistView(b, 0, b.length - 1);
    }
    final pcm = Int16List(b.length ~/ 2);
    final view = ByteData.sublistView(b);
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] = view.getInt16(i * 2, Endian.little);
    }
    cb(pcm);
  }

  @override
  Future<void> setSpeaker(bool on) async {
    if (on == _speaker) return;
    _speaker = on;
    if (systemSession && Platform.isIOS) {
      // CallKit's session: change the route, keep the voice-chat mode
      await _route(on);
      return;
    }
    final cb = _onMic;
    // the route belongs to the recording session: restart it
    if (cb != null && _phone) {
      await _mic?.cancel();
      await _recorder.stop();
      await startMic(speaker: on, onMic: cb);
    }
  }

  Future<void> _route(bool speaker) async =>
      _recorder.ios?.setAudioSessionCategory(
        options: [
          IosAudioCategoryOptions.allowBluetooth,
          if (speaker) IosAudioCategoryOptions.defaultToSpeaker,
        ],
      );

  @override
  void startPlayback({required int bufferMs}) {
    final s = SoLoud.instance;
    if (!s.isInitialized || _stream != null) return;
    final src = s.setBufferStream(
      maxBufferSizeDuration: const Duration(minutes: 10),
      bufferingType: BufferingType.released,
      bufferingTimeNeeds: bufferMs / 1000,
      sampleRate: callAudioRate,
      channels: Channels.mono,
      format: BufferType.s16le,
    );
    _stream = src;
    _streamHandle = s.play(src);
  }

  @override
  void play(Int16List pcm) {
    final src = _stream;
    if (src == null || pcm.isEmpty) return;
    try {
      SoLoud.instance.addAudioDataStream(
        src,
        Uint8List.view(pcm.buffer, pcm.offsetInBytes, pcm.lengthInBytes),
      );
    } on Object {
      // a full buffer drops the frame
    }
  }

  @override
  Future<void> tone(CallTone tone) async {
    if (tone == _tone) return;
    _tone = tone;
    final s = SoLoud.instance;
    if (!s.isInitialized) return;
    final h = _toneHandle;
    _toneHandle = null;
    if (h != null) await s.stop(h);
    final old = _toneSource;
    _toneSource = null;
    if (old != null) await s.disposeSource(old);
    if (tone == CallTone.none) return;
    final src = await s.loadMem('call-${tone.name}.wav', callToneWav(tone));
    _toneSource = src;
    _toneHandle = s.play(src, looping: tone != CallTone.busy);
  }

  @override
  Future<void> close() async {
    _onMic = null;
    await _mic?.cancel();
    _mic = null;
    try {
      await _recorder.stop();
    } on Object {
      // not recording
    }
    final s = SoLoud.instance;
    if (s.isInitialized) {
      await tone(CallTone.none);
      final h = _streamHandle;
      if (h != null) await s.stop(h);
      final src = _stream;
      if (src != null) await s.disposeSource(src);
      if (_ownsEngine) s.deinit();
    }
    _ownsEngine = false;
    _stream = null;
    _streamHandle = null;
    _tone = CallTone.none;
    _opened = false;
  }
}

/// One period of [tone] as a WAV file (16-bit mono, [callSampleRate]); the
/// ringback and ringing tones loop.
Uint8List callToneWav(CallTone tone) {
  // (frequency Hz, on ms, off ms, repeats)
  final (List<double> freqs, int onMs, int offMs, int repeats) = switch (tone) {
    // ITU-T E.180 European ringback: 425 Hz, 1 s on, 4 s off
    CallTone.ringback => ([425.0], 1000, 4000, 1),
    // two short chirps, then a pause
    CallTone.ringing => ([660.0, 880.0], 400, 200, 2),
    // busy: 425 Hz, 0.5 s on, 0.5 s off, four times
    CallTone.busy => ([425.0], 500, 500, 4),
    CallTone.none => (<double>[], 0, 0, 0),
  };
  final pcm = <int>[];
  const rate = callSampleRate;
  final onN = rate * onMs ~/ 1000;
  final offN = rate * offMs ~/ 1000;
  final fade = rate * 10 ~/ 1000;
  for (var r = 0; r < repeats; r++) {
    for (var i = 0; i < onN; i++) {
      var v = 0.0;
      for (final f in freqs) {
        v += math.sin(2 * math.pi * f * i / rate);
      }
      v /= freqs.length;
      final edge = math.min(1.0, math.min(i, onN - i) / fade);
      pcm.add((v * edge * 0.3 * 32767).round());
    }
    pcm.addAll(List.filled(offN, 0));
  }
  if (tone == CallTone.ringing) pcm.addAll(List.filled(rate * 2, 0));
  final data = Int16List.fromList(pcm);
  final out = Uint8List(44 + data.lengthInBytes);
  final v = ByteData.sublistView(out);
  out.setAll(0, 'RIFF'.codeUnits);
  v.setUint32(4, out.length - 8, Endian.little);
  out.setAll(8, 'WAVEfmt '.codeUnits);
  v
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  out.setAll(36, 'data'.codeUnits);
  v.setUint32(40, data.lengthInBytes, Endian.little);
  for (var i = 0; i < data.length; i++) {
    v.setInt16(44 + i * 2, data[i], Endian.little);
  }
  return out;
}
