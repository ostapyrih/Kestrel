import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/l10n/strings.dart';
import 'package:kestrel/providers.dart';
import 'package:kestrel/screens/appearance_screen.dart';
import 'package:kestrel/storage/database.dart';
import 'package:kestrel/storage/repo.dart';
import 'package:kestrel/theme/kestrel_icons.dart';
import 'package:kestrel/theme/kestrel_theme.dart';
import 'package:kestrel/theme/kestrel_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('themes', () {
    for (final t in KestrelThemeId.values) {
      test('${t.name}: readable text and buttons', () {
        final c = t.colors;
        final card = Color.alphaBlend(c.surface2, c.surface);
        for (final (name, fg, bg, min) in [
          ('text on bg', c.text, c.bg, 4.5),
          ('text on surface', c.text, c.surface, 4.5),
          ('text on surface-2', c.text, card, 4.5),
          ('muted on bg', c.muted, c.bg, 4.5),
          ('muted on surface', c.muted, c.surface, 4.5),
          ('accent text on bg', c.accentText, c.bg, 4.5),
          ('on-accent on accent', c.onAccent, c.accent, 4.5),
          ('lora on bg', c.lora, c.bg, 3.0),
          ('danger on surface', c.danger, c.surface, 3.0),
        ]) {
          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(min),
            reason: '${t.name}: $name',
          );
        }
      });

      test('${t.name}: frosted controls keep readable text', () {
        final c = t.colors;
        final tint = c.glass.withValues(alpha: c.glass.a * .82);
        for (final backdrop in [c.bg, c.surface, c.bubbleIn, c.bubbleOut]) {
          final glass = Color.alphaBlend(tint, backdrop);
          expect(contrastRatio(c.text, glass), greaterThanOrEqualTo(4.5));
          expect(contrastRatio(c.muted, glass), greaterThanOrEqualTo(4.5));
        }
      });

      test('${t.name}: ThemeData carries the tokens', () {
        final theme = buildKestrelTheme(t.colors);
        expect(theme.extension<KestrelColors>(), same(t.colors));
        expect(theme.colorScheme.primary, t.colors.accent);
        expect(theme.scaffoldBackgroundColor, t.colors.bg);
        expect(theme.brightness, t.colors.brightness);
      });
    }

    test('unknown stored theme falls back to the default', () {
      expect(KestrelThemeId.parse(null), KestrelThemeId.kestrel);
      expect(KestrelThemeId.parse('neon'), KestrelThemeId.kestrel);
      expect(KestrelThemeId.parse('moss'), KestrelThemeId.moss);
    });
  });

  group('appearance', () {
    test('defaults: Kestrel, follow the system', () {
      final a = Appearance.fromSettings((_) => null);
      expect(a, Appearance.defaults);
      expect(a.mode, ThemeMode.system);
      expect(a.lightPartner, KestrelThemeId.light);
      expect(a.darkPartner, KestrelThemeId.kestrel);
    });

    test('a light theme pairs with Kestrel at night', () {
      const a = Appearance(theme: KestrelThemeId.paper);
      expect(a.lightPartner, KestrelThemeId.paper);
      expect(a.darkPartner, KestrelThemeId.kestrel);
      final t = themesFor(a);
      expect(t.light.extension<KestrelColors>(), same(KestrelColors.paper));
      expect(t.dark.extension<KestrelColors>(), same(KestrelColors.kestrel));
    });

    test('not following the system pins the chosen theme', () {
      const a = Appearance(theme: KestrelThemeId.ocean, followSystem: false);
      final t = themesFor(a);
      expect(t.mode, ThemeMode.dark);
      expect(t.light.extension<KestrelColors>(), same(KestrelColors.ocean));
      expect(t.dark.extension<KestrelColors>(), same(KestrelColors.ocean));
    });

    test('look options reach the theme', () {
      final t = themesFor(const Appearance(lessGlass: true, compact: true));
      final look = t.dark.extension<KestrelLook>()!;
      expect(look.lessGlass, isTrue);
      expect(look.compact, isTrue);
      expect(t.dark.visualDensity, VisualDensity.compact);
    });

    testWidgets('Appearance page stores the choice', (tester) async {
      final adb = await tester.runAsync(
        () =>
            AppDatabase.open(inMemoryDatabasePath, factory: databaseFactoryFfi),
      );
      final repo = Repo(adb!);
      addTearDown(() => tester.runAsync(adb.close));
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [repoProvider.overrideWithValue(repo)],
          child: MaterialApp(
            localizationsDelegates: Strings.delegates,
            supportedLocales: Strings.supportedLocales,
            locale: Locale('uk'),
            home: const AppearanceScreen(),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
      }

      await settle();
      expect(find.text('Боривітер'), findsOneWidget);
      expect(find.text('Папір'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('theme-moss')));
      await settle();
      await tester.tap(find.byKey(const ValueKey('appearance-less-glass')));
      await settle();

      final stored = await tester.runAsync(
        () async => (
          theme: await repo.getSetting(SettingKeys.appearanceTheme),
          glass: await repo.getSetting(SettingKeys.appearanceLessGlass),
          all: await Appearance.load(repo),
        ),
      );
      expect(stored!.theme, 'moss');
      expect(stored.glass, '1');
      expect(stored.all.theme, KestrelThemeId.moss);
      expect(stored.all.lessGlass, isTrue);
      expect(stored.all.followSystem, isTrue);
    });
  });

  group('shared widgets', () {
    Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
      MaterialApp(
        theme: buildKestrelTheme(KestrelColors.kestrel),
        localizationsDelegates: Strings.delegates,
        supportedLocales: Strings.supportedLocales,
        locale: const Locale('uk'),
        home: Scaffold(body: Center(child: child)),
      ),
    );

    test('desktop: instant click highlight and quick page fades', () {
      for (final p in [TargetPlatform.macOS, TargetPlatform.windows]) {
        debugDefaultTargetPlatformOverride = p;
        expect(
          buildKestrelTheme(KestrelColors.kestrel).splashFactory,
          NoSplash.splashFactory,
        );
        expect(
          buildKestrelTheme(KestrelColors.kestrel)
              .pageTransitionsTheme
              .builders[p],
          isA<QuickPageTransitionsBuilder>(),
        );
      }
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        buildKestrelTheme(KestrelColors.kestrel).splashFactory,
        isNot(NoSplash.splashFactory),
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('glass shares backdrop copies where nothing changes', (
      tester,
    ) async {
      GlassSurface.debugSharedBackdrops = true;
      addTearDown(() => GlassSurface.debugSharedBackdrops = null);
      await show(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlassSurface(shareBackdrop: true, child: Text('bar')),
            GlassSurface(
              shareBackdrop: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const GlassSurface(child: Text('button 1')),
                  GlassSurface.floating(
                    child: const GlassSurface(child: Text('overlay')),
                  ),
                ],
              ),
            ),
            const GlassSurface(child: GlassSurface(child: Text('tab item'))),
          ],
        ),
      );
      BackdropFilter filter(String text) => tester.widget<BackdropFilter>(
        find
            .ancestor(
              of: find.text(text),
              matching: find.byType(BackdropFilter),
            )
            .first,
      );
      Color fill(String text) =>
          (tester
                      .widget<DecoratedBox>(
                        find
                            .ancestor(
                              of: find.text(text),
                              matching: find.byType(DecoratedBox),
                            )
                            .first,
                      )
                      .decoration
                  as BoxDecoration)
              .color!;
      final filters = tester.widgetList<BackdropFilter>(
        find.byType(BackdropFilter),
      );
      // every surface still blurs
      expect(filters.length, 6);
      // the chrome on the page background and the buttons inside it: one
      // copy; the overlay and the tab bar with its item: one each
      final keys = {for (final f in filters) f.backdropGroupKey};
      expect(keys.length, 3);
      expect(keys, isNot(contains(null)));
      expect(
        filter('button 1').backdropGroupKey,
        filter('bar').backdropGroupKey,
      );
      expect(
        filter('tab item').backdropGroupKey,
        isNot(filter('bar').backdropGroupKey),
      );
      expect(
        filter('overlay').backdropGroupKey,
        isNot(filter('bar').backdropGroupKey),
      );
      // a button on the shared copy lays the bar's tint under its own
      final glass = KestrelColors.kestrel.glass;
      expect(fill('button 1'), Color.alphaBlend(glass, glass));
      expect(fill('overlay'), glass);
    });

    testWidgets('without shared copies, glass inside glass blurs as before', (
      tester,
    ) async {
      GlassSurface.debugSharedBackdrops = false;
      addTearDown(() => GlassSurface.debugSharedBackdrops = null);
      await show(
        tester,
        const GlassSurface(child: GlassSurface(child: Text('button'))),
      );
      final d =
          tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(
                          of: find.text('button'),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      expect(d.color, KestrelColors.kestrel.glass);
      expect(find.byType(BackdropFilter), findsNWidgets(2));
    });

    test('desktop: instant click highlight and quick page fades', () {
      for (final p in [TargetPlatform.macOS, TargetPlatform.windows]) {
        debugDefaultTargetPlatformOverride = p;
        expect(
          buildKestrelTheme(KestrelColors.kestrel).splashFactory,
          NoSplash.splashFactory,
        );
        expect(
          buildKestrelTheme(KestrelColors.kestrel)
              .pageTransitionsTheme
              .builders[p],
          isA<QuickPageTransitionsBuilder>(),
        );
      }
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        buildKestrelTheme(KestrelColors.kestrel).splashFactory,
        isNot(NoSplash.splashFactory),
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('badge caps at 99+', (tester) async {
      await show(tester, const CountBadge(250));
      expect(find.text('99+'), findsOneWidget);
    });

    testWidgets('avatar shows the first letter', (tester) async {
      await show(tester, const KestrelAvatar(name: ' оксана'));
      expect(find.text('О'), findsOneWidget);
      await show(tester, const KestrelAvatar(name: ''));
      expect(find.text('?'), findsOneWidget);
    });

    testWidgets('row: chevron only when tappable', (tester) async {
      await show(tester, const KestrelRow(title: 'Мережа'));
      expect(find.byType(KIcon), findsNothing);
      var taps = 0;
      await show(tester, KestrelRow(title: 'Мережа', onTap: () => taps++));
      await tester.tap(find.text('Мережа'));
      expect(taps, 1);
      expect(find.byType(KIcon), findsOneWidget);
    });

    testWidgets('Soon chip and stub outline', (tester) async {
      await show(tester, const StubOutline(child: SoonChip()));
      expect(find.text('Скоро'), findsOneWidget);
    });

    test('theme uses the bundled Inter font', () {
      final t = buildKestrelTheme(KestrelColors.paper);
      expect(t.textTheme.bodyMedium?.fontFamily, kestrelFontFamily);
    });
  });
}
