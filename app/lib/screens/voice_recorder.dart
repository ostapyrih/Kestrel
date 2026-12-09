import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import '../node/voice_attachment.dart';
import '../storage/message_attachment.dart';

/// Microphone PCM source of [VoiceRecordController] (replaced in tests).
abstract interface class VoiceInput {
  Future<bool> hasPermission();

  /// Ids of the microphones the system offers; empty when there is none.
  Future<List<String>> devices();

  /// 16-bit little-endian mono PCM at [voiceSampleRate], from [device] or
  /// the system's default input.
  Future<Stream<Uint8List>> start({String? device});
  Future<void> stop();
  Future<void> dispose();
}

class RecordVoiceInput implements VoiceInput {
  final _recorder = AudioRecorder();

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<List<String>> devices() async => [
    for (final device in await _recorder.listInputDevices()) device.id,
  ];

  @override
  Future<Stream<Uint8List>> start({String? device}) => _recorder.startStream(
    RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: voiceSampleRate,
      numChannels: 1,
      device: device == null ? null : InputDevice(id: device, label: ''),
    ),
  );

  @override
  Future<void> stop() async {
    await _recorder.stop();
  }

  @override
  Future<void> dispose() => _recorder.dispose();
}

class VoicePermissionDenied implements Exception {
  const VoicePermissionDenied();
}

/// The system has no microphone (a Mac mini, or a MacBook with its lid
/// closed and nothing plugged in).
class VoiceNoMicrophone implements Exception {
  const VoiceNoMicrophone();
}

/// The microphone is there but would not record.
class VoiceMicrophoneFailed implements Exception {
  const VoiceMicrophoneFailed(this.cause);
  final Object? cause;

  @override
  String toString() => 'VoiceMicrophoneFailed: $cause';
}

/// Makes the chat composer's recorder (tests swap the microphone).
final voiceRecorderProvider = Provider<VoiceRecordController Function()>(
  (_) => VoiceRecordController.new,
);

enum VoiceRecordState {
  idle,

  /// Waiting for the microphone (permission prompt, recorder start-up).
  starting,
  recording,

  /// The length limit was reached: the recording waits to be sent.
  full,
}

/// Hold-to-record voice messages: the microphone, the live level meter
/// and the recorded PCM. The composer drives it with [start], [lock],
/// [slide], [finish] and [cancel].
class VoiceRecordController extends ChangeNotifier {
  VoiceRecordController({
    VoiceInput Function()? input,
    MessageAttachment Function(Uint8List pcm, {int mode})? encode,
  }) : _newInput = input ?? RecordVoiceInput.new,
       _encode = encode ?? encodeVoiceAttachment;

  final VoiceInput Function() _newInput;
  final MessageAttachment Function(Uint8List pcm, {int mode}) _encode;

  /// LXMF audio mode [finish] encodes in: clearer on a fast link
  /// ([codec2VoiceFastMode]), smaller for LoRa ([codec2VoiceSendMode]).
  int sendMode = codec2VoiceSendMode;

  static const _limitBytes = voiceSampleRate * maxVoiceSeconds * 2;

  /// Shorter holds are taken for a slip and dropped.
  static const minDuration = Duration(milliseconds: 500);

  /// One waveform bar per 50 ms of sound.
  static const _windowSamples = voiceSampleRate ~/ 20;

  VoiceRecordState _state = VoiceRecordState.idle;
  VoiceRecordState get state => _state;
  bool get active => _state != VoiceRecordState.idle;

  /// Hands-free: the finger was slid up to the lock (or the mic was
  /// tapped), so lifting it no longer sends.
  bool _locked = false;
  bool get locked => _locked;

  /// How far the finger slid toward cancel, 0 to 1.
  double _slide = 0;
  double get slide => _slide;

  final _levels = <double>[];

  /// Loudness of each 50 ms window so far, 0 to 1.
  List<double> get levels => List.unmodifiable(_levels);

  /// The latest window's loudness, 0 to 1.
  double get level => _levels.isEmpty ? 0 : _levels.last;

  final _pcm = BytesBuilder(copy: false);
  int _bytes = 0;

  Duration get elapsed =>
      Duration(microseconds: _bytes * 1000000 ~/ (voiceSampleRate * 2));

  VoiceInput? _input;
  Future<void>? _starting;
  StreamSubscription<Uint8List>? _subscription;
  Object? _error;

  // Samples of the window not yet turned into a level.
  double _windowSum = 0;
  int _windowCount = 0;
  int? _oddByte;

  /// Starts recording. [locked]: hands-free from the start (a tap on the
  /// mic instead of a hold). Throws if the microphone is not available.
  Future<void> start({bool locked = false}) async {
    if (_input != null) return;
    final input = _input = _newInput();
    _reset();
    _locked = locked;
    _state = VoiceRecordState.starting;
    notifyListeners();
    final completer = Completer<void>();
    _starting = completer.future;
    try {
      if (!await input.hasPermission()) {
        throw const VoicePermissionDenied();
      }
      if (_input != input) return;
      final stream = await _open(input);
      if (stream == null) return;
      if (_input != input) {
        await input.stop();
        return;
      }
      _subscription = stream.listen(
        _add,
        onError: (Object error) {
          _error = VoiceMicrophoneFailed(error);
          unawaited(_stopInput());
        },
        onDone: () {
          // The system ended the take (the input went away or failed).
          // What was recorded stays to send; nothing at all is a failure.
          if (_input != input || _state != VoiceRecordState.recording) return;
          if (_bytes == 0) _error = const VoiceMicrophoneFailed('no sound');
          _state = VoiceRecordState.full;
          notifyListeners();
        },
      );
      _state = VoiceRecordState.recording;
      notifyListeners();
    } on Object {
      // A cancel meanwhile disposes the input itself (see [_close]), and
      // nobody waits for this recording any more.
      if (_input != input) return;
      _input = null;
      _reset();
      notifyListeners();
      await input.dispose();
      rethrow;
    } finally {
      completer.complete();
    }
  }

  /// Opens the default input, then each other microphone in turn: the
  /// default can be one that does not record (a virtual device, a closed
  /// MacBook lid, a headset that just went away). Null after a cancel.
  Future<Stream<Uint8List>?> _open(VoiceInput input) async {
    Object failure;
    try {
      return await input.start();
    } on Object catch (e) {
      failure = e;
    }
    List<String> devices;
    try {
      devices = await input.devices();
    } on Object {
      devices = const [];
    }
    if (_input != input) return null;
    if (devices.isEmpty) throw const VoiceNoMicrophone();
    for (final device in devices) {
      if (_input != input) return null;
      try {
        return await input.start(device: device);
      } on Object catch (e) {
        failure = e;
      }
    }
    throw VoiceMicrophoneFailed(failure);
  }

  void lock() {
    if (!active || _locked) return;
    _locked = true;
    _slide = 0;
    notifyListeners();
  }

  void setSlide(double progress) {
    final value = progress.clamp(0.0, 1.0);
    if (!active || _locked || value == _slide) return;
    _slide = value;
    notifyListeners();
  }

  /// Stops and returns the recording, or null when there is nothing worth
  /// sending (too short, or the microphone never started).
  Future<MessageAttachment?> finish() async {
    final input = _input;
    if (input == null) return null;
    if (_state == VoiceRecordState.starting) {
      await cancel();
      return null;
    }
    await _stopInput();
    final error = _error;
    final data = _pcm.takeBytes();
    final long = elapsed >= minDuration;
    await _close();
    if (error != null) throw error;
    if (!long || data.isEmpty) return null;
    return _encode(data, mode: sendMode);
  }

  Future<void> cancel() => _close();

  Future<void> _close() async {
    final input = _input;
    if (input == null) return;
    _input = null;
    final starting = _starting;
    final subscription = _subscription;
    final running = _state == VoiceRecordState.recording;
    _subscription = null;
    _reset();
    notifyListeners();
    if (starting != null) await starting;
    try {
      // Stop first so the recorder ends its stream; the samples are no
      // longer needed, so the cancel is not waited for.
      if (running) await input.stop();
      unawaited(subscription?.cancel());
    } finally {
      await input.dispose();
    }
  }

  Future<void> _stopInput() async {
    final input = _input;
    final subscription = _subscription;
    if (input == null || subscription == null) return;
    if (_state == VoiceRecordState.full) return;
    _state = VoiceRecordState.full;
    notifyListeners();
    try {
      await input.stop();
    } on Object catch (error) {
      _error ??= VoiceMicrophoneFailed(error);
    }
  }

  void _reset() {
    _state = VoiceRecordState.idle;
    _locked = false;
    _slide = 0;
    _levels.clear();
    _pcm.clear();
    _bytes = 0;
    _error = null;
    _starting = null;
    _windowSum = 0;
    _windowCount = 0;
    _oddByte = null;
  }

  void _add(Uint8List chunk) {
    if (_state != VoiceRecordState.recording) return;
    final remaining = _limitBytes - _bytes;
    final take = chunk.length <= remaining
        ? chunk
        : Uint8List.sublistView(chunk, 0, remaining);
    _pcm.add(take);
    _bytes += take.length;
    _measure(take);
    notifyListeners();
    if (_bytes >= _limitBytes) unawaited(_stopInput());
  }

  void _measure(Uint8List bytes) {
    var i = 0;
    if (_oddByte != null && bytes.isNotEmpty) {
      _sample(_oddByte! | (bytes[0] << 8));
      _oddByte = null;
      i = 1;
    }
    for (; i + 1 < bytes.length; i += 2) {
      _sample(bytes[i] | (bytes[i + 1] << 8));
    }
    if (i < bytes.length) _oddByte = bytes[i];
  }

  void _sample(int raw) {
    final value = (raw >= 0x8000 ? raw - 0x10000 : raw) / 32768;
    _windowSum += value * value;
    if (++_windowCount < _windowSamples) return;
    _levels.add(voiceLevel(math.sqrt(_windowSum / _windowCount)));
    _windowSum = 0;
    _windowCount = 0;
  }
}

/// Maps an RMS amplitude (0 to 1) to a bar height (0 to 1) on a 50 dB
/// scale, so quiet speech still moves the bars.
@visibleForTesting
double voiceLevel(double rms) {
  if (rms <= 0) return 0;
  final db = 20 * math.log(rms) / math.ln10;
  return ((db + 50) / 50).clamp(0.0, 1.0);
}
