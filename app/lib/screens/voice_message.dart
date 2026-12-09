import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/strings.dart';
import '../node/voice_attachment.dart';
import '../storage/message_attachment.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';

/// Plays a voice message's WAV (replaced in tests).
abstract interface class VoicePlayback {
  /// Position while playing; ends when the recording does.
  Stream<Duration> get position;
  Stream<void> get completed;
  Future<void> play(Uint8List wav, {Duration from = Duration.zero});
  Future<void> pause();
  Future<void> dispose();
}

class AudioVoicePlayback implements VoicePlayback {
  final _player = AudioPlayer();
  Directory? _temporary;
  String? _path;
  Uint8List? _wav;

  @override
  Stream<Duration> get position => _player.onPositionChanged;

  @override
  Stream<void> get completed => _player.onPlayerComplete;

  @override
  Future<void> play(Uint8List wav, {Duration from = Duration.zero}) async {
    if (!identical(wav, _wav)) {
      _temporary ??= await (await getTemporaryDirectory()).createTemp(
        'kestrel-voice-',
      );
      final file = await File('${_temporary!.path}/voice.wav')
          .writeAsBytes(wav);
      _path = file.path;
      _wav = wav;
      await _player.setSource(DeviceFileSource(_path!, mimeType: 'audio/wav'));
    }
    if (from > Duration.zero) await _player.seek(from);
    await _player.resume();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> dispose() async {
    try {
      await _player.dispose();
    } finally {
      await _temporary?.delete(recursive: true);
    }
  }
}

final voicePlaybackProvider = Provider<VoicePlayback Function()>(
  (_) => AudioVoicePlayback.new,
);

/// The one voice message playing now: starting another pauses it.
_VoiceMessageState? _playing;

/// A voice message inside its bubble, as in Telegram: play or pause,
/// the recording's waveform filling as it plays (tap or drag it to seek),
/// and its length, or the time left while it plays.
class VoiceMessage extends ConsumerStatefulWidget {
  const VoiceMessage({super.key, required this.file, required this.out});

  final MessageAttachment file;
  final bool out;

  @override
  ConsumerState<VoiceMessage> createState() => _VoiceMessageState();
}

class _VoiceMessageState extends ConsumerState<VoiceMessage> {
  VoicePreview? _preview;
  bool _failed = false;
  VoicePlayback? _player;
  final _subscriptions = <StreamSubscription<void>>[];
  bool _isPlaying = false;
  Duration _position = Duration.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  @override
  void didUpdateWidget(VoiceMessage old) {
    super.didUpdateWidget(old);
    if (!identical(old.file.bytes, widget.file.bytes)) {
      unawaited(_stop());
      _preview = null;
      _failed = false;
      unawaited(_decode());
    }
  }

  Future<void> _decode() async {
    final file = widget.file;
    VoicePreview? preview;
    try {
      preview = await compute(voicePreview, file);
    } on Object {
      preview = null;
    }
    if (!mounted || !identical(file, widget.file)) return;
    setState(() {
      _preview = preview;
      _failed = preview == null;
    });
  }

  @override
  void dispose() {
    unawaited(_stop());
    super.dispose();
  }

  Future<void> _stop() async {
    if (identical(_playing, this)) _playing = null;
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
    final player = _player;
    _player = null;
    _isPlaying = false;
    _position = Duration.zero;
    await player?.dispose();
  }

  VoicePlayback _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final player = _player = ref.read(voicePlaybackProvider)();
    _subscriptions
      ..add(
        player.position.listen((p) {
          if (mounted && _isPlaying) setState(() => _position = p);
        }),
      )
      ..add(
        player.completed.listen((_) {
          if (!mounted) return;
          if (identical(_playing, this)) _playing = null;
          setState(() {
            _isPlaying = false;
            _position = Duration.zero;
          });
        }),
      );
    return player;
  }

  Future<void> _toggle() async {
    final preview = _preview;
    if (preview == null) return;
    if (_isPlaying) {
      setState(() => _isPlaying = false);
      if (identical(_playing, this)) _playing = null;
      await _player?.pause();
      return;
    }
    await _playFrom(_position, preview);
  }

  Future<void> _playFrom(Duration from, VoicePreview preview) async {
    final other = _playing;
    if (other != null && !identical(other, this)) other._pauseForOther();
    _playing = this;
    setState(() {
      _isPlaying = true;
      _position = from >= preview.length ? Duration.zero : from;
    });
    try {
      await _ensurePlayer().play(preview.wav, from: _position);
    } on Object {
      if (!mounted) return;
      if (identical(_playing, this)) _playing = null;
      setState(() => _isPlaying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(Strings.of(context).t('attachment_failed'))),
      );
    }
  }

  void _pauseForOther() {
    if (!_isPlaying) return;
    setState(() => _isPlaying = false);
    unawaited(_player?.pause());
  }

  void _seek(double fraction) {
    final preview = _preview;
    if (preview == null) return;
    final to = preview.length * fraction.clamp(0.0, 1.0);
    if (_isPlaying) {
      unawaited(_playFrom(to, preview));
    } else {
      setState(() => _position = to);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final preview = _preview;
    final length = preview?.length ?? Duration.zero;
    final progress = length == Duration.zero
        ? 0.0
        : (_position.inMicroseconds / length.inMicroseconds).clamp(0.0, 1.0);
    final shown = _isPlaying || _position > Duration.zero
        ? length - _position
        : length;
    // Longer messages draw a longer waveform, like Telegram.
    final width = (90 + length.inMilliseconds / 1000 * 6).clamp(110.0, 190.0);
    return Row(
      key: const ValueKey('voice-message'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: _isPlaying ? s.t('voice_pause') : s.t('voice_play'),
          excludeSemantics: true,
          child: Material(
            color: _failed ? c.line : c.accent,
            shape: const CircleBorder(),
            child: InkWell(
              key: const ValueKey('voice-play'),
              customBorder: const CircleBorder(),
              onTap: preview == null ? null : _toggle,
              child: SizedBox.square(
                dimension: 36,
                child: Center(
                  child: KIcon(
                    _isPlaying ? KIcons.pause : KIcons.play,
                    size: 15,
                    color: c.onAccent,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _seek(d.localPosition.dx / width),
              onHorizontalDragUpdate: (d) => _seek(d.localPosition.dx / width),
              child: CustomPaint(
                key: const ValueKey('voice-message-waveform'),
                size: Size(width, 24),
                painter: _VoiceBarsPainter(
                  levels: preview?.levels ?? const [],
                  progress: progress,
                  played: widget.out ? c.accentText : c.accent,
                  rest: c.muted.withValues(alpha: .45),
                ),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _failed ? s.t('voice_unplayable') : _clock(shown),
              key: const ValueKey('voice-message-time'),
              style: TextStyle(
                color: c.muted,
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

String _clock(Duration d) {
  final seconds = (d.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _VoiceBarsPainter extends CustomPainter {
  _VoiceBarsPainter({
    required this.levels,
    required this.progress,
    required this.played,
    required this.rest,
  });

  final List<double> levels;
  final double progress;
  final Color played;
  final Color rest;

  static const _bar = 3.0;
  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, ((size.width + _gap) / (_bar + _gap)).floor());
    final playedPaint = Paint()
      ..color = played
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _bar;
    final restPaint = Paint()
      ..color = rest
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _bar;
    final middle = size.height / 2;
    for (var i = 0; i < count; i++) {
      // The loudest slice under this bar, so short peaks still show.
      var level = 0.0;
      if (levels.isNotEmpty) {
        final from = i * levels.length ~/ count;
        final to = math.max(from + 1, (i + 1) * levels.length ~/ count);
        for (var j = from; j < to && j < levels.length; j++) {
          level = math.max(level, levels[j]);
        }
      }
      final dx = _bar / 2 + i * (_bar + _gap);
      final h = math.max(_bar, level * size.height) / 2;
      canvas.drawLine(
        Offset(dx, middle - h),
        Offset(dx, middle + h),
        (i + .5) / count <= progress ? playedPaint : restPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_VoiceBarsPainter old) =>
      old.progress != progress ||
      !identical(old.levels, levels) ||
      old.played != played ||
      old.rest != rest;
}
