import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/desktop/window_frame.dart';
import 'package:kestrel/theme/kestrel_lists.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  tearDown(() {
    useCustomTitleBar = false;
    useMacTitleBar = false;
  });

  Future<double> topPadding(WidgetTester tester) async {
    late double top;
    await tester.pumpWidget(
      MaterialApp(
        home: WindowFrame(
          child: Builder(
            builder: (context) {
              top = MediaQuery.paddingOf(context).top;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return top;
  }

  testWidgets('macOS: the traffic lights sit in the side card, no buttons', (
    tester,
  ) async {
    useMacTitleBar = true;
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    // the cards start under the window edge; no bar pushes them down
    expect(await topPadding(tester), 0);
    expect(find.byType(WindowButtons), findsNothing);
    // the side card keeps a band free for the traffic lights
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            DesktopSideCard(
              child: Align(
                alignment: Alignment.topLeft,
                child: Text('Messages', key: ValueKey('title')),
              ),
            ),
          ],
        ),
      ),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('title'))).dy,
      DesktopSideCard.margin + macTrafficLightsBand,
    );
  });

  testWidgets('macOS, narrow window: the phone layout starts under them', (
    tester,
  ) async {
    useMacTitleBar = true;
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    expect(await topPadding(tester), WindowFrame.macHeight);
  });

  testWidgets('Windows and Linux: own window buttons over the app', (
    tester,
  ) async {
    useCustomTitleBar = true;
    expect(await topPadding(tester), WindowFrame.height);
    expect(find.byType(WindowButtons), findsOneWidget);
  });

  testWidgets('without a native window the app is left alone', (tester) async {
    expect(await topPadding(tester), 0);
    expect(find.byType(WindowButtons), findsNothing);
  });
}
