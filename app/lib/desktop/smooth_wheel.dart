import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Smooth mouse-wheel scrolling on desktop.
///
/// Flutter applies each wheel notch at once: the list jumps 50-100 px per
/// notch, so a turning wheel looks like 10-15 frames a second however fast
/// the app draws. Native apps glide instead. This spreads every notch over
/// the next few frames ([duration]) by sending the scrollables a run of
/// small scroll events whose deltas add up to the original one. Further
/// notches add to what is still to go, so a fast spin speeds up.
///
/// Trackpads (pan/zoom events) and small deltas (precise wheels, momentum
/// from a Magic Mouse) already arrive per frame and pass through untouched.
class WheelSmoother {
  WheelSmoother({
    required this.dispatch,
    required this.scheduleFrame,
    this.duration = const Duration(milliseconds: 120),
  });

  /// Sends an event on to the gesture system.
  final void Function(PointerEvent event) dispatch;

  /// Calls back once on the next frame, with its time stamp.
  final void Function(void Function(Duration now) callback) scheduleFrame;

  /// About how long one notch takes to glide.
  final Duration duration;

  /// Deltas below this pass through: they are already smooth.
  static const notch = 16.0;

  PointerScrollEvent? _last;
  Offset _left = Offset.zero;
  Duration? _prev;
  bool _scheduled = false;

  /// Whether [event] was taken over (the caller must not dispatch it).
  bool handle(PointerEvent event) {
    if (event is! PointerScrollEvent ||
        event.kind != PointerDeviceKind.mouse ||
        event.scrollDelta.distance < notch) {
      return false;
    }
    // a different mouse or window: finish the glide in progress first
    final last = _last;
    if (last != null &&
        (last.device != event.device || last.viewId != event.viewId)) {
      _flush();
    }
    _last = event;
    _left += event.scrollDelta;
    if (!_scheduled) {
      _scheduled = true;
      _prev = null;
      scheduleFrame(_tick);
    }
    return true;
  }

  void _tick(Duration now) {
    _scheduled = false;
    final last = _last;
    if (last == null) return;
    final prev = _prev;
    _prev = now;
    // the share of what is left to apply this frame: exponential ease-out,
    // about 95 % of a notch within [duration]
    final dt = prev == null ? 1000 / 60 : (now - prev).inMicroseconds / 1000.0;
    final k = (dt * 3 / duration.inMilliseconds).clamp(0.0, 1.0);
    var step = _left * k;
    if ((_left - step).distance < 1) step = _left;
    _left -= step;
    if (step != Offset.zero) _send(last, step);
    if (_left == Offset.zero) {
      _last = null;
    } else {
      _scheduled = true;
      scheduleFrame(_tick);
    }
  }

  /// Applies what is left at once.
  void _flush() {
    final last = _last;
    if (last != null && _left != Offset.zero) _send(last, _left);
    _left = Offset.zero;
    _last = null;
  }

  void _send(PointerScrollEvent like, Offset delta) => dispatch(
    PointerScrollEvent(
      viewId: like.viewId,
      timeStamp: like.timeStamp,
      kind: like.kind,
      device: like.device,
      position: like.position,
      embedderId: like.embedderId,
      scrollDelta: delta,
    ),
  );
}

/// The app's binding on desktop: [WidgetsFlutterBinding] with
/// [WheelSmoother] in front of pointer handling.
class SmoothWheelBinding extends WidgetsFlutterBinding {
  /// Call first in `main`, before anything touches a binding.
  SmoothWheelBinding();

  late final WheelSmoother _wheel = WheelSmoother(
    dispatch: super.handlePointerEvent,
    scheduleFrame: (cb) => scheduleFrameCallback((now) => cb(now)),
  );

  @override
  void handlePointerEvent(PointerEvent event) {
    if (_wheel.handle(event)) return;
    super.handlePointerEvent(event);
  }
}
