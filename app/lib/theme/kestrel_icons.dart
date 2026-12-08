import 'package:material_ui/material_ui.dart';

/// A line icon from the design mockups: SVG path data on a 24×24 grid,
/// stroked (or filled) in the current icon colour.
class KIconData {
  const KIconData(this.d, {this.stroke = 2, this.fill = false});

  /// SVG path data (`M`, `L`, `H`, `V`, `C`, `A`, `Z` and lower case).
  final String d;
  final double stroke;
  final bool fill;
}

/// The icons of the redesign (docs/design/project), drawn the way the
/// mockups draw them instead of Material glyphs.
abstract final class KIcons {
  // navigation sections (tab bar and rail)
  static const chats = KIconData('M4 5h16v11H9l-5 4z', stroke: 1.9);
  static const nodes = KIconData(
    'M5 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4M19 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4'
    'M12 8a2 2 0 1 0 0 4a2 2 0 1 0 0-4M12 16a2 2 0 1 0 0 4a2 2 0 1 0 0-4'
    'M6.7 7l3.6 2M17.3 7l-3.6 2M12 12v4',
    stroke: 1.9,
  );
  static const browser = KIconData(
    'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M3 12h18'
    'M12 3c3 3.2 3 14.8 0 18M12 3c-3 3.2-3 14.8 0 18',
    stroke: 1.9,
  );
  static const lora = KIconData(
    'M12 13v8M9 21h6M10 11a2 2 0 1 0 4 0a2 2 0 1 0-4 0'
    'M8.5 7.5a5 5 0 0 0 0 7M15.5 7.5a5 5 0 0 1 0 7'
    'M5.6 4.6a9 9 0 0 0 0 12.8M18.4 4.6a9 9 0 0 1 0 12.8',
    stroke: 1.9,
  );
  static const settings = KIconData(
    'M4 7h10M18 7h2M4 17h4M12 17h8'
    'M14 7a2 2 0 1 0 4 0a2 2 0 1 0-4 0M8 17a2 2 0 1 0 4 0a2 2 0 1 0-4 0',
    stroke: 1.9,
  );

  // the desktop rail draws some sections a little differently
  static const railNodes = KIconData(
    'M5 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4M19 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4'
    'M12 8a2 2 0 1 0 0 4a2 2 0 1 0 0-4M12 16a2 2 0 1 0 0 4a2 2 0 1 0 0-4'
    'M6.7 7l3.6 2M17.3 7l-3.6 2M12 12v4',
  );
  static const railChats = KIconData('M4 5h16v11H9l-5 4z');
  static const railBrowser = KIconData(
    'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M3 12h18'
    'M12 3c3.5 3.5 3.5 14.5 0 18M12 3c-3.5 3.5-3.5 14.5 0 18',
  );
  static const railLora = KIconData(
    'M12 21v-9M8.5 8.5a5 5 0 0 1 7 0M5.5 5.5a9 9 0 0 1 13 0',
  );
  static const railSettings = KIconData(
    'M4 6h9M17 6h3M15 4v4M4 12h3M11 12h9M9 10v4M4 18h11M19 18h1M17 16v4',
  );

  // actions
  static const back = KIconData('M15 5l-7 7 7 7');
  static const chevron = KIconData('M9 5l7 7-7 7');
  static const plus = KIconData('M12 5v14M5 12h14', stroke: 2.2);
  static const close = KIconData('M6 6l12 12M18 6L6 18');
  static const search = KIconData(
    'M4 11a7 7 0 1 0 14 0a7 7 0 1 0-14 0M20 20l-3.5-3.5',
  );
  static const send = KIconData('M12 19V5M5 12l7-7 7 7', stroke: 2.2);
  static const mic = KIconData(
    'M12 3a3 3 0 0 1 3 3v5a3 3 0 0 1-6 0V6a3 3 0 0 1 3-3z'
    'M5 11a7 7 0 0 0 14 0M12 18v3',
  );
  static const call = KIconData(
    'M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2'
    'A16 16 0 0 1 3 6a2 2 0 0 1 2-2',
  );
  static const info = KIconData(
    'M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0M12 11v6M12 7.5v.5',
  );
  static const copy = KIconData(
    'M11 9h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-8a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2z'
    'M5 15V5a1 1 0 0 1 1-1h10',
  );
  static const check = KIconData('M5 12l5 5 9-10', stroke: 3.2);
  static const play = KIconData('M7 4l13 8-13 8z', fill: true);

  // attach sheet
  static const place = KIconData(
    'M12 21s-7-6.2-7-12a7 7 0 0 1 14 0c0 5.8-7 12-7 12z'
    'M12 11.5a2.5 2.5 0 1 0 0-5a2.5 2.5 0 1 0 0 5',
  );
  static const photo = KIconData(
    'M4 6h3l2-2h6l2 2h3v13H4zM12 16a3.5 3.5 0 1 0 0-7a3.5 3.5 0 1 0 0 7',
  );
  static const gallery = KIconData(
    'M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4M15.5 10a1.5 1.5 0 1 0 0-3a1.5 1.5 0 1 0 0 3',
  );
  static const file = KIconData('M6 3h8l4 4v14H6zM14 3v4h4');
  static const download = KIconData('M12 4v11M7 10l5 5 5-5M5 20h14');
  static const voice = KIconData('M9 3h6v11H9zM5 11a7 7 0 0 0 14 0M12 18v3');
  static const paper = KIconData(
    'M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 18h2v2h-2z',
  );
  static const contact = KIconData(
    'M12 12a4 4 0 1 0 0-8a4 4 0 1 0 0 8M4 21a8 8 0 0 1 16 0',
  );

  // browser (Browser.dc.html, DesktopBrowser.dc.html)
  static const reload = KIconData('M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7');
  static const lock = KIconData(
    'M7 11h10a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2z'
    'M8 11V8a4 4 0 0 1 8 0v3',
    stroke: 2.2,
  );
  static const identify = KIconData(
    'M10 4a4 4 0 1 0 0 8a4 4 0 1 0 0-8M3 20a7 7 0 0 1 11-5.7M15 18l2 2 4-4',
  );
  static const bookmark = KIconData('M6 3h12v18l-6-4-6 4z');
  static const map = KIconData(
    'M9 4L3 6v14l6-2 6 2 6-2V4l-6 2zM9 4v14M15 6v14',
  );
  static const more = KIconData(
    'M5 11a1 1 0 1 0 0 2a1 1 0 1 0 0-2M12 11a1 1 0 1 0 0 2a1 1 0 1 0 0-2'
    'M19 11a1 1 0 1 0 0 2a1 1 0 1 0 0-2',
    stroke: 2.4,
  );
}

/// Draws a [KIconData] at [size] in [color] (default: the icon theme).
class KIcon extends StatelessWidget {
  const KIcon(this.icon, {super.key, this.size = 22, this.color});

  final KIconData icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? const Color(0xFF000000);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _KIconPainter(icon, c)),
    );
  }
}

class _KIconPainter extends CustomPainter {
  _KIconPainter(this.icon, this.color);

  final KIconData icon;
  final Color color;

  static final _cache = <String, Path>{};

  @override
  void paint(Canvas canvas, Size size) {
    final path = _cache.putIfAbsent(icon.d, () => parseSvgPath(icon.d));
    final s = size.width / 24;
    canvas.save();
    canvas.scale(s, s);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    if (icon.fill) {
      paint.style = PaintingStyle.fill;
    } else {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = icon.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
    }
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KIconPainter old) =>
      old.icon != icon || old.color != color;
}

/// Parses SVG path data into a [Path] (the subset the mockups use: move,
/// line, horizontal, vertical, cubic, arc, close; absolute and relative).
Path parseSvgPath(String d) {
  final tokens = RegExp(
    r'[MmLlHhVvCcSsAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?',
  ).allMatches(d).map((m) => m.group(0)!).toList();
  final path = Path();
  var i = 0;
  var cmd = '';
  var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0;
  var lastC2x = 0.0, lastC2y = 0.0;
  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);
  double n() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (isCmd(tokens[i])) {
      cmd = tokens[i++];
    } else if (cmd == 'M') {
      cmd = 'L';
    } else if (cmd == 'm') {
      cmd = 'l';
    }
    final rel = cmd == cmd.toLowerCase();
    final ox = rel ? x : 0.0, oy = rel ? y : 0.0;
    switch (cmd.toUpperCase()) {
      case 'M':
        x = ox + n();
        y = oy + n();
        sx = x;
        sy = y;
        path.moveTo(x, y);
      case 'L':
        x = ox + n();
        y = oy + n();
        path.lineTo(x, y);
      case 'H':
        x = ox + n();
        path.lineTo(x, y);
      case 'V':
        y = oy + n();
        path.lineTo(x, y);
      case 'C':
        final x1 = ox + n(), y1 = oy + n();
        final x2 = ox + n(), y2 = oy + n();
        x = ox + n();
        y = oy + n();
        path.cubicTo(x1, y1, x2, y2, x, y);
        lastC2x = x2;
        lastC2y = y2;
        continue;
      case 'S':
        final x1 = 2 * x - lastC2x, y1 = 2 * y - lastC2y;
        final x2 = ox + n(), y2 = oy + n();
        x = ox + n();
        y = oy + n();
        path.cubicTo(x1, y1, x2, y2, x, y);
        lastC2x = x2;
        lastC2y = y2;
        continue;
      case 'A':
        final rx = n(), ry = n(), rot = n();
        final large = n() != 0, sweep = n() != 0;
        x = ox + n();
        y = oy + n();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          rotation: rot,
          largeArc: large,
          clockwise: sweep,
        );
      case 'Z':
        path.close();
        x = sx;
        y = sy;
    }
    lastC2x = x;
    lastC2y = y;
  }
  return path;
}
