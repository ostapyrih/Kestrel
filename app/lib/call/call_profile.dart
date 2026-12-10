import 'package:reticulum/reticulum.dart';

import 'lxst_opus.dart';

/// LXST profile for a call over [iface], given the profile the other side
/// asked for (null for our own call). On the internet Kestrel calls with
/// Opus 16k ([LxstProfile.qualityHigh]) and takes any Opus profile up to
/// [LxstProfile.qualityMax]; a fast radio gets Codec2 1600 and LoRa Codec2
/// 700C. It never goes above what the other side asked for, so two phones
/// settle on the lower one.
int chooseCallProfile(RnsInterface? iface, int? requested) {
  final bitrate = iface?.bitrate ?? 10000000;
  final slow = iface is RNodeInterface || bitrate < 30000;
  final radio = !slow && bitrate < 100000;
  final mine = slow
      ? LxstProfile.bandwidthUltraLow
      : radio
      ? LxstProfile.bandwidthVeryLow
      : LxstProfile.qualityHigh;
  if (requested == null || !LxstProfile.all.contains(requested)) return mine;
  final cap = slow || radio ? mine : LxstProfile.qualityMax;
  return callProfileRank(requested) <= callProfileRank(cap) ? requested : mine;
}

/// Orders profiles by the bandwidth they take: Codec2 by bit rate, then
/// Opus by its bit rate ceiling.
int callProfileRank(int profile) =>
    LxstProfile.codec2Rate(profile) ?? 100000 + opusSettings(profile)!.bitrate;
