/// Micron tables (`` `t ``): a port of `MarkdownToMicron.format_table_raw`
/// (`RNS/Utilities/rngit/util.py`), which NomadNet's `render_table` uses to
/// turn the markdown rows between two `` `t `` lines into box-drawn Micron
/// lines. Pure Dart.
library;

/// Width of [rune] in terminal cells: 0 for combining marks, 2 for East Asian
/// wide and emoji, else 1.
int runeColumns(int r) {
  if (r == 0) return 0;
  if ((r >= 0x0300 && r <= 0x036F) ||
      (r >= 0x1AB0 && r <= 0x1AFF) ||
      (r >= 0x1DC0 && r <= 0x1DFF) ||
      (r >= 0x20D0 && r <= 0x20FF) ||
      (r >= 0xFE00 && r <= 0xFE0F) ||
      (r >= 0xFE20 && r <= 0xFE2F) ||
      r == 0x200B ||
      r == 0x200C ||
      r == 0x200D) {
    return 0;
  }
  if ((r >= 0x1100 && r <= 0x115F) ||
      (r >= 0x2E80 && r <= 0x303E) ||
      (r >= 0x3041 && r <= 0x33FF) ||
      (r >= 0x3400 && r <= 0x4DBF) ||
      (r >= 0x4E00 && r <= 0x9FFF) ||
      (r >= 0xA000 && r <= 0xA4CF) ||
      (r >= 0xAC00 && r <= 0xD7A3) ||
      (r >= 0xF900 && r <= 0xFAFF) ||
      (r >= 0xFE30 && r <= 0xFE6F) ||
      (r >= 0xFF00 && r <= 0xFF60) ||
      (r >= 0xFFE0 && r <= 0xFFE6) ||
      (r >= 0x1F300 && r <= 0x1F64F) ||
      (r >= 0x1F900 && r <= 0x1F9FF) ||
      (r >= 0x20000 && r <= 0x3FFFD)) {
    return 2;
  }
  return 1;
}

/// Width of [s] in monospace columns (wide characters count 2).
int displayColumns(String s) {
  var n = 0;
  for (final r in s.runes) {
    n += runeColumns(r);
  }
  return n;
}

/// Default and minimum sizes (`MAX_TABLE_WIDTH`, `TABLE_MIN_COL_WIDTH`).
const micronTableMaxWidth = 100;
const _minCol = 3;

final _fgBg3 = RegExp(r'`[FB][0-9a-fA-F]{3}');
final _fgBg6 = RegExp(r'`[FB]T[0-9a-fA-F]{6}');
final _fmt = RegExp(r'`[!*_=]');

/// Width of a cell as shown: Micron colour and format tags take no room.
int _visibleWidth(String text) {
  final t = text
      .replaceAll(_fgBg3, '')
      .replaceAll(_fgBg6, '')
      .replaceAll(_fmt, '')
      .replaceAll('`f`b', '')
      .replaceAll('`f', '')
      .replaceAll('`b', '');
  return displayColumns(t);
}

List<String> _row(String line) {
  var l = line.trim();
  if (l.startsWith('|')) l = l.substring(1);
  if (l.endsWith('|')) l = l.substring(0, l.length - 1);
  final cells = <String>[];
  final cur = StringBuffer();
  var escaped = false;
  for (final c in l.split('')) {
    if (escaped) {
      cur.write(c);
      escaped = false;
    } else if (c == r'') {
      escaped = true;
    } else if (c == '|') {
      cells.add(cur.toString().trim());
      cur.clear();
    } else {
      cur.write(c);
    }
  }
  cells.add(cur.toString().trim());
  return cells;
}

List<String> _alignments(String line) => [
  for (final c in _row(line))
    if (c.startsWith(':') && c.endsWith(':'))
      'center'
    else if (c.endsWith(':'))
      'right'
    else
      'left',
];

/// Cuts [text] to less than [width] columns, closes the tags it leaves
/// open and adds an ellipsis (`_truncate_cell`).
String _truncate(String text, int width) {
  if (_visibleWidth(text) <= width) return text;
  var cut = text.length;
  while (cut > 0 && _visibleWidth(text.substring(0, cut)) >= width) {
    cut--;
  }
  final t = text.substring(0, cut);
  final active = <String>{};
  final order = <String>[];
  var fg = false;
  var bg = false;
  var i = 0;
  while (i < t.length) {
    if (t[i] == '`' && i + 1 < t.length) {
      final c = t[i + 1];
      if ('!*_='.contains(c)) {
        if (!active.remove(c)) {
          active.add(c);
          order.add(c);
        }
        i += 2;
        continue;
      } else if (c == 'f') {
        fg = false;
        i += 2;
        continue;
      } else if (c == 'b') {
        bg = false;
        i += 2;
        continue;
      } else if (c == 'F' || c == 'B') {
        if (c == 'F') {
          fg = true;
        } else {
          bg = true;
        }
        i += (i + 2 < t.length && t[i + 2] == 'T') ? 8 : 5;
        continue;
      }
    }
    i++;
  }
  final closers = StringBuffer();
  if (fg) closers.write('`f');
  if (bg) closers.write('`b');
  for (final f in order) {
    if (active.contains(f)) closers.write('`$f');
  }
  return '$t$closers…';
}

String _pad(String text, int width, String align) {
  final t = _truncate(text, width);
  final padding = width - _visibleWidth(t);
  if (padding <= 0) return t;
  switch (align) {
    case 'right':
      return '${' ' * padding}$t';
    case 'center':
      final left = padding ~/ 2;
      return '${' ' * left}$t${' ' * (padding - left)}';
    default:
      return '$t${' ' * padding}';
  }
}

/// Formats markdown table [rows] (header, `---` separator, data rows) as
/// Micron lines: a box with a header, a rule under it and the data rows
/// aligned as the separator asks. [align] (`l`, `c`, `r`) wraps the table in
/// that page alignment. Fewer than two rows are returned unchanged.
List<String> formatMicronTable(
  List<String> rows, {
  String? align,
  int maxWidth = micronTableMaxWidth,
}) {
  if (rows.length < 2) return rows;
  final header = _row(rows[0]);
  final n = header.length;
  final aligns = _alignments(rows[1]);
  while (aligns.length < n) {
    aligns.add('left');
  }
  final data = <List<String>>[];
  for (var r = 2; r < rows.length; r++) {
    final cells = _row(rows[r]);
    while (cells.length < n) {
      cells.add('');
    }
    data.add(cells.sublist(0, n));
  }
  final widths = List.filled(n, 0);
  for (final row in [header, ...data]) {
    for (var i = 0; i < n; i++) {
      final w = _visibleWidth(row[i]);
      if (w > widths[i]) widths[i] = w;
    }
  }
  for (var i = 0; i < n; i++) {
    if (widths[i] < _minCol) widths[i] = _minCol;
  }
  final total = widths.fold(0, (a, b) => a + b) + n * 3 + 1;
  if (total > maxWidth) {
    var excess = total - maxWidth;
    final order = List.generate(n, (i) => i)
      ..sort((a, b) => widths[b].compareTo(widths[a]));
    for (final i in order) {
      if (excess <= 0) break;
      final cut = excess < widths[i] - _minCol ? excess : widths[i] - _minCol;
      widths[i] -= cut;
      excess -= cut;
    }
  }
  String border(String l, String m, String r) {
    final b = StringBuffer(l);
    for (var i = 0; i < n; i++) {
      b.write('─' * (widths[i] + 2));
      b.write(i < n - 1 ? m : r);
    }
    return b.toString();
  }

  String line(List<String> cells, List<String> al) {
    final b = StringBuffer('│');
    for (var i = 0; i < n; i++) {
      b.write(' ${_pad(cells[i], widths[i], al[i])} │');
    }
    return b.toString();
  }

  return [
    if (align != null) '`$align',
    border('┌', '┬', '┐'),
    line(header, List.filled(n, 'left')),
    border('├', '┼', '┤'),
    for (final row in data) line(row, aligns),
    border('└', '┴', '┘'),
    if (align != null) '`a',
  ];
}
