import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'kestrel_icons.dart';
import 'kestrel_theme.dart';

/// Translucent blurred chrome (tab bar, top bar, composer, sheets). Content
/// stays flat; only floating chrome is glass. With "less transparency" it
/// is a solid surface without blur.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = BorderRadius.zero,
    this.border = true,
    this.padding,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool border;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final solid = KestrelLook.of(context).lessGlass;
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? c.surface : c.glass,
        borderRadius: borderRadius,
        border: border ? Border.all(color: c.glassLine) : null,
      ),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
    if (solid) return box;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: box,
      ),
    );
  }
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
  });

  final String title;
  final String? subtitle;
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
                        color: c.muted,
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

/// A settings page: app bar and a list of cards, at most 760 px wide so it
/// reads well in the desktop content pane.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.actions,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            for (final (i, c) in children.indexed) ...[
              if (i > 0) const SizedBox(height: 12),
              c,
            ],
          ],
        ),
      ),
    ),
  );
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
    this.onTap,
  });

  final String label;
  final ChipTone tone;
  final bool dot;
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
    final chip = Container(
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
      child: Row(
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
          Text(label, style: TextStyle(color: fg, fontSize: 13)),
        ],
      ),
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
        side: !filled && outlined && !stub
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
    if (stub) {
      button = CustomPaint(
        foregroundPainter: _DashedRRect(
          c.muted,
          size / 2,
          dash: 4,
          gap: 3,
          alpha: 1,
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

/// `.topbar-nav`: a glass bar with back and an `.h2` title.
class KTopBar extends StatelessWidget {
  const KTopBar({super.key, required this.title, this.actions = const []});

  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final canPop = Navigator.of(context).canPop();
    return GlassSurface(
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
                  IconButton(
                    key: const ValueKey('topbar-back'),
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    icon: KIcon(KIcons.back, color: c.text),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 4),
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
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
