import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../storage/message_attachment.dart';
import '../theme/kestrel_colors.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_widgets.dart';
import 'voice_recorder.dart';

/// The composer's mic. Hold to record and lift to send; while holding,
/// slide toward the start of the field to cancel or up to the lock to keep
/// recording hands-free. A tap starts a hands-free recording right away.
class VoiceRecordButton extends StatefulWidget {
  const VoiceRecordButton({
    super.key,
    required this.controller,
    required this.onRecorded,
    this.size = 36,
    this.iconSize = 18,
  });

  final VoiceRecordController controller;

  /// A hold ended with the finger lifted: the recording to send, or null
  /// when it was too short to keep. Errors come through the future.
  final ValueChanged<Future<MessageAttachment?>> onRecorded;
  final double size;
  final double iconSize;

  /// Distance to slide toward the start of the field to cancel.
  static const cancelDistance = 120.0;

  /// Distance to slide up to lock the recording.
  static const lockDistance = 72.0;

  /// A shorter press is a tap.
  static const holdDelay = Duration(milliseconds: 220);

  @override
  State<VoiceRecordButton> createState() => _VoiceRecordButtonState();
}

class _VoiceRecordButtonState extends State<VoiceRecordButton> {
  final _link = LayerLink();
  final _overlay = OverlayPortalController();
  int? _pointer;
  Offset _origin = Offset.zero;
  Offset _drag = Offset.zero;
  Timer? _holdTimer;
  bool _holding = false;

  VoiceRecordController get _voice => widget.controller;

  @override
  void dispose() {
    _holdTimer?.cancel();
    if (_holding && !_voice.locked) unawaited(_voice.cancel());
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    if (_pointer != null || _voice.active) return;
    _pointer = e.pointer;
    _origin = e.position;
    _drag = Offset.zero;
    _holdTimer = Timer(VoiceRecordButton.holdDelay, _beginHold);
  }

  void _beginHold() {
    _holdTimer = null;
    if (_pointer == null) return;
    setState(() => _holding = true);
    _overlay.show();
    unawaited(HapticFeedback.lightImpact());
    widget.onRecorded(_startThen(() async => null));
  }

  /// Starts recording; errors surface through [onRecorded]'s future.
  Future<MessageAttachment?> _startThen(
    Future<MessageAttachment?> Function() then, {
    bool locked = false,
  }) async {
    try {
      await _voice.start(locked: locked);
    } on Object {
      _endHold();
      rethrow;
    }
    return then();
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer || !_holding) return;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final delta = e.position - _origin;
    final back = (rtl ? delta.dx : -delta.dx).clamp(
      0.0,
      VoiceRecordButton.cancelDistance,
    );
    final up = (-delta.dy).clamp(0.0, VoiceRecordButton.lockDistance);
    // Follow one direction at a time, like the slide was meant.
    setState(() => _drag = back >= up ? Offset(back, 0) : Offset(0, up));
    if (_drag.dy >= VoiceRecordButton.lockDistance) {
      _voice.lock();
      unawaited(HapticFeedback.selectionClick());
      _endHold();
      return;
    }
    _voice.setSlide(_drag.dx / VoiceRecordButton.cancelDistance);
    if (_drag.dx >= VoiceRecordButton.cancelDistance) {
      unawaited(HapticFeedback.mediumImpact());
      _endHold();
      unawaited(_voice.cancel());
    }
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final timer = _holdTimer;
    if (timer != null) {
      // A tap: record hands-free.
      timer.cancel();
      _holdTimer = null;
      _pointer = null;
      widget.onRecorded(_startThen(() async => null, locked: true));
      return;
    }
    final holding = _holding;
    _endHold();
    if (holding && _voice.active && !_voice.locked) {
      widget.onRecorded(_voice.finish());
    }
  }

  void _cancelPointer(PointerCancelEvent e) {
    if (e.pointer != _pointer) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    final holding = _holding;
    _endHold();
    if (holding && !_voice.locked) unawaited(_voice.cancel());
  }

  void _endHold() {
    _pointer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_overlay.isShowing) _overlay.hide();
    if (mounted && (_holding || _drag != Offset.zero)) {
      setState(() {
        _holding = false;
        _drag = Offset.zero;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final button = Semantics(
      button: true,
      label: s.t('attach_voice_title'),
      hint: s.t('voice_hold'),
      onTap: _voice.active
          ? null
          : () => widget.onRecorded(_startThen(() async => null, locked: true)),
      excludeSemantics: true,
      child: Tooltip(
        message: s.t('voice_hold'),
        // A long press is the recording itself, not a request for help.
        triggerMode: TooltipTriggerMode.manual,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _cancelPointer,
          child: SizedBox.square(
            dimension: widget.size,
            child: Opacity(
              opacity: _holding ? 0 : 1,
              child: GlassSurface(
                frosted: true,
                control: true,
                borderRadius: BorderRadius.circular(widget.size / 2),
                child: Center(
                  child: KIcon(
                    KIcons.mic,
                    size: widget.iconSize,
                    color: c.muted,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _overlay,
        // the overlay floats over the messages, not the composer
        overlayChildBuilder: (_) => GlassSurface.floating(
          child: _HoldOverlay(
            link: _link,
            controller: _voice,
            drag: _drag,
            rtl: Directionality.of(context) == TextDirection.rtl,
          ),
        ),
        child: button,
      ),
    );
  }
}

/// The big mic under the finger and the lock above it while holding.
class _HoldOverlay extends StatelessWidget {
  const _HoldOverlay({
    required this.link,
    required this.controller,
    required this.drag,
    required this.rtl,
  });

  final LayerLink link;
  final VoiceRecordController controller;
  final Offset drag;
  final bool rtl;

  static const _circle = 84.0;
  static const _height = 230.0;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final lockProgress = drag.dy / VoiceRecordButton.lockDistance;
    return Positioned(
      left: 0,
      top: 0,
      child: IgnorePointer(
        child: CompositedTransformFollower(
          link: link,
          showWhenUnlinked: false,
          targetAnchor: Alignment.center,
          followerAnchor: Alignment.bottomCenter,
          offset: Offset(
            (rtl ? 1 : -1) * drag.dx * .6,
            _circle / 2 + 20 - drag.dy * .5,
          ),
          child: SizedBox(
            width: _circle + 40,
            height: _height,
            child: Column(
              children: [
                Opacity(
                  opacity: (1 - lockProgress).clamp(0.0, 1.0),
                  child: GlassSurface(
                    key: const ValueKey('voice-lock'),
                    frosted: true,
                    borderRadius: BorderRadius.circular(20),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 12,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        KIcon(KIcons.lock, size: 18, color: c.muted),
                        const SizedBox(height: 6),
                        RotatedBox(
                          quarterTurns: 1,
                          child: KIcon(KIcons.back, size: 14, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) {
                    final level = controller.level;
                    return SizedBox.square(
                      dimension: _circle + 40,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            width: _circle + 36 * level,
                            height: _circle + 36 * level,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: c.accent.withValues(alpha: .22),
                            ),
                          ),
                          Container(
                            key: const ValueKey('voice-hold-mic'),
                            width: _circle - 12,
                            height: _circle - 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: c.accent,
                              boxShadow: [
                                BoxShadow(color: c.shadow, blurRadius: 16),
                              ],
                            ),
                            child: Center(
                              child: KIcon(
                                KIcons.mic,
                                size: 28,
                                color: c.onAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes the place of the text field while recording: a pulsing dot, the
/// time, the live waveform and, while holding, the slide-to-cancel hint;
/// hands-free, a delete button instead.
class VoiceRecordingBar extends StatefulWidget {
  const VoiceRecordingBar({super.key, required this.controller});

  final VoiceRecordController controller;

  @override
  State<VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<VoiceRecordingBar>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final voice = widget.controller;
    return ListenableBuilder(
      key: const ValueKey('voice-recording'),
      listenable: voice,
      builder: (context, _) {
        final full = voice.state == VoiceRecordState.full;
        final slide = voice.slide;
        final time = Text(
          formatVoiceTime(voice.elapsed),
          style: TextStyle(
            fontSize: 14.5,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: full ? c.danger : c.text,
          ),
        );
        return SizedBox(
          height: 40,
          child: Row(
            children: [
              if (voice.locked)
                IconButton(
                  key: const ValueKey('voice-delete'),
                  tooltip: s.t('voice_delete'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => unawaited(voice.cancel()),
                  icon: Icon(Icons.delete_outline, color: c.danger, size: 22),
                ),
              FadeTransition(
                opacity: full
                    ? const AlwaysStoppedAnimation(1)
                    : Tween(begin: .25, end: 1.0).animate(_pulse),
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: c.danger,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              time,
              const SizedBox(width: 10),
              Expanded(
                child: Opacity(
                  opacity: 1 - slide * .7,
                  child: VoiceWaveform(levels: voice.levels, color: c.accent),
                ),
              ),
              if (!voice.locked)
                Transform.translate(
                  offset: Offset(-slide * 40, 0),
                  child: Opacity(
                    opacity: (1 - slide * 1.4).clamp(0.0, 1.0),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 130),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            KIcon(KIcons.back, size: 14, color: c.muted),
                            const SizedBox(width: 2),
                            Flexible(
                              child: Text(
                                s.t('voice_slide_cancel'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.muted, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              // While holding, the big mic covers the end of the field.
              SizedBox(width: voice.locked ? 6 : 34),
            ],
          ),
        );
      },
    );
  }
}

String formatVoiceTime(Duration d) {
  final seconds = d.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Live loudness bars, newest at the end; older bars scroll off the start
/// once the field is full; a faint dotted track fills the rest.
class VoiceWaveform extends StatelessWidget {
  const VoiceWaveform({super.key, required this.levels, required this.color});

  final List<double> levels;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    key: const ValueKey('voice-waveform'),
    painter: _WaveformPainter(levels, color),
    size: const Size(double.infinity, 32),
  );
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter(this.levels, this.color);

  final List<double> levels;
  final Color color;

  static const _bar = 3.0;
  static const _gap = 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, ((size.width + _gap) / (_bar + _gap)).floor());
    final shown = levels.length <= count
        ? levels
        : levels.sublist(levels.length - count);
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _bar;
    final track = Paint()
      ..color = color.withValues(alpha: .25)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _bar;
    final middle = size.height / 2;
    for (var i = 0; i < count; i++) {
      final dx = _bar / 2 + i * (_bar + _gap);
      if (i < shown.length) {
        final h = math.max(_bar, shown[i] * size.height) / 2;
        canvas.drawLine(Offset(dx, middle - h), Offset(dx, middle + h), paint);
      } else {
        canvas.drawLine(
          Offset(dx, middle - .5),
          Offset(dx, middle + .5),
          track,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.levels.length != levels.length ||
      old.color != color ||
      (levels.isNotEmpty && old.levels.last != levels.last);
}
