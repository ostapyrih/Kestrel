import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'attachment_fields.dart';

Uint8List compressAttachmentPhoto(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null || info.width * info.height > 50 * 1000 * 1000) {
    throw const FormatException('invalid or oversized photo');
  }
  final decoded = decoder!.decodeFrame(0);
  if (decoded == null) throw const FormatException('invalid photo');
  var image = img.bakeOrientation(decoded);
  if (image.width > 1280 || image.height > 1280) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? 1280 : null,
      height: image.width < image.height ? 1280 : null,
      interpolation: img.Interpolation.average,
    );
  }
  // Raster conversion removes format-specific data, including EXIF location.
  final pixels = img.Image(
    width: image.width,
    height: image.height,
    numChannels: 3,
  );
  img.compositeImage(pixels, image);
  final compressed = img.encodeJpg(pixels, quality: 76);
  if (compressed.length > maxAttachmentBytes) {
    throw const FormatException('compressed photo too large');
  }
  return compressed;
}
