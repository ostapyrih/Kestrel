import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kestrel/call/call_providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/call/call_screen.dart';
import 'package:kestrel/call/call_service.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';

import 'support/fixtures.dart';

void main() {
  Future<void> show(WidgetTester tester, CallView v, {Size? size}) async {
    tester.view.physicalSize = (size ?? const Size(390, 844)) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: fixtureOverrides(conn: NodeConnection.online),
        child: KestrelApp(
          home: CallPanel(view: v, desktop: size != null),
        ),
      ),
    );
    await tester.pump();
  }

  const talking = CallView(
    phase: CallPhase.established,
    peerHash: 'aa',
    name: 'Оксана',
    outgoing: true,
    chatId: 1,
  );

  testWidgets('incoming call: answer and decline', (tester) async {
    await show(
      tester,
      const CallView(
        phase: CallPhase.incoming,
        peerHash: 'aa',
        name: 'Оксана',
        outgoing: false,
      ),
    );
    expect(find.text('Оксана'), findsOneWidget);
    expect(find.textContaining(' · Opus 16k'), findsOneWidget);
    expect(find.byKey(const ValueKey('call-answer')), findsOneWidget);
    expect(find.byKey(const ValueKey('call-decline')), findsOneWidget);
    expect(find.byKey(const ValueKey('call-hangup')), findsNothing);
  });

  testWidgets('talking on a phone: microphone, speaker, chat, hang up', (
    tester,
  ) async {
    await show(
      tester,
      CallView(
        phase: CallPhase.established,
        peerHash: 'aa',
        name: 'Оксана',
        outgoing: true,
        chatId: 1,
        establishedAt: DateTime.now().subtract(const Duration(seconds: 42)),
        profile: LxstProfile.bandwidthUltraLow,
        viaLora: true,
      ),
    );
    expect(find.textContaining('0:4'), findsOneWidget);
    expect(find.textContaining('LoRa · Codec2 700C'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('call-speaker')),
      findsNothing,
    ); // desktop host
    expect(find.byKey(const ValueKey('call-mute')), findsOneWidget);
    expect(find.byKey(const ValueKey('call-chat')), findsOneWidget);
    expect(find.byKey(const ValueKey('call-hangup')), findsOneWidget);
    expect(find.textContaining('700C'), findsNWidgets(2)); // status + hint
  });

  testWidgets('desktop: buttons in a row, the call ended', (tester) async {
    await show(tester, talking, size: const Size(1200, 800));
    expect(find.byKey(const ValueKey('call-hangup')), findsOneWidget);
    await show(
      tester,
      const CallView(
        phase: CallPhase.idle,
        peerHash: 'aa',
        name: 'Оксана',
        outgoing: true,
        ended: CallEndReason.busy,
      ),
      size: const Size(1200, 800),
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data == 'Абонент зайнятий' || w.data == 'Busy'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('call-hangup')), findsNothing);
  });

  testWidgets('a phone call closes the keyboard of the chat under it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    final views = StreamController<CallView?>();
    addTearDown(views.close);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fixtureOverrides(conn: NodeConnection.online),
          callViewProvider.overrideWith((ref) => views.stream),
        ],
        child: KestrelApp(
          home: Scaffold(body: TextField(focusNode: focus, autofocus: true)),
        ),
      ),
    );
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    views.add(talking);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('call-panel')), findsOneWidget);
    expect(focus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    // the composer under the panel cannot take the keyboard back
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });
}
