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
import 'package:kestrel/storage/repo.dart';
import 'package:kestrel/theme/kestrel_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'support/fixtures.dart';

class _MessageActionsNode extends FakeNode {
  final reacted = <(int, String)>[];
  final deletedMessages = <int>[];

  @override
  Future<void> toggleReaction(MessageRow message, String emoji) async {
    reacted.add((message.id, emoji));
  }

  @override
  Future<void> deleteMessage(MessageRow message) async {
    deletedMessages.add(message.id);
  }
}

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(420, 860),
    bool bridgeEnabled = false,
    FakeNode? node,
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
          node: node,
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
      // location and paper are no longer "Soon" in a direct chat
      expect(find.text('Скоро'), findsNothing);
      for (final k in ['attach-location', 'attach-paper']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget);
      }
      expect(find.text('Голосове'), findsNothing);
    });

    testWidgets('phone: composer buttons are centered beside the input', (
      tester,
    ) async {
      await show(tester, const ChatScreen(chatId: 1));
      final input = find.byKey(const ValueKey('composer-input'));
      final attach = find.byKey(const ValueKey('composer-attach'));
      final voice = find.byKey(const ValueKey('composer-voice'));
      final send = find.byKey(const ValueKey('composer-send'));

      for (final text in ['', 'Перший рядок\nДругий рядок']) {
        await tester.enterText(input, text);
        await tester.pump();

        final center = tester.getCenter(input).dy;
        expect(tester.getCenter(attach).dy, closeTo(center, 0.01));
        expect(tester.getCenter(voice).dy, closeTo(center, 0.01));
        expect(tester.getCenter(send).dy, closeTo(center, 0.01));
      }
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

    testWidgets('lifted menu routes reaction taps and confirms deletion', (
      tester,
    ) async {
      final node = _MessageActionsNode();
      await show(tester, const ChatScreen(chatId: 1), node: node);
      Future<void> openMenu() async {
        await tester.longPress(find.text('Вітаю, як справи?'));
        await tester.pumpAndSettle();
      }

      const reaction = ValueKey('reaction-pick-❤️');
      await openMenu();
      await tester.tap(find.byKey(reaction));
      await tester.pumpAndSettle();
      await openMenu();
      await tester.tap(find.byKey(reaction));
      await tester.pumpAndSettle();
      expect(node.reacted, [(2, '❤️'), (2, '❤️')]);

      await openMenu();
      await tester.tap(find.byKey(const ValueKey('msg-menu-delete-mine')));
      await tester.pumpAndSettle();
      expect(node.deletedMessages, isEmpty);
      await tester.tap(find.byKey(const ValueKey('msg-delete-confirm')));
      await tester.pumpAndSettle();
      expect(node.deletedMessages, [2]);
    });

    for (final desktop in [false, true]) {
      testWidgets('more reactions opens the picker (desktop: $desktop)', (
        tester,
      ) async {
        final node = _MessageActionsNode();
        await show(
          tester,
          const ChatScreen(chatId: 1),
          node: node,
          size: desktop ? const Size(1400, 900) : const Size(420, 860),
        );
        final message = find.text('Вітаю, як справи?');
        if (desktop) {
          await tester.tap(
            message,
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
        } else {
          await tester.longPress(message);
        }
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reaction-more')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('reaction-picker')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('reaction-picker-🔥')));
        await tester.pumpAndSettle();
        expect(node.reacted, [(2, '🔥')]);
        expect(find.byKey(const ValueKey('reaction-picker')), findsNothing);
      });
    }

    testWidgets('reply stages a quote and sends the selected message ID', (
      tester,
    ) async {
      final node = FakeNode();
      await show(tester, const ChatScreen(chatId: 1), node: node);
      await tester.longPress(find.text('Вітаю, як справи?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Відповісти'));
      await tester.pumpAndSettle();
      expect(find.text('Відповідь · Ви'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        'Добре!',
      );
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await tester.pumpAndSettle();
      expect(node.sent, [(1, 'Добре!')]);
      expect(node.replyTargets, [2]);
      expect(find.text('Відповідь · Ви'), findsNothing);
    });

    testWidgets('forward selects a chat and sends with or without a comment', (
      tester,
    ) async {
      final node = FakeNode();
      await show(tester, const ChatsScreen(), node: node);
      for (final comment in ['', 'Глянь']) {
        await tester.tap(find.text('Alice'));
        await tester.pumpAndSettle();
        await tester.longPress(find.text('Вітаю, як справи?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Переслати'));
        await tester.pumpAndSettle();
        expect(find.text('Переслати в чат'), findsOneWidget);
        await tester.tap(find.text('Alice'));
        await tester.pumpAndSettle();
        expect(find.text('Додати коментар…'), findsOneWidget);
        if (comment.isNotEmpty) {
          await tester.enterText(
            find.byKey(const ValueKey('composer-input')),
            comment,
          );
        }
        await tester.tap(find.byKey(const ValueKey('composer-send')));
        await tester.pumpAndSettle();
        expect(find.text('Додати коментар…'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('chat-back')));
        await tester.pumpAndSettle();
      }
      expect(node.sent, [
        (1, 'Переслано\nВітаю, як справи?'),
        (1, 'Глянь\n\nПереслано\nВітаю, як справи?'),
      ]);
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

  testWidgets('desktop: status chips under the filter, dock item highlighted', (
    tester,
  ) async {
    await show(tester, const HomeShell(), size: const Size(1400, 900));
    expect(find.byKey(const ValueKey('chip-server')), findsOneWidget);
    // the selected dock item paints its own accent-soft background
    final m = tester.widget<Material>(
      find
          .descendant(
            of: find.byKey(const ValueKey('dock-chats')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      m.color,
      KestrelColors.of(tester.element(find.byKey(const ValueKey('dock-chats'))))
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
    final click = tester.getCenter(find.text('Вітаю, як справи?'));
    await tester.tapAt(
      click,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    // no opening animation: the menu is there on the next frame
    await tester.pump();
    final menu = tester.getRect(find.byKey(const ValueKey('message-menu')));
    final bar = tester.getRect(find.byKey(const ValueKey('reaction-bar')));
    // the first item at the pointer, like a native context menu (opening
    // left near the window's edge); the reactions above, not under the mouse
    expect(menu.top, click.dy);
    expect(menu.left == click.dx || menu.right == click.dx, isTrue);
    expect(bar.bottom, lessThanOrEqualTo(menu.top));
    expect(bar.contains(click), isFalse);
  });

  testWidgets('desktop: forward uses the selected destination pane', (
    tester,
  ) async {
    final node = FakeNode();
    await show(
      tester,
      const ChatsScreen(),
      size: const Size(1400, 900),
      bridgeEnabled: true,
      node: node,
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Вітаю, як справи?'),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Переслати'));
    await tester.pumpAndSettle();
    expect(find.text('Переслати в чат'), findsOneWidget);
    await tester.tap(find.text('Marichka'));
    await tester.pumpAndSettle();
    expect(find.text('Додати коментар…'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('composer-send')));
    await tester.pumpAndSettle();
    expect(node.sent, [(2, 'Переслано\nВітаю, як справи?')]);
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
