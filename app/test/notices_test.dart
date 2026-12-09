import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/theme/notices.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

void main() {
  testWidgets('a notice shows once over side-by-side panes, then goes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.online),
        child: KestrelApp(
          // the desktop layout: chat list and chat, each its own scaffold
          home: Row(
            children: [
              const Expanded(child: Scaffold(body: Text('list'))),
              Expanded(
                child: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () {
                        showNotice(context, 'Не вдалося', error: true);
                        showNotice(context, 'Не вдалося', error: true);
                      },
                      child: const Text('fail'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('fail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Не вдалося'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    // a new notice replaces the old one
    await tester.tap(find.text('fail'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Не вдалося'), findsOneWidget);

    await tester.pump(NoticeHost.duration);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Не вдалося'), findsNothing);
  });

  testWidgets('a tap dismisses a notice', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.online),
        child: KestrelApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showNotice(context, 'Скопійовано'),
                child: const Text('copy'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('copy'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Скопійовано'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Скопійовано'), findsNothing);
  });
}
