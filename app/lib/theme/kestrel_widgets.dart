import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../platform.dart' show wideLayoutBreakpoint;
import 'kestrel_icons.dart';
import 'kestrel_theme.dart';

export 'kestrel_lists.dart';

/// Translucent blurred chrome (tab bar, top bar, composer, sheets). Content
/// stays flat; only floating chrome is glass. With "less transparency" it
/// is a solid surface without blur.
///
/// Every surface keeps its blur, but surfaces share the backdrop copy
/// where that changes nothing on screen. On Impeller (macOS, iOS, Android)
/// each [BackdropFilter] ends the render pass and copies the whole window
/// to blur it; with nine of them a desktop chat redrew at 10-15 fps. A
/// shared [BackdropKey] lets the engine copy once for all filters with it:
/// - [shareBackdrop]: chrome over the plain page background (bars above a
///   list, the composer, status chips) shares one copy with the rest of
///   such chrome in its [Scaffold]. Content never draws behind these, so
///   an earlier copy holds the same pixels there.
///   Surfaces with live content behind them (the phone tab bar, overlays,
///   menus) keep their own copy.
/// - Every other surface makes one copy, and the surfaces inside it (the
///   buttons of a bar) reuse it under the outer surface's tint, which is
///   what they would have blurred. [GlassSurface.floating] starts over for
///   overlays built from inside a surface.
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = BorderRadius.zero,
    this.border = true,
    this.frosted = false,
    this.control = false,
    this.shareBackdrop = false,
    this.padding,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool border;
  final bool frosted;
  final bool control;

  /// Only the plain page background is ever drawn behind this surface.
  final bool shareBackdrop;
  final EdgeInsetsGeometry? padding;

  /// For a bar used as a [Scaffold] app bar or above its body: whether
  /// only the background is behind it (no `extendBodyBehindAppBar`).
  static bool plainBehindBar(BuildContext context) =>
      !(Scaffold.maybeOf(context)?.widget.extendBodyBehindAppBar ?? false);

  /// Tests: pretend the engine does (not) share backdrop copies.
  @visibleForTesting
  static bool? debugSharedBackdrops;

  /// [child] floats over content although it is built inside a surface
  /// (an [OverlayPortal]'s overlay): its surfaces get their own backdrop.
  static Widget floating({required Widget child}) =>
      _GlassScope(backdrop: null, tint: null, child: child);

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  /// This surface's own backdrop copy when it shares none: the surfaces
  /// inside it reuse it.
  final _own = BackdropKey();

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final c = KestrelColors.of(context);
    final solid = KestrelLook.of(context).lessGlass;
    final glassActive = !solid && w.frosted;
    final tint = glassActive
        ? c.glass.withValues(alpha: c.glass.a * .82)
        : c.glass;
    final edge = glassActive
        ? w.control
              ? c.glassLine.withValues(alpha: (c.glassLine.a * 1.8).clamp(0, 1))
              : Color.lerp(c.glassLine, c.glassHi, .36)!
        : c.glassLine;
    // Only Impeller shares backdrop copies; elsewhere (Skia) every filter
    // reads what is drawn so far, outer tint included.
    final scope = (GlassSurface.debugSharedBackdrops ?? _sharedBackdrops)
        ? context.dependOnInheritedWidgetOfExactType<_GlassScope>()
        : null;
    // Inside another surface: blur the copy the outer one blurred and lay
    // its tint under this one's, which is what this surface saw behind it.
    final under = scope?.tint;
    final fill = solid ? c.surface : tint;
    final key = solid
        ? null
        : scope?.backdrop ?? (w.shareBackdrop ? _scaffoldKey(context) : _own);
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: under == null || solid ? fill : Color.alphaBlend(fill, under),
        borderRadius: w.borderRadius,
        border: w.border ? Border.all(color: edge) : null,
      ),
      child: Padding(
        padding: w.padding ?? EdgeInsets.zero,
        child: _GlassScope(
          backdrop: key,
          tint: under == null ? fill : Color.alphaBlend(fill, under),
          child: w.child,
        ),
      ),
    );
    if (solid) return box;
    final sigma = w.frosted ? 14.0 : 18.0;
    return ClipRRect(
      borderRadius: w.borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        backdropGroupKey: key,
        child: box,
      ),
    );
  }
}

/// Whether the engine shares backdrop copies by [BackdropKey] (Impeller).
final bool _sharedBackdrops = ImageFilter.isShaderFilterSupported;

/// One shared backdrop per [Scaffold]: it paints its background before any
/// of its chrome, so the first copy already holds what is behind the rest.
/// (Per scaffold, not per window: panes and pages each have their own, and
/// a pane painted later may have another colour.)
final _scaffoldKeys = Expando<BackdropKey>('glass backdrop');

BackdropKey? _scaffoldKey(BuildContext context) {
  final scaffold = Scaffold.maybeOf(context);
  return scaffold == null ? null : _scaffoldKeys[scaffold] ??= BackdropKey();
}

/// What the surfaces inside a [GlassSurface] build on: its backdrop copy
/// and the tint it lays over it (outer tints included).
class _GlassScope extends InheritedWidget {
  const _GlassScope({
    required this.backdrop,
    required this.tint,
    required super.child,
  });

  final BackdropKey? backdrop;
  final Color? tint;

  @override
  bool updateShouldNotify(_GlassScope old) =>
      old.backdrop != backdrop || old.tint != tint;
}

/// "Скоро" chip next to a planned feature.
class SoonChip extends StatelessWidget {
  const SoonChip({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    // `.chip-soon`: transparent with a dashed muted outline
    return CustomPaint(
      painter: _DashedRRect(c.muted, 11, dash: 3, gap: 2, alpha: 1, width: 1),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(
          Strings.of(context).t('soon'),
          style: TextStyle(color: c.muted, fontSize: 11),
        ),
      ),
    );
  }
}

/// Dashed outline around a placeholder for a planned feature.
class StubOutline extends StatelessWidget {
  const StubOutline({
    super.key,
    required this.child,
    this.radius = 14,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DashedRRect(KestrelColors.of(context).muted, radius),
    child: Padding(padding: padding, child: child),
  );
}

class _DashedRRect extends CustomPainter {
  _DashedRRect(
    this.color,
    this.radius, {
    this.dash = 5,
    this.gap = 4,
    this.alpha = 0.6,
    this.width = 1.2,
  });

  final Color color;
  final double radius;
  final double dash;
  final double gap;
  final double alpha;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += dash + gap) {
        canvas.drawPath(m.extractPath(d, d + dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRect old) =>
      old.color != color || old.radius != radius;
}

/// `.section-title`: a small muted heading above a card.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
    child: Text(
      text,
      style: TextStyle(
        color: KestrelColors.of(context).muted,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// "LoRa" tag on rows and messages that went over the radio.
class LoraTag extends StatelessWidget {
  const LoraTag({super.key, this.size = 11});

  final double size;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      // `.tag-lora`: outlined in the LoRa colour
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: c.lora),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'LoRa',
        style: TextStyle(
          color: c.lora,
          fontSize: size,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Round count badge (unread messages).
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key, this.small = false});

  final int count;

  /// 18 px (tab bar, rail) instead of the list's 22 px.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      constraints: BoxConstraints(minWidth: small ? 18 : 22),
      height: small ? 18 : 22,
      padding: EdgeInsets.symmetric(horizontal: small ? 5 : 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(small ? 9 : 11),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: c.onAccent,
          fontSize: small ? 11 : 12,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}

/// Initial-letter avatar: round for people, rounded square for nodes and
/// rooms ([square]).
class KestrelAvatar extends StatelessWidget {
  const KestrelAvatar({
    super.key,
    required this.name,
    this.size = 48,
    this.square = false,
    this.lora = false,
    this.accent = false,
  });

  final String name;
  final double size;
  final bool square;

  /// Accent-tinted (the open conversation on desktop, the profile).
  final bool accent;

  /// Tinted with the LoRa colour (a radio-only peer or node).
  final bool lora;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final t = name.trim();
    final letter = t.isEmpty ? '?' : t.characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: lora
            ? c.loraSoft
            : accent
            ? c.accentSoft
            : c.surface2,
        borderRadius: BorderRadius.circular(square ? size * 0.29 : size / 2),
      ),
      child: Text(
        letter,
        style: TextStyle(
          color: lora
              ? c.lora
              : accent
              ? c.accentText
              : c.text,
          fontSize: size * 0.36,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// A row in a settings-style card: optional leading icon, title, subtitle,
/// trailing widget (chevron when [onTap] is set and nothing else is given).
class KestrelRow extends StatelessWidget {
  const KestrelRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.leading,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.monoSubtitle = false,
    this.subtitleColor,
  });

  final String title;
  final String? subtitle;

  /// Subtitle colour when it is a call to action (default: muted).
  final Color? subtitleColor;
  final IconData? icon;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final bool monoSubtitle;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final compact = KestrelLook.of(context).compact;
    final lead =
        leading ??
        (icon == null
            ? null
            : Icon(icon, size: 22, color: danger ? c.danger : c.muted));
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: compact ? 8 : 12,
        ),
        child: Row(
          children: [
            if (lead != null) ...[lead, const SizedBox(width: 14)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: danger ? c.danger : c.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: subtitleColor ?? c.muted,
                        fontSize: 13,
                        fontFamily: monoSubtitle ? kestrelMonoFamily : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null)
              trailing!
            else if (onTap != null)
              KIcon(KIcons.chevron, size: 18, color: c.muted),
          ],
        ),
      ),
    );
  }
}

/// A group of settings on a card: rows, switches and fields inside get the
/// card's inner padding (tiles with zero content padding line up with text).
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

/// A settings page. Phone, or a page pushed on desktop: the top bar and a
/// list of cards. The settings pane on desktop (`DesktopProfile.dc.html`
/// and the like): a 24 px heading, no bar, the [actions] at the end.
/// At most 760 px wide.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.actions,
    this.items,
    this.itemsEmpty,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  /// A long list under [children]: its rows scroll on a card of their own
  /// while the rest stays put ([HeaderListLayout]).
  final List<Widget>? items;

  /// Shown instead of the card when [items] is empty.
  final Widget? itemsEmpty;

  /// The page fills the desktop settings pane (wide window, first route).
  static bool isDesktopPane(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint &&
      (ModalRoute.of(context)?.isFirst ?? true);

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopPane(context);
    final items = [
      if (desktop)
        Text(
          title,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
        ),
      ...children,
      if (desktop && (actions?.isNotEmpty ?? false))
        Wrap(spacing: 8, runSpacing: 8, children: actions!),
    ];
    final padding = desktop
        ? const EdgeInsets.fromLTRB(40, 28, 40, 28)
        : const EdgeInsets.fromLTRB(16, 14, 16, 24);
    final gap = desktop ? 14.0 : 12.0;
    return Scaffold(
      appBar: desktop
          ? null
          : TopBarNav(title: title, actions: actions ?? const []),
      body: Align(
        // a wide window: the page sits in the middle (the settings pane and
        // the pages opened from it alike)
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: this.items != null
              ? HeaderListLayout(
                  header: items,
                  items: this.items!,
                  empty: itemsEmpty,
                  padding: padding,
                  gap: gap,
                )
              : ListView(
                  padding: padding,
                  children: [
                    for (final (i, c) in items.indexed) ...[
                      if (i > 0) SizedBox(height: gap),
                      c,
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

/// A page with a long list: the [header] stays put and only the [items]
/// scroll, on a card of their own (rows separated by hairlines) that is as
/// tall as its rows and at most the space left. When the window is too short
/// to leave [minList] for the list, the whole page scrolls instead.
class HeaderListLayout extends StatefulWidget {
  const HeaderListLayout({
    super.key,
    required this.header,
    required this.items,
    this.empty,
    this.card = true,
    this.cardColor,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 24),
    this.bottomInset = 0,
    this.gap = 12,
    this.minList = 200,
  });

  final List<Widget> header;
  final List<Widget> items;

  /// Shown instead of the list when [items] is empty.
  final Widget? empty;

  /// The rows on a rounded card (`.card.list`); off: bare rows (`.list`).
  final bool card;
  final Color? cardColor;
  final EdgeInsets padding;

  /// Space to scroll past the floating navigation, inside the viewport.
  final double bottomInset;
  final double gap;
  final double minList;

  /// More rows than this are built lazily.
  static const lazyFrom = 30;

  @override
  State<HeaderListLayout> createState() => _HeaderListLayoutState();
}

class _HeaderListLayoutState extends State<HeaderListLayout> {
  double? _headerHeight;

  /// The header moves between a [ListView] and a [Column] as the list grows,
  /// shrinks or empties (a search narrowing it): the key carries its state
  /// across, so a search field there keeps focus and the keyboard stays up.
  final _headKey = GlobalKey(debugLabel: 'header-list-head');

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final head = _SizeReporter(
      key: _headKey,
      onSize: (s) {
        if (s.height != _headerHeight) setState(() => _headerHeight = s.height);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, w) in widget.header.indexed) ...[
            if (i > 0) SizedBox(height: widget.gap),
            w,
          ],
        ],
      ),
    );
    final inset = widget.bottomInset;
    final scrollPadding = widget.padding.copyWith(
      bottom: widget.padding.bottom + inset,
    );
    Widget list({required bool scroll}) {
      final rowsPadding = scroll && inset > 0
          ? EdgeInsets.only(bottom: scrollPadding.bottom)
          : EdgeInsets.zero;
      // A long list is built lazily (only the rows on screen); its card
      // then fills the space left, which a list that long does anyway.
      final rows = scroll && widget.items.length > HeaderListLayout.lazyFrom
          ? ListView.separated(
              key: const ValueKey('header-list-rows'),
              primary: false,
              padding: rowsPadding,
              itemCount: widget.items.length,
              itemBuilder: (_, i) => widget.items[i],
              separatorBuilder: (_, _) =>
                  Divider(height: 1, thickness: 1, color: c.line),
            )
          : ListView(
              key: const ValueKey('header-list-rows'),
              shrinkWrap: true,
              primary: false,
              padding: rowsPadding,
              physics: scroll ? null : const NeverScrollableScrollPhysics(),
              children: [
                for (final (i, w) in widget.items.indexed) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: c.line),
                  w,
                ],
              ],
            );
      if (!widget.card) return rows;
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: widget.cardColor ?? c.surface,
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Material(type: MaterialType.transparency, child: rows),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final h = _headerHeight;
        final room = box.maxHeight - scrollPadding.vertical - widget.gap;
        final fits =
            box.maxHeight.isFinite && (h == null || room - h >= widget.minList);
        final hasHeader = widget.header.isNotEmpty;
        if (widget.items.isEmpty) {
          return ListView(
            padding: scrollPadding,
            children: [
              head,
              if (widget.empty != null) ...[
                if (hasHeader) SizedBox(height: widget.gap),
                widget.empty!,
              ],
            ],
          );
        }
        if (!fits) {
          return ListView(
            padding: scrollPadding,
            children: [
              head,
              if (hasHeader) SizedBox(height: widget.gap),
              list(scroll: false),
            ],
          );
        }
        return Padding(
          padding: inset > 0
              ? widget.padding.copyWith(bottom: 0)
              : widget.padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              if (hasHeader) SizedBox(height: widget.gap),
              Flexible(child: list(scroll: true)),
            ],
          ),
        );
      },
    );
  }
}

/// Reports its child's size after layout (once per change).
class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({super.key, required this.onSize, required super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSizeReporter renderObject,
  ) => renderObject.onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final s = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(s);
    });
  }
}

/// Rounded square with an icon (settings hub rows).
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 19, color: c.accentText),
    );
  }
}

/// Segmented control (filters such as Усі / Люди / Кімнати).
class KestrelSegmented<T> extends StatelessWidget {
  const KestrelSegmented({
    super.key,
    required this.values,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.keyPrefix = 'seg',
  });

  final List<T> values;
  final List<String> labels;
  final T selected;
  final ValueChanged<T> onChanged;

  /// Each segment gets the key `<keyPrefix>-<index>`.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.field,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final (i, v) in values.indexed)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
                child: Semantics(
                  selected: v == selected,
                  button: true,
                  child: InkWell(
                    key: ValueKey('$keyPrefix-$i'),
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => onChanged(v),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: v == selected
                            ? c.accentSoft
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: v == selected ? c.accentText : c.muted,
                          fontWeight: v == selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Tone of a [StatusChip].
enum ChipTone { plain, accent, lora, danger }

/// Small rounded chip with an optional status dot (connection, devices).
class StatusChip extends StatelessWidget {
  const StatusChip(
    this.label, {
    super.key,
    this.tone = ChipTone.plain,
    this.dot = false,
    this.frosted = false,
    this.onTap,
    this.fontSize = 13,
  });

  final String label;
  final ChipTone tone;

  /// 11 for the small chips inside rows (`голос групи`).
  final double fontSize;
  final bool dot;
  final bool frosted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final (bg, fg) = switch (tone) {
      ChipTone.plain => (c.surface2, c.text),
      ChipTone.accent => (c.accentSoft, c.accentText),
      ChipTone.lora => (c.loraSoft, c.lora),
      ChipTone.danger => (c.surface2, c.danger),
    };
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
        ],
        Text(
          label,
          style: TextStyle(color: fg, fontSize: fontSize),
        ),
      ],
    );
    final chip = frosted
        ? GlassSurface(
            shareBackdrop: true,
            frosted: true,
            control: true,
            borderRadius: BorderRadius.circular(999),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: content,
          )
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: tone == ChipTone.plain || tone == ChipTone.danger
                    ? c.line
                    : Colors.transparent,
              ),
            ),
            child: content,
          );
    if (onTap == null) return chip;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: chip,
    );
  }
}

/// Round icon button (`.icon-btn` / `.fab`): accent filled ([filled]),
/// glass outlined, or a dashed [stub] for a planned feature.
class RoundIconButton extends StatelessWidget {
  const RoundIconButton({
    super.key,
    this.icon,
    this.kicon,
    required this.tooltip,
    required this.onPressed,
    this.filled = false,
    this.frosted = false,
    this.size = 40,
    this.iconSize = 20,
    this.outlined = true,
    this.stub = false,
    this.color,
  });

  final IconData? icon;
  final KIconData? kicon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool filled;
  final bool frosted;
  final double size;
  final double iconSize;

  /// Glass outline (unfilled buttons only).
  final bool outlined;

  /// Dashed outline: the feature is planned, the button does nothing yet.
  final bool stub;

  /// Icon colour of an unfilled button (default: text).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final enabled = onPressed != null;
    final fg = filled ? (enabled ? c.onAccent : c.muted) : (color ?? c.text);
    Widget glyph = kicon != null
        ? KIcon(kicon!, size: iconSize, color: fg)
        : Icon(icon, size: iconSize, color: fg);
    Widget button = Material(
      color: filled ? (enabled ? c.accent : c.surface2) : Colors.transparent,
      shape: CircleBorder(
        side: !filled && !frosted && outlined && !stub
            ? BorderSide(color: c.glassLine)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(child: glyph),
        ),
      ),
    );
    if (frosted && !filled) {
      button = GlassSurface(
        frosted: true,
        control: true,
        borderRadius: BorderRadius.circular(size / 2),
        border: !stub,
        child: button,
      );
    }
    if (stub) {
      button = CustomPaint(
        foregroundPainter: _DashedRRect(
          c.muted,
          size / 2,
          dash: 4,
          gap: 3,
          alpha: frosted ? .65 : 1,
          width: 1.5,
        ),
        child: button,
      );
    }
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: button,
      ),
    );
  }
}

/// Rounded chip separating days in a conversation.
class DayChip extends StatelessWidget {
  const DayChip(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Center(child: StatusChip(label)),
  );
}

/// Grabber and title of a bottom sheet in the new style.
class SheetHeader extends StatelessWidget {
  const SheetHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// `.card.list`: rows on a rounded card, separated by hairlines.
class KCardList extends StatelessWidget {
  const KCardList({super.key, required this.children, this.color});

  final List<Widget> children;

  /// Card colour (default: surface).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color ?? c.surface,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, w) in children.indexed) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: c.line),
              w,
            ],
          ],
        ),
      ),
    );
  }
}

/// `.field`: a small muted label above its input.
class KField extends StatelessWidget {
  const KField({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 2),
        child: Text(
          label,
          style: TextStyle(
            color: KestrelColors.of(context).muted,
            fontSize: 13,
          ),
        ),
      ),
      const SizedBox(height: 6),
      child,
    ],
  );
}

// ---------------------------------------------------------------------------
// Shared components. Each class below has a mockup component of the same
// name in docs/design/project (page "Компоненти"); the mockup screens import
// those files and the app screens use these widgets. Change both together.
// ---------------------------------------------------------------------------

/// `TopBarNav.dc.html`: glass bar with back, an `.h2` title and optional
/// trailing widgets (a count, a "Скоро" chip, a primary action).
class TopBarNav extends StatelessWidget implements PreferredSizeWidget {
  const TopBarNav({super.key, required this.title, this.actions = const []});

  final String title;
  final List<Widget> actions;

  /// Bar height without the status bar (40 px button, 8 + 10 padding, line).
  static const height = 59.0;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final canPop = Navigator.of(context).canPop();
    return GlassSurface(
      shareBackdrop: GlassSurface.plainBehindBar(context),
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(canPop ? 8 : 20, 8, 12, 10),
            child: Row(
              children: [
                if (canPop) ...[
                  RoundIconButton(
                    key: const ValueKey('topbar-back'),
                    kicon: KIcons.back,
                    iconSize: 22,
                    outlined: false,
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final (i, a) in actions.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  a,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `ChatTopBar.dc.html`: the conversation header. Phone: back, avatar,
/// name and [subtitle] (short address), then [actions] (call). Desktop: no
/// back, accent avatar, call and contact info.
class ChatTopBar extends StatelessWidget {
  const ChatTopBar({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.onTitle,
    this.actions = const [],
    this.desktop = false,
  });

  final String title;
  final String? subtitle;
  final Widget? badge;
  final VoidCallback? onTitle;
  final List<Widget> actions;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final back = Navigator.of(context).canPop() && !desktop;
    return GlassSurface(
      shareBackdrop: GlassSurface.plainBehindBar(context),
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(20, 14, 20, 14)
                : EdgeInsets.fromLTRB(back ? 8 : 16, 8, 12, 10),
            child: Row(
              children: [
                if (back) ...[
                  RoundIconButton(
                    key: const ValueKey('chat-back'),
                    kicon: KIcons.back,
                    iconSize: 22,
                    outlined: false,
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 8),
                ],
                KestrelAvatar(name: title, size: 38, accent: desktop),
                SizedBox(width: desktop ? 12 : 8),
                Expanded(
                  child: InkWell(
                    key: const ValueKey('chat-title'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: onTitle,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (badge != null) ...[
                                const SizedBox(width: 8),
                                Flexible(child: badge!),
                              ],
                            ],
                          ),
                          if (subtitle != null)
                            Text(
                              subtitle!,
                              maxLines: 1,
                              style: monoStyle(context)
                                  .copyWith(fontSize: 12, color: c.muted),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                for (final (i, a) in actions.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  a,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `Composer.dc.html`: the message field. Phone: glass "+" and a glass
/// pill with the field, mic (planned) and the round send button. Desktop:
/// one glass bar with "+", the field, mic and a "Надіслати" button.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onSend,
    required this.onAttach,
    this.onKey,
    this.voiceButton,
    this.recording,
    this.quote,
    this.quoteLabel,
    this.quoteLeading,
    this.hint,
    this.onCancelQuote,
    this.desktop = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback? onSend;
  final String? quote;
  final String? quoteLabel;

  /// A thumbnail before the quote (the photo, file or contact attached).
  final Widget? quoteLeading;
  final String? hint;
  final VoidCallback? onCancelQuote;
  final VoidCallback onAttach;

  /// The mic (null: voice is not available here and the mic is a stub).
  final Widget? voiceButton;

  /// Shown in place of the text field while a voice message records.
  final Widget? recording;

  /// Hardware keys of the field (Enter sends).
  final FocusOnKeyEventCallback? onKey;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final input = Focus(
      onKeyEvent: onKey,
      canRequestFocus: false,
      skipTraversal: true,
      child: TextField(
        key: const ValueKey('composer-input'),
        focusNode: focusNode,
        controller: controller,
        minLines: 1,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        style: TextStyle(fontSize: desktop ? 14.5 : 15),
        decoration: InputDecoration(
          hintText:
              hint ??
              (desktop ? s.t('message_hint_desktop') : s.t('message_hint')),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
        onSubmitted: (_) => onSend?.call(),
      ),
    );
    final voice =
        voiceButton ??
        RoundIconButton(
          key: const ValueKey('composer-voice'),
          frosted: true,
          kicon: KIcons.mic,
          tooltip: s.t('voice_soon'),
          onPressed: null,
          stub: true,
          color: c.muted,
          size: 36,
          iconSize: 18,
        );
    final field = recording ?? input;
    final preview = quote == null
        ? null
        : Padding(
            padding: EdgeInsets.fromLTRB(
              desktop ? 20 : 12,
              0,
              desktop ? 20 : 12,
              4,
            ),
            child: GlassSurface(
              shareBackdrop: true,
              frosted: true,
              borderRadius: BorderRadius.circular(14),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  if (quoteLeading != null) ...[
                    quoteLeading!,
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(color: c.accent, width: 3),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              quoteLabel ?? '',
                              style: TextStyle(
                                color: c.accentText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              quote!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: s.t('cancel'),
                    onPressed: onCancelQuote,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          );
    final Widget controls;
    if (desktop) {
      controls = Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: GlassSurface(
          shareBackdrop: true,
          frosted: true,
          borderRadius: BorderRadius.circular(16),
          padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
          child: Row(
            children: [
              RoundIconButton(
                key: const ValueKey('composer-attach'),
                frosted: true,
                kicon: KIcons.plus,
                tooltip: s.t('attach'),
                outlined: false,
                size: 36,
                iconSize: 18,
                onPressed: onAttach,
              ),
              const SizedBox(width: 6),
              Expanded(child: field),
              voice,
              const SizedBox(width: 6),
              FilledButton(
                key: const ValueKey('composer-send'),
                style: FilledButton.styleFrom(shape: const StadiumBorder()),
                onPressed: onSend,
                child: Text(s.t('send')),
              ),
            ],
          ),
        ),
      );
    } else {
      controls = SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
          child: Row(
            children: [
              // A recording takes the whole width for its waveform.
              if (recording == null) ...[
                GlassSurface(
                  shareBackdrop: true,
                  frosted: true,
                  borderRadius: BorderRadius.circular(23),
                  child: RoundIconButton(
                    key: const ValueKey('composer-attach'),
                    kicon: KIcons.plus,
                    tooltip: s.t('attach'),
                    size: 46,
                    outlined: false,
                    onPressed: onAttach,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: GlassSurface(
                  shareBackdrop: true,
                  frosted: true,
                  borderRadius: BorderRadius.circular(23),
                  padding: const EdgeInsets.fromLTRB(16, 4, 5, 4),
                  child: Row(
                    children: [
                      Expanded(child: field),
                      voice,
                      const SizedBox(width: 4),
                      RoundIconButton(
                        key: const ValueKey('composer-send'),
                        kicon: KIcons.send,
                        tooltip: s.t('send'),
                        filled: true,
                        size: 36,
                        iconSize: 18,
                        onPressed: onSend,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [?preview, controls],
    );
  }
}

/// `ReactionBar.dc.html`: six quick reactions and "more", 44 px each.
class ReactionBar extends StatelessWidget {
  const ReactionBar({
    super.key,
    this.picked = const {},
    this.onPick,
    this.onMore,
    this.canRemove = true,
  });

  /// The reaction already given (highlighted), if any.
  final Set<String> picked;

  /// Null: reactions are not available yet.
  final ValueChanged<String>? onPick;
  final VoidCallback? onMore;
  final bool canRemove;

  static const emoji = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final bar = GlassSurface(
      key: const ValueKey('reaction-bar'),
      frosted: true,
      borderRadius: BorderRadius.circular(30),
      padding: const EdgeInsets.all(6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          for (final e in emoji)
            Material(
              color: picked.contains(e) ? c.accentSoft : Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('reaction-pick-$e'),
                onTap: onPick == null || (!canRemove && picked.contains(e))
                    ? null
                    : () => onPick!(e),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Text(
                      e,
                      style: const TextStyle(fontSize: 24, height: 1),
                    ),
                  ),
                ),
              ),
            ),
          RoundIconButton(
            key: const ValueKey('reaction-more'),
            kicon: KIcons.plus,
            tooltip: s.t('reactions_more'),
            outlined: false,
            color: c.muted,
            size: 44,
            onPressed: onMore,
          ),
        ],
      ),
    );
    if (onPick != null) return bar;
    return Tooltip(message: s.t('reactions_soon'), child: bar);
  }
}

/// One row of a [MenuCard].
class MenuCardItem {
  const MenuCardItem(
    this.label, {
    this.icon,
    this.keys,
    this.soon = false,
    this.danger = false,
    this.onTap,
    this.key,
    this.selected = false,
  });

  final String label;
  final KIconData? icon;

  /// The current choice of a picker: a check on the right.
  final bool selected;

  /// Keyboard shortcut shown on the right (desktop), e.g. `Ctrl+C`.
  final String? keys;

  /// Planned: dashed outline and "Скоро", not tappable.
  final bool soon;
  final bool danger;
  final VoidCallback? onTap;
  final Key? key;
}

/// `MenuCard.dc.html`: a floating card of actions (message menu, attach
/// menu on desktop).
class MenuCard extends StatelessWidget {
  const MenuCard({
    super.key,
    required this.items,
    this.width = 240,
    this.frosted = false,
  });

  final List<MenuCardItem> items;
  final double width;
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    Widget row(MenuCardItem i) {
      final content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            if (i.icon != null) ...[
              KIcon(i.icon!, size: 18, color: c.accentText),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                i.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: i.danger ? c.danger : c.text,
                ),
              ),
            ),
            if (i.soon)
              const SoonChip()
            else if (i.selected)
              KIcon(KIcons.check, size: 16, color: c.accentText)
            else if (i.keys != null)
              Text(
                i.keys!,
                style: monoStyle(context)
                    .copyWith(fontSize: 11, color: c.muted),
              ),
          ],
        ),
      );
      return InkWell(
        key: i.key,
        onTap: i.soon ? null : i.onTap,
        child: i.soon
            ? CustomPaint(
                foregroundPainter: _DashedRRect(
                  c.muted,
                  0,
                  dash: 4,
                  gap: 3,
                  alpha: 1,
                  width: 1.5,
                ),
                child: content,
              )
            : content,
      );
    }

    final content = Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (n, i) in items.indexed) ...[
            if (n > 0) Divider(height: 1, thickness: 1, color: c.line),
            row(i),
          ],
        ],
      ),
    );
    return Container(
      width: width,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: frosted ? null : c.surface,
        border: frosted ? null : Border.all(color: c.line),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: c.shadow,
            blurRadius: 40,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: frosted
          ? GlassSurface(
              frosted: true,
              borderRadius: BorderRadius.circular(20),
              child: content,
            )
          : content,
    );
  }
}

/// `.dialog` of the mockups (`DesktopNewChat.dc.html`): a centred card with
/// a title, the [children] 14 px apart and the [actions] on the right.
class KDialog extends StatelessWidget {
  const KDialog({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.width = 520,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final items = [
      Text(
        title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      ...children,
      if (actions.isNotEmpty)
        // a narrow phone stacks the buttons instead of overflowing
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          overflowSpacing: 8,
          overflowAlignment: OverflowBarAlignment.end,
          children: actions,
        ),
    ];
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width,
          maxHeight: MediaQuery.sizeOf(context).height - 48,
        ),
        child: Container(
          margin: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: c.line),
            boxShadow: [
              BoxShadow(
                color: c.shadow,
                blurRadius: 60,
                offset: const Offset(0, 20),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, w) in items.indexed) ...[
                    if (i > 0) const SizedBox(height: 14),
                    w,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a [KDialog] (or any page [builder] returns) over the mockups'
/// scrim.
Future<T?> showKDialog<T>(BuildContext context, WidgetBuilder builder) =>
    showDialog<T>(
      context: context,
      barrierColor: KestrelColors.of(context).scrim,
      builder: builder,
    );

/// Opens a [MenuCard] next to [anchor] (the widget that was tapped): under
/// it, right edges aligned, or above it when there is no room below; kept
/// inside the window. An item's `onTap` runs after the card closes.
Future<void> showMenuCard(
  BuildContext anchor, {
  required List<MenuCardItem> items,
  double width = 240,
  Key? key,
}) {
  final box = anchor.findRenderObject() as RenderBox?;
  final rect = box == null
      ? Rect.zero
      : box.localToGlobal(Offset.zero) & box.size;
  return showGeneralDialog<void>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, _) => CustomSingleChildLayout(
      delegate: _MenuCardLayout(rect),
      child: Material(
        type: MaterialType.transparency,
        child: MenuCard(
          key: key,
          width: width,
          items: [
            for (final i in items)
              MenuCardItem(
                i.label,
                key: i.key,
                icon: i.icon,
                keys: i.keys,
                soon: i.soon,
                danger: i.danger,
                selected: i.selected,
                onTap: i.onTap == null
                    ? null
                    : () {
                        Navigator.of(ctx).pop();
                        i.onTap!();
                      },
              ),
          ],
        ),
      ),
    ),
  );
}

class _MenuCardLayout extends SingleChildLayoutDelegate {
  _MenuCardLayout(this.anchor);
  final Rect anchor;

  static const _gap = 6.0;
  static const _margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(
    maxWidth: c.maxWidth - 2 * _margin,
    maxHeight: c.maxHeight - 2 * _margin,
  );

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = anchor.right - child.width;
    x = x.clamp(_margin, size.width - child.width - _margin);
    var y = anchor.bottom + _gap;
    if (y + child.height > size.height - _margin) {
      y = anchor.top - _gap - child.height;
    }
    y = y.clamp(_margin, size.height - child.height - _margin);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuCardLayout old) => old.anchor != anchor;
}

/// `AttachTile.dc.html`: one item of the attach grid (phone).
class AttachTile extends StatelessWidget {
  const AttachTile({
    super.key,
    required this.icon,
    required this.label,
    this.main = false,
    this.soon = false,
    this.onTap,
  });

  final KIconData icon;
  final String label;

  /// The first, accent item (location).
  final bool main;
  final bool soon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final tile = Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.line),
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: soon ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: main ? c.accent : c.surface2,
                  shape: BoxShape.circle,
                ),
                child: KIcon(icon, size: 22, color: main ? c.onAccent : c.text),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (soon) ...[const SizedBox(height: 6), const SoonChip()],
            ],
          ),
        ),
      ),
    );
    if (!soon) return tile;
    return StubOutline(radius: 20, padding: EdgeInsets.zero, child: tile);
  }
}

/// `AddressField.dc.html`: a labelled address with a copy button. Phone:
/// a field box with a round copy icon. Desktop: the address and a
/// "Копіювати" button.
class AddressField extends StatelessWidget {
  const AddressField({
    super.key,
    required this.address,
    required this.onCopy,
    this.label,
    this.desktop = false,
  });

  final String address;
  final VoidCallback onCopy;

  /// Defaults to "Адреса".
  final String? label;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final text = SelectableText(
      address,
      key: const ValueKey('contact-address'),
      style: monoStyle(context)
          .copyWith(fontSize: desktop ? 12.5 : 13, color: c.text),
    );
    final Widget body;
    if (desktop) {
      body = Row(
        children: [
          Expanded(child: text),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const ValueKey('contact-copy'),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              textStyle: const TextStyle(
                fontFamily: kestrelFontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: onCopy,
            child: Text(s.t('copy')),
          ),
        ],
      );
    } else {
      body = Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        decoration: BoxDecoration(
          color: c.field,
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: 8),
            Material(
              color: c.surface2,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('contact-copy'),
                onTap: onCopy,
                child: Tooltip(
                  message: s.t('copy_address'),
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Center(
                      child: KIcon(KIcons.copy, size: 16, color: c.text),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return KField(label: label ?? s.t('contact_address'), child: body);
  }
}

/// `.topbar` with the `.h1` of a tab (LoRa, Nodes).
class TabTopBar extends StatelessWidget implements PreferredSizeWidget {
  const TabTopBar({super.key, required this.title, this.actions = const []});

  final String title;

  /// Round buttons at the right of the title (`Nodes.dc.html`: the map).
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return GlassSurface(
      shareBackdrop: GlassSurface.plainBehindBar(context),
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                for (final a in actions) ...[const SizedBox(width: 8), a],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
