import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/l10n/strings.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/chats_screen.dart';
import 'package:kestrel/screens/home_shell.dart';
import 'package:kestrel/screens/new_chat_screen.dart';
import 'package:kestrel/theme/kestrel_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'support/fixtures.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(420, 860),
    bool bridgeEnabled = false,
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
        overrides: fixtureOverrides(
          conn: NodeConnection.online,
          bridgeEnabled: bridgeEnabled,
        ),
        child: KestrelApp(home: home),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  group('chat list', () {
    testWidgets('title, filter, connection chip and new chat button', (
      tester,
    ) async {
      await show(tester, const ChatsScreen());
      expect(find.text('Повідомлення'), findsOneWidget);
      expect(find.text('Люди'), findsOneWidget);
      expect(find.text('Кімнати'), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-server')), findsOneWidget);
      expect(find.text('Сервер'), findsOneWidget);
      expect(find.byKey(const ValueKey('new-chat')), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
    });

    testWidgets('the rooms filter explains that rooms come later', (
      tester,
    ) async {
      await show(tester, const ChatsScreen());
      await tester.tap(find.byKey(const ValueKey('chat-filter-2')));
      await tester.pump();
      expect(find.byKey(const ValueKey('rooms-soon')), findsOneWidget);
      expect(find.text('Alice'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-filter-0')));
      await tester.pump();
      expect(find.text('Alice'), findsOneWidget);
    });

    testWidgets('search narrows the list by name or text', (tester) async {
      await show(tester, const ChatsScreen(), bridgeEnabled: true);
      expect(find.text('Marichka'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('chat-search')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('chat-search-field')),
        'міст',
      );
      await tester.pump();
      expect(find.text('Marichka'), findsOneWidget);
      expect(find.text('Alice'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('chat-search-field')),
        'zzz',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('search-none')), findsOneWidget);
    });

    test('list times: today, yesterday, date', () {
      final s = Strings('uk');
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 9, 5);
      expect(formatChatTime(s, today.millisecondsSinceEpoch), '09:05');
      final y = today.subtract(const Duration(days: 1));
      expect(formatChatTime(s, y.millisecondsSinceEpoch), 'Вчора');
      expect(formatDay(s, today.millisecondsSinceEpoch), 'Сьогодні');
    });
  });

  group('chat', () {
    testWidgets('day chip, bubbles, composer with stubs', (tester) async {
      await show(tester, const ChatScreen(chatId: 1));
      expect(find.text('25.11'), findsOneWidget);
      expect(find.text('Привіт!'), findsWidgets);
      expect(find.byKey(const ValueKey('composer-attach')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-voice')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-call')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('composer-attach')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('attach-sheet')), findsOneWidget);
      expect(find.text('Скоро'), findsNWidgets(6));
    });

    testWidgets('message sheet: copy buttons, facts, log', (tester) async {
      await show(tester, const ChatScreen(chatId: 1));
      await tester.longPress(find.text('Вітаю, як справи?'));
      await tester.pumpAndSettle();
      // press and hold opens the message menu; details are one of its items
      expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('msg-menu-details')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('msg-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('detail-copy-text')), findsOneWidget);
      expect(find.byKey(const ValueKey('detail-copy-hash')), findsOneWidget);
      expect(find.text('Журнал доставки'), findsOneWidget);
    });

    testWidgets('contact sheet: address, rename field, QR', (tester) async {
      await show(tester, const ChatScreen(chatId: 1));
      await tester.tap(find.byKey(const ValueKey('chat-title')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('contact-address')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-rename')), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-mute')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('contact-show-qr')));
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsOneWidget);
    });

    testWidgets('desktop: the contact opens as a pane beside the chat', (
      tester,
    ) async {
      await show(
        tester,
        const ChatScreen(chatId: 1),
        size: const Size(1400, 900),
      );
      expect(find.byKey(const ValueKey('contact-pane')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-title')));
      await tester.pump();
      expect(find.byKey(const ValueKey('contact-pane')), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await tester.tap(find.byKey(const ValueKey('contact-close')));
      await tester.pump();
      expect(find.byKey(const ValueKey('contact-pane')), findsNothing);
    });
  });

  testWidgets('desktop: status chips under the filter, rail item highlighted', (
    tester,
  ) async {
    await show(tester, const HomeShell(), size: const Size(1400, 900));
    expect(find.byKey(const ValueKey('chip-server')), findsOneWidget);
    // the selected rail item paints its own accent-soft background
    final m = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('rail-chats')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      m.color,
      KestrelColors.of(tester.element(find.byKey(const ValueKey('rail-chats'))))
          .accentSoft,
    );
  });

  testWidgets('desktop shell: list, chat and contact pane side by side', (
    tester,
  ) async {
    await show(tester, const HomeShell(), size: const Size(1400, 900));
    await tester.tap(find.text('Alice'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-title')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-title')));
    await tester.pump();
    expect(find.byKey(const ValueKey('contact-pane')), findsOneWidget);
  });

  testWidgets('new chat: paste, heard nearby, start', (tester) async {
    await show(tester, const NewChatScreen());
    expect(find.byKey(const ValueKey('address-paste')), findsOneWidget);
    expect(find.text('Почуті поруч'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('peer-${'aa' * 16}')));
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('address-field')),
    );
    expect(field.controller!.text, 'aa' * 16);
    expect(find.byKey(const ValueKey('open-chat')), findsOneWidget);
  });

  testWidgets('desktop: a left click selects, the right click opens the menu', (
    tester,
  ) async {
    await show(
      tester,
      const ChatScreen(chatId: 1),
      size: const Size(1400, 900),
    );
    await tester.tap(find.text('Вітаю, як справи?'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-menu')), findsNothing);
    await tester.tap(
      find.text('Вітаю, як справи?'),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
  });

  testWidgets('desktop: new chat opens as a dialog over the list', (
    tester,
  ) async {
    await show(tester, const HomeShell(), size: const Size(1400, 900));
    await tester.tap(find.byKey(const ValueKey('new-chat')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-chat-dialog')), findsOneWidget);
    expect(find.text('Нещодавно чути'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('new-chat-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-chat-dialog')), findsNothing);
  });

  testWidgets('phone: a tap does nothing, holding lifts the bubble in place', (
    tester,
  ) async {
    await show(tester, const ChatScreen(chatId: 1));
    final text = find.text('Вітаю, як справи?');
    await tester.tap(text);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-menu')), findsNothing);
    final before = tester.getRect(text);
    await tester.longPress(text);
    // the first frame: the copy sits exactly where the bubble was
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(text.last).topLeft, before.topLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('reaction-bar')), findsOneWidget);
    // the bar is above the lifted bubble, the menu below it
    final lifted = tester.getRect(text.last);
    expect(
      tester.getRect(find.byKey(const ValueKey('reaction-bar'))).bottom,
      lessThan(lifted.top),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('message-menu'))).top,
      greaterThan(lifted.bottom),
    );
    await tester.tap(
      find.byKey(const ValueKey('message-menu-scrim')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('message-menu')), findsNothing);
  });
}
