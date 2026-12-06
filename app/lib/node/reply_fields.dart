import 'dart:convert';

import 'package:reticulum/reticulum.dart';

import 'chat_fields.dart';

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

({String target, String quote})? readReply(Map<Object?, Object?> fields) {
  final legacy = chatFieldMap(fields[0x10]);
  final target =
      chatFieldHash(fields[LxmfField.replyTo]) ??
      chatFieldHash(legacy?['reply_to']);
  if (target == null) return null;
  final value = fields[LxmfField.replyQuote];
  final quote = value is List<int>
      ? utf8.decode(
          value.take(_maxQuoteBytes + 4).toList(),
          allowMalformed: true,
        )
      : chatFieldText(value) ?? '';
  return (target: target, quote: replyExcerpt(quote));
}

/// The format also travels as regular text through older bridge versions.
({String quote, String body})? splitQuotedReply(String text) {
  final boundary = text.indexOf('\n\n');
  if (boundary < 0 || !text.startsWith('> ')) return null;
  final lines = text.substring(0, boundary).split('\n');
  if (lines.any((line) => !line.startsWith('> '))) return null;
  return (
    quote: lines.map((line) => line.substring(2)).join('\n'),
    body: text.substring(boundary + 2),
  );
}
