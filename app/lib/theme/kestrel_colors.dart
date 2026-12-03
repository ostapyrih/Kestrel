// Generated from docs/design/project/theme.css: change colours there (the
// Palette page of the design canvas helps) and port them here.

import 'package:material_ui/material_ui.dart';

/// The seven themes of the redesign. [kestrel] is the default.
enum KestrelThemeId {
  kestrel,
  light,
  dusk,
  moss,
  graphite,
  ocean,
  paper;

  /// The stored setting value, or [kestrel] for anything unknown.
  static KestrelThemeId parse(String? v) => KestrelThemeId.values.firstWhere(
    (t) => t.name == v,
    orElse: () => KestrelThemeId.kestrel,
  );

  KestrelColors get colors => switch (this) {
    KestrelThemeId.kestrel => KestrelColors.kestrel,
    KestrelThemeId.light => KestrelColors.light,
    KestrelThemeId.dusk => KestrelColors.dusk,
    KestrelThemeId.moss => KestrelColors.moss,
    KestrelThemeId.graphite => KestrelColors.graphite,
    KestrelThemeId.ocean => KestrelColors.ocean,
    KestrelThemeId.paper => KestrelColors.paper,
  };

  bool get isLight => colors.brightness == Brightness.light;
}

/// Design tokens of one theme (the `theme.css` variables). Screens take
/// colours from here, never as literals, so every theme keeps working.
@immutable
class KestrelColors extends ThemeExtension<KestrelColors> {
  const KestrelColors({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.line,
    required this.text,
    required this.muted,
    required this.accent,
    required this.accentText,
    required this.accentSoft,
    required this.onAccent,
    required this.lora,
    required this.loraSoft,
    required this.danger,
    required this.bubbleIn,
    required this.bubbleOut,
    required this.field,
    required this.glass,
    required this.glassLine,
    required this.glassHi,
    required this.shadow,
    required this.scrim,
  });

  final Brightness brightness;

  /// Page background.
  final Color bg;

  /// Cards, panes, sheets.
  final Color surface;

  /// Raised parts on a surface, selected rows.
  final Color surface2;

  /// Dividers and outlines.
  final Color line;

  /// Body text.
  final Color text;

  /// Secondary text and icons.
  final Color muted;

  /// Primary actions, own bubbles accents, active tab.
  final Color accent;

  /// Accent used as text on bg/surface.
  final Color accentText;

  /// Tinted backgrounds of active items.
  final Color accentSoft;

  /// Text and icons on [accent].
  final Color onAccent;

  /// LoRa transport marks.
  final Color lora;

  /// Background of LoRa tags.
  final Color loraSoft;

  /// Destructive actions and errors.
  final Color danger;

  /// Incoming message bubble.
  final Color bubbleIn;

  /// Outgoing message bubble.
  final Color bubbleOut;

  /// Text field fill.
  final Color field;

  /// Translucent floating chrome (tab bar, top bar, composer).
  final Color glass;

  /// Hairline around glass.
  final Color glassLine;

  /// Top highlight of glass.
  final Color glassHi;

  /// Shadows of floating chrome.
  final Color shadow;

  /// Dim layer behind dialogs and sheets.
  final Color scrim;

  static KestrelColors of(BuildContext context) =>
      Theme.of(context).extension<KestrelColors>() ?? kestrel;

  @override
  KestrelColors copyWith({Brightness? brightness}) =>
      brightness == null ? this : _from(brightness, _list);

  @override
  KestrelColors lerp(ThemeExtension<KestrelColors>? other, double t) {
    if (other is! KestrelColors) return this;
    final a = _list, b = other._list;
    return _from(t < 0.5 ? brightness : other.brightness, [
      for (var i = 0; i < a.length; i++) Color.lerp(a[i], b[i], t)!,
    ]);
  }

  List<Color> get _list => [
    bg,
    surface,
    surface2,
    line,
    text,
    muted,
    accent,
    accentText,
    accentSoft,
    onAccent,
    lora,
    loraSoft,
    danger,
    bubbleIn,
    bubbleOut,
    field,
    glass,
    glassLine,
    glassHi,
    shadow,
    scrim,
  ];

  static KestrelColors _from(Brightness b, List<Color> c) => KestrelColors(
    brightness: b,
    bg: c[0],
    surface: c[1],
    surface2: c[2],
    line: c[3],
    text: c[4],
    muted: c[5],
    accent: c[6],
    accentText: c[7],
    accentSoft: c[8],
    onAccent: c[9],
    lora: c[10],
    loraSoft: c[11],
    danger: c[12],
    bubbleIn: c[13],
    bubbleOut: c[14],
    field: c[15],
    glass: c[16],
    glassLine: c[17],
    glassHi: c[18],
    shadow: c[19],
    scrim: c[20],
  );

  /// Боривітер (Kestrel).
  static const kestrel = KestrelColors(
    brightness: Brightness.dark,
    bg: Color(0xFF151311),
    surface: Color(0xFF1F1B18),
    surface2: Color(0xFF2A2520),
    line: Color.fromRGBO(255, 255, 255, 0.08),
    text: Color(0xFFEDE6DC),
    muted: Color(0xFFA39A8F),
    accent: Color(0xFFD0643A),
    accentText: Color(0xFFE58A5E),
    accentSoft: Color.fromRGBO(208, 100, 58, 0.16),
    onAccent: Color(0xFF1A0E08),
    lora: Color(0xFF8FB3D1),
    loraSoft: Color.fromRGBO(143, 179, 209, 0.14),
    danger: Color(0xFFE5735C),
    bubbleIn: Color.fromRGBO(255, 255, 255, 0.07),
    bubbleOut: Color(0xFF3B2419),
    field: Color.fromRGBO(0, 0, 0, 0.25),
    glass: Color.fromRGBO(33, 29, 26, 0.6),
    glassLine: Color.fromRGBO(255, 255, 255, 0.12),
    glassHi: Color.fromRGBO(255, 255, 255, 0.16),
    shadow: Color.fromRGBO(0, 0, 0, 0.4),
    scrim: Color.fromRGBO(0, 0, 0, 0.5),
  );

  /// Світла (Light).
  static const light = KestrelColors(
    brightness: Brightness.light,
    bg: Color(0xFFF4EFE7),
    surface: Color(0xFFFFFCF7),
    surface2: Color(0xFFEAE3D8),
    line: Color.fromRGBO(29, 26, 23, 0.09),
    text: Color(0xFF1D1A17),
    muted: Color(0xFF6B635A),
    accent: Color(0xFFB4512B),
    accentText: Color(0xFFA3461F),
    accentSoft: Color.fromRGBO(180, 81, 43, 0.12),
    onAccent: Color(0xFFFFF7F0),
    lora: Color(0xFF3F6584),
    loraSoft: Color.fromRGBO(63, 101, 132, 0.12),
    danger: Color(0xFFB3412B),
    bubbleIn: Color(0xFFFFFCF7),
    bubbleOut: Color(0xFFF1DCCD),
    field: Color.fromRGBO(29, 26, 23, 0.05),
    glass: Color.fromRGBO(255, 252, 247, 0.62),
    glassLine: Color.fromRGBO(29, 26, 23, 0.08),
    glassHi: Color.fromRGBO(255, 255, 255, 0.75),
    shadow: Color.fromRGBO(60, 40, 20, 0.15),
    scrim: Color.fromRGBO(29, 26, 23, 0.35),
  );

  /// Сутінки (Dusk).
  static const dusk = KestrelColors(
    brightness: Brightness.dark,
    bg: Color(0xFF111417),
    surface: Color(0xFF1A1F24),
    surface2: Color(0xFF232A31),
    line: Color.fromRGBO(255, 255, 255, 0.08),
    text: Color(0xFFE6EAEE),
    muted: Color(0xFF98A2AC),
    accent: Color(0xFFD9A441),
    accentText: Color(0xFFE8B95E),
    accentSoft: Color.fromRGBO(217, 164, 65, 0.15),
    onAccent: Color(0xFF1C1406),
    lora: Color(0xFFD08A6A),
    loraSoft: Color.fromRGBO(208, 138, 106, 0.14),
    danger: Color(0xFFE57A6A),
    bubbleIn: Color.fromRGBO(255, 255, 255, 0.07),
    bubbleOut: Color(0xFF2F2A1C),
    field: Color.fromRGBO(0, 0, 0, 0.25),
    glass: Color.fromRGBO(26, 31, 36, 0.6),
    glassLine: Color.fromRGBO(255, 255, 255, 0.12),
    glassHi: Color.fromRGBO(255, 255, 255, 0.14),
    shadow: Color.fromRGBO(0, 0, 0, 0.45),
    scrim: Color.fromRGBO(0, 0, 0, 0.5),
  );

  /// Мох (Moss).
  static const moss = KestrelColors(
    brightness: Brightness.dark,
    bg: Color(0xFF101412),
    surface: Color(0xFF181E1B),
    surface2: Color(0xFF212925),
    line: Color.fromRGBO(255, 255, 255, 0.08),
    text: Color(0xFFE3E8E2),
    muted: Color(0xFF9AA59D),
    accent: Color(0xFF8DB87A),
    accentText: Color(0xFFA8CF96),
    accentSoft: Color.fromRGBO(141, 184, 122, 0.16),
    onAccent: Color(0xFF0F1A0B),
    lora: Color(0xFFE2B65C),
    loraSoft: Color.fromRGBO(226, 182, 92, 0.14),
    danger: Color(0xFFE5735C),
    bubbleIn: Color.fromRGBO(255, 255, 255, 0.07),
    bubbleOut: Color(0xFF24331F),
    field: Color.fromRGBO(0, 0, 0, 0.25),
    glass: Color.fromRGBO(24, 30, 27, 0.6),
    glassLine: Color.fromRGBO(255, 255, 255, 0.12),
    glassHi: Color.fromRGBO(255, 255, 255, 0.14),
    shadow: Color.fromRGBO(0, 0, 0, 0.45),
    scrim: Color.fromRGBO(0, 0, 0, 0.5),
  );

  /// Графіт (Graphite).
  static const graphite = KestrelColors(
    brightness: Brightness.dark,
    bg: Color(0xFF111111),
    surface: Color(0xFF1A1A1A),
    surface2: Color(0xFF242424),
    line: Color.fromRGBO(255, 255, 255, 0.08),
    text: Color(0xFFF2F2F0),
    muted: Color(0xFFA0A09C),
    accent: Color(0xFFD7F05A),
    accentText: Color(0xFFDDF27A),
    accentSoft: Color.fromRGBO(215, 240, 90, 0.16),
    onAccent: Color(0xFF161A05),
    lora: Color(0xFF6FC3D6),
    loraSoft: Color.fromRGBO(111, 195, 214, 0.14),
    danger: Color(0xFFF0705C),
    bubbleIn: Color.fromRGBO(255, 255, 255, 0.07),
    bubbleOut: Color(0xFF2A2F14),
    field: Color.fromRGBO(0, 0, 0, 0.25),
    glass: Color.fromRGBO(26, 26, 26, 0.6),
    glassLine: Color.fromRGBO(255, 255, 255, 0.12),
    glassHi: Color.fromRGBO(255, 255, 255, 0.14),
    shadow: Color.fromRGBO(0, 0, 0, 0.45),
    scrim: Color.fromRGBO(0, 0, 0, 0.5),
  );

  /// Океан (Ocean).
  static const ocean = KestrelColors(
    brightness: Brightness.dark,
    bg: Color(0xFF0D1620),
    surface: Color(0xFF142130),
    surface2: Color(0xFF1C2C3E),
    line: Color.fromRGBO(255, 255, 255, 0.08),
    text: Color(0xFFE6EDF5),
    muted: Color(0xFF93A3B5),
    accent: Color(0xFFFF7A59),
    accentText: Color(0xFFFF9A80),
    accentSoft: Color.fromRGBO(255, 122, 89, 0.16),
    onAccent: Color(0xFF2A0C04),
    lora: Color(0xFF7CC4FF),
    loraSoft: Color.fromRGBO(124, 196, 255, 0.14),
    danger: Color(0xFFFF6B6B),
    bubbleIn: Color.fromRGBO(255, 255, 255, 0.07),
    bubbleOut: Color(0xFF3A2530),
    field: Color.fromRGBO(0, 0, 0, 0.25),
    glass: Color.fromRGBO(20, 33, 48, 0.6),
    glassLine: Color.fromRGBO(255, 255, 255, 0.12),
    glassHi: Color.fromRGBO(255, 255, 255, 0.14),
    shadow: Color.fromRGBO(0, 0, 0, 0.45),
    scrim: Color.fromRGBO(0, 0, 0, 0.5),
  );

  /// Папір (Paper).
  static const paper = KestrelColors(
    brightness: Brightness.light,
    bg: Color(0xFFF7F7F4),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFECECE7),
    line: Color.fromRGBO(0, 0, 0, 0.09),
    text: Color(0xFF18181A),
    muted: Color(0xFF5F5F66),
    accent: Color(0xFF2453D6),
    accentText: Color(0xFF1F47BA),
    accentSoft: Color.fromRGBO(36, 83, 214, 0.12),
    onAccent: Color(0xFFFFFFFF),
    lora: Color(0xFFA64E14),
    loraSoft: Color.fromRGBO(166, 78, 20, 0.12),
    danger: Color(0xFFC23A2B),
    bubbleIn: Color(0xFFFFFFFF),
    bubbleOut: Color(0xFFDCE5FA),
    field: Color.fromRGBO(0, 0, 0, 0.05),
    glass: Color.fromRGBO(255, 255, 255, 0.62),
    glassLine: Color.fromRGBO(0, 0, 0, 0.08),
    glassHi: Color.fromRGBO(255, 255, 255, 0.75),
    shadow: Color.fromRGBO(20, 20, 30, 0.14),
    scrim: Color.fromRGBO(0, 0, 0, 0.35),
  );
}
