import 'dart:typed_data';

import 'package:reticulum/reticulum.dart';

import '../storage/message_attachment.dart';

/// A position to share: degrees, metres, m/s.
class GeoFix {
  const GeoFix({
    required this.lat,
    required this.lon,
    this.accuracy = 0,
    this.altitude = 0,
    this.speed = 0,
    this.bearing = 0,
    required this.at,
  });

  final double lat;
  final double lon;
  final double accuracy;
  final double altitude;
  final double speed;
  final double bearing;

  /// When the position was taken.
  final DateTime at;

  bool get valid =>
      lat.isFinite &&
      lon.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lon >= -180 &&
      lon <= 180;

  /// `50.4501, 30.5234`.
  String get coords => '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';

  /// The place on OpenStreetMap (any browser, no app needed).
  Uri get mapUri =>
      Uri.https('www.openstreetmap.org', '/', {
        'mlat': lat.toStringAsFixed(6),
        'mlon': lon.toStringAsFixed(6),
      }).replace(
        fragment: 'map=16/${lat.toStringAsFixed(6)}/${lon.toStringAsFixed(6)}',
      );

  @override
  bool operator ==(Object other) =>
      other is GeoFix &&
      other.lat == lat &&
      other.lon == lon &&
      other.accuracy == accuracy &&
      other.at == at;

  @override
  int get hashCode => Object.hash(lat, lon, accuracy, at);
}

// Sideband's telemetry (sideband/sense.py): LXMF field 0x02 holds a msgpack
// map of sensor id to packed reading. Time is a unix timestamp; Location is
// [lat, lon, alt, speed, bearing, accuracy] as big-endian integers (scaled
// by 1e6, 1e6, 1e2, 1e2, 1e2, 1e2) and the unix time of the reading.
const _sidTime = 0x01;
const _sidLocation = 0x02;

/// The attachment file name of a location (local only: on the wire it is
/// the telemetry field, not a file).
const locationAttachmentName = 'location.telemetry';

Uint8List _i32(num v) => (ByteData(
  4,
)..setInt32(0, v.round().clamp(-0x80000000, 0x7fffffff))).buffer.asUint8List();

Uint8List _u32(num v) => (ByteData(
  4,
)..setUint32(0, v.round().clamp(0, 0xffffffff))).buffer.asUint8List();

Uint8List _u16(num v) => (ByteData(
  2,
)..setUint16(0, v.round().clamp(0, 0xffff))).buffer.asUint8List();

int _unix(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// The packed telemetry (the value of LXMF field 0x02) of [fix].
Uint8List encodeTelemetry(GeoFix fix, {DateTime? now}) => packb({
  _sidTime: _unix(now ?? DateTime.now()),
  _sidLocation: [
    _i32(fix.lat * 1e6),
    _i32(fix.lon * 1e6),
    _i32(fix.altitude * 1e2),
    _u32(fix.speed * 1e2),
    _i32(fix.bearing * 1e2),
    _u16(fix.accuracy * 1e2),
    _unix(fix.at),
  ],
});

/// The location in packed telemetry, or null without one.
GeoFix? decodeTelemetry(Uint8List packed) {
  if (packed.length > 4096) return null;
  final Object? map;
  try {
    map = unpackb(packed);
  } on Object {
    return null;
  }
  if (map is! Map) return null;
  final loc = map[_sidLocation];
  if (loc is! List || loc.length < 6) return null;
  int? be(Object? v, int size, {bool signed = true}) {
    if (v is! Uint8List || v.length != size) return null;
    final d = ByteData.sublistView(v);
    return switch (size) {
      4 => signed ? d.getInt32(0) : d.getUint32(0),
      2 => d.getUint16(0),
      _ => null,
    };
  }

  final lat = be(loc[0], 4);
  final lon = be(loc[1], 4);
  if (lat == null || lon == null) return null;
  final time = map[_sidTime];
  final updated = loc.length > 6 && loc[6] is int ? loc[6] as int : null;
  final at = updated ?? (time is int ? time : null);
  final fix = GeoFix(
    lat: lat / 1e6,
    lon: lon / 1e6,
    altitude: (be(loc[2], 4) ?? 0) / 1e2,
    speed: (be(loc[3], 4, signed: false) ?? 0) / 1e2,
    bearing: (be(loc[4], 4) ?? 0) / 1e2,
    accuracy: (be(loc[5], 2) ?? 0) / 1e2,
    at: DateTime.fromMillisecondsSinceEpoch((at ?? 0) * 1000),
  );
  return fix.valid ? fix : null;
}

/// [fix] as a message attachment (kept like a file, sent as telemetry).
MessageAttachment encodeLocationAttachment(GeoFix fix, {DateTime? now}) =>
    MessageAttachment(
      name: locationAttachmentName,
      kind: AttachmentKind.location,
      bytes: encodeTelemetry(fix, now: now),
    );

/// The location of an attachment, or null.
GeoFix? readLocationAttachment(MessageAttachment file) =>
    file.kind == AttachmentKind.location ? decodeTelemetry(file.bytes) : null;

/// The longest live sharing (8 h): updates merge into a location bubble
/// at most this old.
const liveLocationWindow = Duration(hours: 8);

/// The text of a message that carries only [file] (clients that show no
/// attachments read it): `📎 name`, or the coordinates of a location.
String attachmentFallbackText(MessageAttachment file) {
  final fix = readLocationAttachment(file);
  return fix != null ? locationFallbackText(fix) : '📎 ${file.name}';
}

/// What clients without telemetry support show: the coordinates and a
/// map link. Kestrel hides it under the location card.
String locationFallbackText(GeoFix fix) => '📍 ${fix.coords}\n${fix.mapUri}';
