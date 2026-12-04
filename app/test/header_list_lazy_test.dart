import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/theme/kestrel_widgets.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

Widget _app(Widget body) => ProviderScope(
  overrides: fixtureOverrides(conn: NodeConnection.online),
  child: KestrelApp(home: Scaffold(body: body)),
);

void main() {
  testWidgets('a long list builds only the rows on screen', (tester) async {
    var built = 0;
    await tester.pumpWidget(
      _app(
        HeaderListLayout(
          header: const [Text('head')],
          items: [
            for (var i = 0; i < 500; i++)
              Builder(
                builder: (_) {
                  built++;
                  return SizedBox(height: 56, child: Text('row $i'));
                },
              ),
          ],
        ),
      ),
    );
    expect(find.text('row 0'), findsOneWidget);
    expect(find.text('row 499'), findsNothing);
    expect(built, lessThan(60));
  });

  testWidgets('a short list is a card as tall as its rows', (tester) async {
    await tester.pumpWidget(
      _app(
        HeaderListLayout(
          header: const [Text('head')],
          items: [
            for (var i = 0; i < 3; i++)
              SizedBox(height: 56, child: Text('row $i')),
          ],
        ),
      ),
    );
    final h = tester.getSize(find.byKey(const ValueKey('header-list-rows')));
    expect(h.height, 56 * 3 + 2);
  });
}
