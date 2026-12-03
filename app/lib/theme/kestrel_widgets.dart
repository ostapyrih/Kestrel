import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.line),
      ),
      child: Text(
        Strings.of(context).t('soon'),
        style: TextStyle(
          color: c.muted,
          fontSize: 11,
          fontWeight: FontWeight.w600,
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
  _DashedRRect(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRRect old) =>
      old.color != color || old.radius != radius;
}

/// Small uppercase section heading above a card.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: KestrelColors.of(context).muted,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
      ),
    ),
  );
}

/// "LoRa" tag on rows and messages that went over the radio.
class LoraTag extends StatelessWidget {
  const LoraTag({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: c.loraSoft,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'LoRa',
        style: TextStyle(
          color: c.lora,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Round count badge (unread messages).
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        style: TextStyle(
          color: c.onAccent,
          fontSize: 11,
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
    this.size = 44,
    this.square = false,
    this.lora = false,
  });

  final String name;
  final double size;
  final bool square;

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
        color: lora ? c.loraSoft : c.accentSoft,
        borderRadius: BorderRadius.circular(square ? size * 0.28 : size / 2),
      ),
      child: Text(
        letter,
        style: TextStyle(
          color: lora ? c.lora : c.accentText,
          fontSize: size * 0.4,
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
              Icon(Icons.chevron_right, color: c.muted),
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
