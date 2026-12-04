import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';

/// The node map (`NodesMap.dc.html`), planned: the map ground, the area
/// where this device's radio is heard and its own pin, with a sheet that
/// says what will show here. No nodes are drawn until locations exist.
class NodesMapScreen extends StatelessWidget {
  const NodesMapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: TopBarNav(title: s.t('nodes_map'), actions: const [SoonChip()]),
      body: const NodesMapView(),
    );
  }
}

/// The map itself, for the phone screen and the desktop Nodes pane.
class NodesMapView extends StatelessWidget {
  const NodesMapView({super.key});

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final s = Strings.of(context);
    return Stack(
      key: const ValueKey('nodes-map'),
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: c.surface2,
          child: CustomPaint(
            painter: _MapPainter(
              roads: c.muted.withValues(alpha: 0.28),
              area: c.loraSoft,
              areaLine: c.lora,
              pin: c.accent,
              pinRing: c.bg,
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(24),
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.t('nodes_map_title'),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SoonChip(),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.t('nodes_map_body'),
                        style: TextStyle(
                          color: c.muted,
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A few soft roads, the dashed radio area and this device's pin, scaled to
/// the size (the mockup's 390 × 844 drawing).
class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.roads,
    required this.area,
    required this.areaLine,
    required this.pin,
    required this.pinRing,
  });

  final Color roads;
  final Color area;
  final Color areaLine;
  final Color pin;
  final Color pinRing;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 390;
    final sy = size.height / 844;
    Offset p(double x, double y) => Offset(x * sx, y * sy);
    final road = Paint()
      ..color = roads
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    void curve(List<double> v, double w) {
      final path = Path()..moveTo(p(v[0], v[1]).dx, p(v[0], v[1]).dy);
      if (v.length == 8) {
        final a = p(v[2], v[3]), b = p(v[4], v[5]), e = p(v[6], v[7]);
        path.cubicTo(a.dx, a.dy, b.dx, b.dy, e.dx, e.dy);
      } else {
        final e = p(v[2], v[3]);
        path.lineTo(e.dx, e.dy);
      }
      canvas.drawPath(path, road..strokeWidth = w);
    }

    curve([-20, 300, 90, 280, 180, 360, 410, 330], 10);
    curve([120, -10, 140, 200, 90, 500, 160, 860], 7);
    curve([-10, 620, 400, 540], 5);
    curve([260, -10, 300, 860], 4);
    curve([0, 160, 390, 210], 3);

    final centre = Offset(size.width / 2, size.height / 2);
    final r = 120 * (sx < sy ? sx : sy) * 1.4;
    canvas.drawCircle(centre, r, Paint()..color = area);
    final ring = Paint()
      ..color = areaLine
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    const dash = 4.0, gap = 6.0;
    final circle = Path()..addOval(Rect.fromCircle(center: centre, radius: r));
    for (final m in circle.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += dash + gap) {
        canvas.drawPath(m.extractPath(d, d + dash), ring);
      }
    }
    canvas.drawCircle(centre, 12, Paint()..color = pinRing);
    canvas.drawCircle(centre, 9, Paint()..color = pin);
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.roads != roads ||
      old.area != area ||
      old.areaLine != areaLine ||
      old.pin != pin ||
      old.pinRing != pinRing;
}
