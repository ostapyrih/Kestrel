import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/desktop/smooth_wheel.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  PointerScrollEvent wheel(
    double dy, {
    PointerDeviceKind kind = PointerDeviceKind.mouse,
  }) => PointerScrollEvent(
    kind: kind,
    position: const Offset(100, 100),
    scrollDelta: Offset(0, dy),
  );

  group('WheelSmoother', () {
    late List<PointerEvent> sent;
    late List<void Function(Duration)> frames;
    late WheelSmoother w;
    var t = Duration.zero;

    setUp(() {
      sent = [];
      frames = [];
      t = Duration.zero;
      w = WheelSmoother(dispatch: sent.add, scheduleFrame: frames.add);
    });

    void frame() {
      t += const Duration(microseconds: 16667);
      final run = [...frames];
      frames.clear();
      for (final f in run) {
        f(t);
      }
    }

    double total() =>
        sent.fold(0.0, (a, e) => a + (e as PointerScrollEvent).scrollDelta.dy);

    test('spreads a notch over frames and applies all of it', () {
      expect(w.handle(wheel(100)), isTrue);
      expect(sent, isEmpty);
      frame();
      expect(total(), inExclusiveRange(10, 90));
      for (var i = 0; i < 30 && frames.isNotEmpty; i++) {
        frame();
      }
      expect(frames, isEmpty);
      expect(total(), closeTo(100, 1e-9));
      expect(sent.length, greaterThan(3));
    });

    test('a second notch adds to the glide', () {
      w.handle(wheel(100));
      frame();
      w.handle(wheel(100));
      expect(frames.length, 1);
      for (var i = 0; i < 40 && frames.isNotEmpty; i++) {
        frame();
      }
      expect(total(), closeTo(200, 1e-9));
    });

    test('trackpads and small deltas pass through', () {
      expect(w.handle(wheel(4)), isFalse);
      expect(w.handle(wheel(100, kind: PointerDeviceKind.trackpad)), isFalse);
      expect(
        w.handle(const PointerHoverEvent(position: Offset(1, 1))),
        isFalse,
      );
      expect(frames, isEmpty);
    });
  });

  testWidgets('a list glides to the same place', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: controller,
          itemExtent: 40,
          itemCount: 200,
          itemBuilder: (_, i) => Text('row $i'),
        ),
      ),
    );
    final w = WheelSmoother(
      dispatch: GestureBinding.instance.handlePointerEvent,
      scheduleFrame: (cb) =>
          SchedulerBinding.instance.scheduleFrameCallback((now) => cb(now)),
    );
    w.handle(wheel(120));
    await tester.pump(const Duration(milliseconds: 16));
    final first = controller.offset;
    expect(first, inExclusiveRange(0, 120));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.offset, greaterThan(first));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.offset, closeTo(120, 1e-6));
  });
}
