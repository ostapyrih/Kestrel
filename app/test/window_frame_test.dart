import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/desktop/window_frame.dart';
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

  testWidgets('macOS: content starts under the traffic lights, no buttons', (
    tester,
  ) async {
    useMacTitleBar = true;
    expect(await topPadding(tester), WindowFrame.macHeight);
    expect(find.byType(WindowButtons), findsNothing);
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
