import 'package:reticulum/reticulum.dart';

/// LXST profile for a call over [iface], given the profile the other side
/// asked for (null for our own call). Kestrel speaks Codec2: 3200 on fast
/// links, 1600 on a fast radio, 700C on LoRa; it never goes above what the
/// other side asked for, so two phones settle on the lower one.
int chooseCallProfile(RnsInterface? iface, int? requested) {
  final bitrate = iface?.bitrate ?? 10000000;
  final mine = iface is RNodeInterface || bitrate < 30000
      ? LxstProfile.bandwidthUltraLow
      : bitrate < 100000
      ? LxstProfile.bandwidthVeryLow
      : LxstProfile.bandwidthLow;
  final asked = requested == null ? null : LxstProfile.codec2Rate(requested);
  if (asked == null) return mine;
  return asked < LxstProfile.codec2Rate(mine)! ? requested! : mine;
}
