import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/contact_attachment.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/chat_attachments.dart';
import 'package:kestrel/screens/chats_screen.dart';
import 'package:kestrel/storage/chat_target.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/theme/kestrel_widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

void main() {
  final bob = (name: 'Bob', address: 'cd' * 16);

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    required FakeNode node,
    Size size = const Size(420, 860),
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
          ...fixtureOverrides(conn: NodeConnection.online, node: node),
          // message 1 of chat 1 carries a shared contact
          messageAttachmentsProvider.overrideWith(
            (ref, id) async =>
                id == 1 ? [encodeContactAttachment(bob)] : const [],
          ),
        ],
        child: KestrelApp(home: home),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a shared contact opens its chat with a way back', (
    tester,
  ) async {
    final node = FakeNode()..draft = true;
    await show(tester, const ChatsScreen(), node: node);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('contact-write-1')));
    await tester.pumpAndSettle();
    expect(node.opened, [bob.address]);
    expect(find.text('Bob'), findsWidgets);
    expect(find.byKey(const ValueKey('chat-back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-back')));
    await tester.pumpAndSettle();
    // back in Alice's chat, then the list
    expect(find.byKey(const ValueKey('contact-write-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-chat')), findsOneWidget);
  });

  testWidgets('desktop: a shared contact opens in the Chats pane', (
    tester,
  ) async {
    final node = FakeNode()..draft = true;
    await show(
      tester,
      const ChatsScreen(),
      node: node,
      size: const Size(1300, 860),
    );
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('contact-write-1')));
    await tester.pumpAndSettle();
    expect(node.opened, [bob.address]);
    // the draft replaced Alice's chat in the pane; the list stays beside it
    expect(find.byKey(ValueKey('draft-B:${bob.address}')), findsOneWidget);
    expect(find.byKey(const ValueKey('contact-write-1')), findsNothing);
    expect(find.byKey(const ValueKey('new-chat')), findsOneWidget);
  });

  testWidgets('a new chat has the mic, attachments and call from the start', (
    tester,
  ) async {
    final node = FakeNode();
    await show(
      tester,
      ChatScreen(
        draft: ChatTarget(identity: 'B', peer: bob.address, name: bob.name),
      ),
      node: node,
    );
    expect(find.byKey(const ValueKey('composer-voice')), findsOneWidget);
    final call = tester.widget<RoundIconButton>(
      find.byKey(const ValueKey('chat-call')),
    );
    expect(call.onPressed, isNotNull);
  });
}
