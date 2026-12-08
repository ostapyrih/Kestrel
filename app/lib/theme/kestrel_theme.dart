import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers.dart';
import '../storage/database.dart';
import '../storage/repo.dart';
import 'kestrel_colors.dart';

export 'kestrel_colors.dart';

/// Appearance settings of this device (not synced: each screen differs).
@immutable
class Appearance {
  const Appearance({
    this.theme = KestrelThemeId.kestrel,
    this.followSystem = true,
    this.lessGlass = false,
    this.compact = false,
    this.language,
  });

  /// The chosen theme.
  final KestrelThemeId theme;

  /// Follow the system light/dark mode: the chosen theme for its own mode,
  /// [lightPartner] / [darkPartner] for the other one.
  final bool followSystem;

  /// Solid panels instead of blurred glass (slow devices, readability).
  final bool lessGlass;

  /// Denser lists.
  final bool compact;

  /// UI language code ('uk', 'en'); null follows the system.
  final String? language;

  /// The locale for MaterialApp.locale (null: resolved from the system).
  Locale? get locale => language == null ? null : Locale(language!);

  static const defaults = Appearance();

  /// Theme used in light mode when following the system.
  KestrelThemeId get lightPartner =>
      theme.isLight ? theme : KestrelThemeId.light;

  /// Theme used in dark mode when following the system.
  KestrelThemeId get darkPartner =>
      theme.isLight ? KestrelThemeId.kestrel : theme;

  ThemeMode get mode => followSystem
      ? ThemeMode.system
      : (theme.isLight ? ThemeMode.light : ThemeMode.dark);

  static Appearance fromSettings(String? Function(String key) get) =>
      Appearance(
        theme: KestrelThemeId.parse(get(SettingKeys.appearanceTheme)),
        followSystem: get(SettingKeys.appearanceFollowSystem) != '0',
        lessGlass: get(SettingKeys.appearanceLessGlass) == '1',
        compact: get(SettingKeys.appearanceCompact) == '1',
        language: switch (get(SettingKeys.appLanguage)) {
          'uk' => 'uk',
          'en' => 'en',
          _ => null,
        },
      );

  static Future<Appearance> load(Repo repo) async {
    final v = <String, String?>{
      for (final k in SettingKeys.appearance) k: await repo.getSetting(k),
    };
    return fromSettings((k) => v[k]);
  }

  @override
  bool operator ==(Object other) =>
      other is Appearance &&
      other.theme == theme &&
      other.followSystem == followSystem &&
      other.lessGlass == lessGlass &&
      other.compact == compact &&
      other.language == language;

  @override
  int get hashCode =>
      Object.hash(theme, followSystem, lessGlass, compact, language);
}

/// Read before the first frame (main.dart overrides it), so the app does
/// not flash the default theme.
final initialAppearanceProvider = Provider<Appearance>(
  (ref) => Appearance.defaults,
);

/// The current appearance; follows the settings table.
final appearanceProvider = Provider<Appearance>((ref) {
  final values = {
    for (final k in SettingKeys.appearance) k: ref.watch(settingProvider(k)),
  };
  if (values.values.any((v) => !v.hasValue)) {
    return ref.watch(initialAppearanceProvider);
  }
  return Appearance.fromSettings((k) => values[k]!.value);
});

/// Non-colour look options next to [KestrelColors].
@immutable
class KestrelLook extends ThemeExtension<KestrelLook> {
  const KestrelLook({this.lessGlass = false, this.compact = false});

  final bool lessGlass;
  final bool compact;

  static KestrelLook of(BuildContext context) =>
      Theme.of(context).extension<KestrelLook>() ?? const KestrelLook();

  @override
  KestrelLook copyWith({bool? lessGlass, bool? compact}) => KestrelLook(
    lessGlass: lessGlass ?? this.lessGlass,
    compact: compact ?? this.compact,
  );

  @override
  KestrelLook lerp(ThemeExtension<KestrelLook>? other, double t) =>
      other is KestrelLook && t >= 0.5 ? other : this;
}

/// The interface font (bundled: works offline).
const kestrelFontFamily = 'Inter';

/// The font for addresses, hashes and Micron pages (bundled).
/// `.mono` in the mockups (theme.css): the system monospace
/// (`ui-monospace, Menlo, Consolas`). The bundled JetBrains Mono stays the
/// fallback and the font of NomadNet pages (the Browser mockup uses it).
String get kestrelMonoFamily => switch (defaultTargetPlatform) {
  TargetPlatform.windows => 'Consolas',
  TargetPlatform.macOS || TargetPlatform.iOS => 'Menlo',
  _ => 'monospace',
};

/// Text style for addresses and hashes.
TextStyle monoStyle(BuildContext context, {double? fontSize, Color? color}) =>
    TextStyle(
      fontFamily: kestrelMonoFamily,
      fontFamilyFallback: const ['JetBrainsMono'],
      fontSize: fontSize,
      color: color ?? KestrelColors.of(context).muted,
    );

/// Material theme built from the tokens of [c].
ThemeData buildKestrelTheme(
  KestrelColors c, {
  bool lessGlass = false,
  bool compact = false,
}) {
  Color solid(Color tint) => Color.alphaBlend(tint, c.surface);
  final scheme = ColorScheme(
    brightness: c.brightness,
    primary: c.accent,
    onPrimary: c.onAccent,
    primaryContainer: solid(c.accentSoft),
    onPrimaryContainer: c.accentText,
    secondary: c.lora,
    onSecondary: c.bg,
    secondaryContainer: solid(c.loraSoft),
    onSecondaryContainer: c.lora,
    tertiary: c.accentText,
    onTertiary: c.bg,
    error: c.danger,
    onError: c.bg,
    surface: c.surface,
    onSurface: c.text,
    onSurfaceVariant: c.muted,
    surfaceContainerLowest: c.bg,
    surfaceContainerLow: c.surface,
    surfaceContainer: c.surface,
    surfaceContainerHigh: c.surface2,
    surfaceContainerHighest: c.surface2,
    outline: c.muted,
    outlineVariant: solid(c.line),
    shadow: c.shadow,
    scrim: c.scrim,
    inverseSurface: c.text,
    onInverseSurface: c.bg,
    inversePrimary: c.accentText,
    surfaceTint: Colors.transparent,
  );
  final rounded12 = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );
  final desktop = switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.macOS ||
    TargetPlatform.linux => true,
    _ => false,
  };
  return ThemeData(
    useMaterial3: true,
    // Desktop: a click shows the pressed highlight at once, like native
    // apps, instead of a ripple that spreads and fades for 0.6 s. The
    // ripple read as slow motion with a mouse, and each of its frames
    // repainted the whole page under the glass.
    splashFactory: desktop ? NoSplash.splashFactory : null,
    // Desktop: pages fade in quickly instead of the phone slide (0.5 s on
    // macOS) or zoom; phones keep their platform transitions.
    pageTransitionsTheme: desktop
        ? const PageTransitionsTheme(
            builders: {
              TargetPlatform.macOS: QuickPageTransitionsBuilder(),
              TargetPlatform.windows: QuickPageTransitionsBuilder(),
              TargetPlatform.linux: QuickPageTransitionsBuilder(),
            },
          )
        : null,
    fontFamily: kestrelFontFamily,
    brightness: c.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.line,
    visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
    dividerTheme: DividerThemeData(color: c.line, space: 1, thickness: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: c.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.line),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.muted,
      textColor: c.text,
      dense: compact,
      selectedColor: c.accentText,
      selectedTileColor: c.accentSoft,
    ),
    iconTheme: IconThemeData(color: c.text),
    // section headings inside settings cards and pages
    textTheme: TextTheme(
      titleSmall: TextStyle(
        color: c.muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.field,
      hintStyle: TextStyle(color: c.muted),
      labelStyle: TextStyle(color: c.muted, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: c.accent, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        shape: rounded12,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: const TextStyle(
          fontFamily: kestrelFontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        elevation: 0,
        shape: rounded12,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      // `.btn` of the mockups: surface-2 with a hairline
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        backgroundColor: c.surface2,
        side: BorderSide(color: c.line),
        shape: rounded12,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        textStyle: const TextStyle(
          fontFamily: kestrelFontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: c.accentText),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.accent,
      foregroundColor: c.onAccent,
      elevation: 0,
    ),
    switchTheme: SwitchThemeData(
      // `.switch`: a white knob on accent / muted at 38 %, no outline (the
      // off track must show on surface-2 cards too)
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? c.accent
            : c.muted.withValues(alpha: 0.38),
      ),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      thumbIcon: WidgetStateProperty.all(null),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.surface2,
      selectedColor: c.accentSoft,
      labelStyle: TextStyle(color: c.text),
      side: BorderSide(color: c.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: c.scrim,
      dragHandleColor: c.muted.withValues(alpha: 0.5),
      dragHandleSize: const Size(40, 5),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.surface2,
      contentTextStyle: TextStyle(color: c.text),
      actionTextColor: c.accentText,
      behavior: SnackBarBehavior.floating,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.surface2,
      surfaceTintColor: Colors.transparent,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.glass,
      indicatorColor: c.accentSoft,
      surfaceTintColor: Colors.transparent,
    ),
    extensions: [
      c,
      KestrelLook(lessGlass: lessGlass, compact: compact),
    ],
  );
}

/// Light and dark [ThemeData] plus the mode for [a].
({ThemeData light, ThemeData dark, ThemeMode mode}) themesFor(Appearance a) {
  ThemeData build(KestrelThemeId id) =>
      buildKestrelTheme(id.colors, lessGlass: a.lessGlass, compact: a.compact);
  if (!a.followSystem) {
    final t = build(a.theme);
    return (light: t, dark: t, mode: a.mode);
  }
  return (
    light: build(a.lightPartner),
    dark: build(a.darkPartner),
    mode: ThemeMode.system,
  );
}

/// WCAG contrast ratio of two opaque colours.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// Desktop page transition: the new page fades in over 150 ms with a
/// short rise; the page below stays put.
class QuickPageTransitionsBuilder extends PageTransitionsBuilder {
  const QuickPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 150);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, .02),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
