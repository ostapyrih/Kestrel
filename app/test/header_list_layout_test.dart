import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/theme/kestrel_widgets.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> show(WidgetTester tester, Size size, {int rows = 40}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        child: KestrelApp(
          home: Scaffold(
            body: HeaderListLayout(
              header: [
                const SizedBox(
                  key: ValueKey('head'),
                  height: 200,
                  child: Text('Header'),
                ),
              ],
              items: [
                for (var i = 0; i < rows; i++)
                  SizedBox(height: 50, child: Text('row $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('the header stays put while the list scrolls', (tester) async {
    await show(tester, const Size(400, 800));
    final before = tester.getTopLeft(find.byKey(const ValueKey('head')));
    await tester.drag(find.text('row 3'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('row 3'), findsNothing, reason: 'the list scrolled');
    expect(tester.getTopLeft(find.byKey(const ValueKey('head'))), before);
  });

  testWidgets('a short list takes only its own height', (tester) async {
    await show(tester, const Size(400, 800), rows: 2);
    final card = tester.getSize(find.byKey(const ValueKey('header-list-rows')));
    expect(card.height, lessThan(120));
  });

  testWidgets('a window too short for the list scrolls as a whole', (
    tester,
  ) async {
    await show(tester, const Size(400, 380));
    final before = tester.getTopLeft(find.byKey(const ValueKey('head')));
    await tester.drag(find.text('row 1'), const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('head'))).dy,
      lessThan(before.dy),
      reason: 'the header scrolled away with the list',
    );
  });

  // A search field in the header keeps focus (the keyboard stays up) while
  // typing changes the list: many rows, none, a few. The layout moves the
  // header between a ListView and a Column as it does.
  testWidgets('a header search field keeps focus as the list changes', (
    tester,
  ) async {
    final focus = FocusNode();
    final count = ValueNotifier(200);
    addTearDown(focus.dispose);
    addTearDown(count.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: KestrelApp(
          home: Scaffold(
            body: ValueListenableBuilder<int>(
              valueListenable: count,
              builder: (_, n, _) => HeaderListLayout(
                header: [TextField(key: const ValueKey('q'), focusNode: focus)],
                empty: const Text('nothing'),
                items: [
                  for (var i = 0; i < n; i++)
                    SizedBox(height: 48, child: Text('row $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('q')));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.enterText(find.byKey(const ValueKey('q')), 'ab');

    for (final n in [0, 3, 200, 0, 1]) {
      count.value = n;
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue, reason: 'focus kept with $n rows');
      expect(find.text('ab'), findsOneWidget, reason: 'text kept with $n rows');
    }
  });
}
