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
    final card = tester.getSize(
      find.byKey(const ValueKey('header-list-rows')),
    );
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
}
