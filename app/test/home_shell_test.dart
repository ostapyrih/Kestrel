import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/chats_screen.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/theme/kestrel_lists.dart';
import 'package:kestrel/screens/nodes_screen.dart';
import 'package:kestrel/screens/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

void main() {
  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(400, 800),
  }) async {
    tester.platformDispatcher.localeTestValue = const Locale('uk');
    tester.platformDispatcher.localesTestValue = [const Locale('uk')];
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fixtureOverrides(conn: NodeConnection.online),
          unreadTotalProvider.overrideWith((ref) => Stream.value(2)),
        ],
        child: const KestrelApp(home: HomeShell()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('phone: tab bar with the unread count switches sections', (
    tester,
  ) async {
    await show(tester);
    for (final t in ['chats', 'nodes', 'browser', 'lora', 'settings']) {
      expect(find.byKey(ValueKey('tab-$t')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('dock-chats')), findsNothing);
    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tab-chats')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('tab-settings')));
    await tester.pump();
    expect(find.byType(SettingsScreen), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tab-nodes')));
    await tester.pump();
    expect(find.byType(NodesScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('nodes-filter-0')), findsOneWidget);
  });

  testWidgets(
    'phone: settings scrolls below the bar with room for its last row',
    (tester) async {
      await show(tester, size: const Size(400, 580));
      await tester.tap(find.byKey(const ValueKey('tab-settings')));
      await tester.pumpAndSettle();
      final list = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(ListView),
      );
      final tabBar = find.byType(SectionTabBar);
      expect(tester.getBottomLeft(list).dy, 580);
      final state = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)).first,
      );
      state.position.jumpTo(state.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byKey(const ValueKey('settings-about'))).dy,
        lessThan(tester.getTopLeft(tabBar).dy),
      );
    },
  );

  testWidgets('phone: back on another section returns to the chats', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('tab-settings')));
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeShell)),
    );
    expect(container.read(homeSectionProvider), HomeSection.settings);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(container.read(homeSectionProvider), HomeSection.chats);
  });

  testWidgets('desktop: bottom dock and Ctrl+digit shortcuts', (tester) async {
    await show(tester, size: const Size(1280, 800));
    expect(find.byKey(const ValueKey('dock-chats')), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-chats')), findsNothing);
    // no side rail: the sections take the full width; the dock floats
    // over the bottom of the side card, centred on it
    final chatsLeft = tester.getTopLeft(find.byType(ChatsScreen)).dx;
    expect(chatsLeft, 0);
    final card = tester.getRect(find.byType(DesktopSideCard).first);
    final dock = tester.getRect(find.byType(SectionDock));
    // the right side is a matching card: same top and bottom
    final main = tester.getRect(find.byType(DesktopMainCard).first);
    expect(main.top, card.top);
    expect(main.bottom, card.bottom);
    expect(dock.bottom, lessThan(card.bottom));
    expect(
      dock.bottom,
      greaterThan(card.bottom - DesktopSideCard.dockClearance),
    );
    expect(dock.left, greaterThanOrEqualTo(card.left));
    expect(dock.right, lessThanOrEqualTo(card.right));
    expect(
      tester.getCenter(find.byKey(const ValueKey('dock-browser'))).dx,
      closeTo(
        DesktopSideCard.margin +
            (DesktopListPane.width - DesktopSideCard.margin) / 2,
        1,
      ),
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(tester.getTopLeft(find.byType(SettingsScreen)).dx, chatsLeft);

    await tester.tap(find.byKey(const ValueKey('dock-chats')));
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeShell)),
    );
    expect(container.read(homeSectionProvider), HomeSection.chats);
  });
}
