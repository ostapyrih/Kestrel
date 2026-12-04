import 'package:flutter/painting.dart';

import 'micron_layout.dart';

/// Advances of non-ASCII glyph clusters, measured once per font size and
/// face. Keys: (cluster, scaled font size, weight, style).
final _advances = <(String, double, FontWeight?, FontStyle?), double>{};

const _maxCached = 4096;

double _advance(String cluster, TextStyle style, TextScaler scaler) {
  final fs = scaler.scale(style.fontSize ?? 14);
  final key = (cluster, fs, style.fontWeight, style.fontStyle);
  final hit = _advances[key];
  if (hit != null) return hit;
  final tp = TextPainter(
    text: TextSpan(
      text: cluster,
      style: TextStyle(
        fontFamily: style.fontFamily,
        fontFamilyFallback: style.fontFamilyFallback,
        fontSize: style.fontSize,
        fontWeight: style.fontWeight,
        fontStyle: style.fontStyle,
        fontFeatures: style.fontFeatures,
        letterSpacing: 0,
      ),
    ),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final w = tp.maxIntrinsicWidth;
  tp.dispose();
  if (_advances.length >= _maxCached) _advances.clear();
  return _advances[key] = w;
}

/// Splits [text] into runs so that every glyph advances exactly its column
/// count ([runeColumns]) of grid cells.
///
/// The page font (JetBrains Mono) has no Braille, few geometric shapes,
/// arrows or symbols; those come from a fallback font with another advance
/// and push the rest of the row out of the grid (retTUI and MeshChatX keep
/// the terminal grid). Such a cluster gets its own run with the letter
/// spacing that makes up the difference. ASCII is always in the page font.
///
/// Returns `null` when no glyph needs a correction (the common case), else
/// `(text, letterSpacing)` runs; `letterSpacing` is `null` for plain runs.
List<(String, double?)>? micronGridRuns(
  String text,
  TextStyle style,
  TextScaler scaler,
) {
  var ascii = true;
  for (final u in text.codeUnits) {
    if (u >= 0x80) {
      ascii = false;
      break;
    }
  }
  if (ascii) return null;
  final cell = scaler.scale(style.fontSize ?? 14) * micronCharEm;
  final runes = text.runes.toList();
  final out = <(String, double?)>[];
  final buf = StringBuffer();
  var fixed = false;
  var i = 0;
  while (i < runes.length) {
    final r = runes[i];
    if (r < 0x80) {
      buf.writeCharCode(r);
      i++;
      continue;
    }
    // A base glyph and the zero-width marks after it render as one cluster.
    var j = i + 1;
    while (j < runes.length && runeColumns(runes[j]) == 0) {
      j++;
    }
    final cluster = String.fromCharCodes(runes, i, j);
    final cols = runeColumns(r);
    final diff = cols * cell - _advance(cluster, style, scaler);
    if (diff.abs() < 0.01) {
      buf.write(cluster);
    } else if (buf.isEmpty && out.isNotEmpty && out.last.$2 == diff) {
      // Letter spacing applies per glyph: a run of Braille stays one span.
      out[out.length - 1] = (out.last.$1 + cluster, diff);
    } else {
      if (buf.isNotEmpty) {
        out.add((buf.toString(), null));
        buf.clear();
      }
      out.add((cluster, diff));
      fixed = true;
    }
    i = j;
  }
  if (!fixed) return null;
  if (buf.isNotEmpty) out.add((buf.toString(), null));
  return out;
}
