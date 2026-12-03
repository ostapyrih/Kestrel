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
