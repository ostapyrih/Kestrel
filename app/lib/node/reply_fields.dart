import 'dart:convert';

import 'package:reticulum/reticulum.dart';

const _maxQuoteBytes = 200;

String replyExcerpt(String source) {
  final excerpt = StringBuffer();
  var bytes = 0;
  for (final rune in source.trim().runes) {
    final character = String.fromCharCode(rune);
    final size = utf8.encode(character).length;
    if (bytes + size > _maxQuoteBytes) break;
    excerpt.write(character);
    bytes += size;
  }
  return excerpt.toString();
}

String quotedReplyText(String quote, String text) {
  if (quote.isEmpty) return text;
  final lines = quote.split('\n').map((line) => '> $line').join('\n');
  return '$lines\n\n$text';
}

String readReplyQuote(Map<Object?, Object?> fields) {
  final target = fields[LxmfField.replyTo];
  final quote = fields[LxmfField.replyQuote];
  if (target is! List<int> || target.length != 32 || quote is! List<int>) {
    return '';
  }
  // Accept UTF-8 previews from peers and bound the stored excerpt.
  return replyExcerpt(
    utf8.decode(quote.take(204).toList(), allowMalformed: true),
  );
}
