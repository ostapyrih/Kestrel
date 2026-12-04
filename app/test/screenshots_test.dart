import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/main.dart';
import 'package:kestrel/node/node_service.dart';
import 'package:kestrel/screens/chat_screen.dart';
import 'package:kestrel/screens/chats_screen.dart';
import 'package:kestrel/screens/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fixtures.dart';

/// Renders the screens with real fonts and writes PNGs to
/// `../docs/screenshots/`. Opt in with `KESTREL_SCREENSHOTS=1`.
void main() {
  final enabled = Platform.environment['KESTREL_SCREENSHOTS'] == '1';
  final fontDir = Platform.environment['FLUTTER_ROOT'] != null
      ? '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts'
      : null;

  Future<void> loadFonts() async {
    Future<ByteData> read(String f) async =>
        ByteData.sublistView(await File(f).readAsBytes());
    // the app's own fonts (bundled assets), Material icons from the SDK
    final inter = FontLoader('Inter');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      inter.addFont(read('assets/fonts/inter/Inter-$w.ttf'));
    }
    await inter.load();
    final mono = FontLoader('JetBrainsMono')
      ..addFont(read('assets/fonts/JetBrainsMono-Regular.ttf'))
      ..addFont(read('assets/fonts/JetBrainsMono-Bold.ttf'));
    await mono.load();
    // `kestrelMonoFamily` is `monospace` on Android, the platform tests run as
    final monoAlias = FontLoader('monospace')
      ..addFont(read('assets/fonts/JetBrainsMono-Regular.ttf'))
      ..addFont(read('assets/fonts/JetBrainsMono-Bold.ttf'));
    await monoAlias.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(read('$fontDir/materialicons-regular.otf'));
    await icons.load();
  }

  Future<void> shot(
    WidgetTester tester,
    Widget home,
    String name, {
    Future<void> Function()? before,
  }) async {
    final key = GlobalKey();
    tester.view.physicalSize = const Size(420 * 2, 860 * 2);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.localesTestValue = [const Locale('uk')];
    await tester.pumpWidget(
      ProviderScope(
        // a fresh tree per shot (the app keeps its first home otherwise)
        key: ValueKey(name),
        overrides: fixtureOverrides(conn: NodeConnection.online),
        child: RepaintBoundary(
          key: key,
          child: KestrelApp(home: home),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    if (before != null) await before();
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final f = File('../docs/screenshots/$name.png');
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes!.buffer.asUint8List());
    });
  }

  setUpAll(() async {
    if (enabled && fontDir != null) await loadFonts();
  });

  // one test per shot: a fresh binding each time
  for (final (name, home) in [
    ('chats', const ChatsScreen() as Widget),
    ('chat', const ChatScreen(chatId: 1)),
    ('settings', const SettingsScreen()),
  ]) {
    testWidgets('screenshot $name', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      await shot(tester, home, name);
    }, skip: !enabled || fontDir == null);
  }
}
