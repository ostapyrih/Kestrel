import 'dart:isolate';
import 'dart:typed_data';

import '../crypto/hashes.dart';
import '../msgpack/msgpack.dart';
import '../stamps.dart';

/// LXMF message stamps (LXMF/LXStamper.py on top of RNS/Stamps.py).
///
/// A stamp is a 32 byte value such that `SHA256(workblock || stamp)` is below
/// the target for the receiver's required cost. Since LXMF 1.3.2 the
/// workblock is the material itself (`WORKBLOCK_EXPAND_ROUNDS = 0`); stamps
/// made over the older expanded workblock (HKDF chunks of 256 bytes, 3000
/// rounds for messages, 1000 for propagation nodes) are still accepted.
/// LXMF 1.3.1 already accepts non-expanded stamps, so Kestrel only makes
/// those. Generation and validation run on a background isolate.
abstract final class LxmStamper {
  /// `WORKBLOCK_EXPAND_ROUNDS` (LXMF 1.3.2): stamps are made over the bare
  /// material.
  static const int workblockExpandRounds = 0;

  /// `WORKBLOCK_EXPAND_ROUNDS_LEGACY`: message stamps from LXMF < 1.3.2.
  static const int workblockExpandRoundsLegacy = 3000;

  /// `WORKBLOCK_EXPAND_ROUNDS_PN_LEGACY`: propagation stamps from LXMF
  /// < 1.3.2.
  static const int workblockExpandRoundsPnLegacy = 1000;
  static const int expandChunk = 256;
  static const int stampSize = 32;

  /// `stamp_workblock(material, expand_rounds)` (Stamps.py:_stamp_workblock).
  static Uint8List workblock(
    List<int> material, {
    int expandRounds = workblockExpandRounds,
  }) {
    if (expandRounds <= 0) return Uint8List.fromList(material);
    final out = BytesBuilder(copy: false);
    for (var n = 0; n < expandRounds; n++) {
      out.add(hkdf(
        length: expandChunk,
        deriveFrom: material,
        salt: sha256([...material, ...packb(n)]),
      ));
    }
    return out.toBytes();
  }

  /// Synchronous validity check: first the non-expanded workblock, then the
  /// legacy expanded one (LXMessage.validate_stamp). Returns the stamp value, or null if the stamp does not reach [cost].
  static double? validateSync(
    List<int> stamp,
    double cost,
    List<int> messageId,
  ) {
    if (Stamps.isValid(stamp, cost, messageId)) {
      return Stamps.value(messageId, stamp);
    }
    final wb = workblock(messageId, expandRounds: workblockExpandRoundsLegacy);
    if (Stamps.isValid(stamp, cost, wb)) return Stamps.value(wb, stamp);
    return null;
  }

  /// [validateSync] on a background isolate.
  static Future<double?> validate(
    List<int> stamp,
    double cost,
    List<int> messageId,
  ) {
    final s = Uint8List.fromList(stamp);
    final m = Uint8List.fromList(messageId);
    return Isolate.run(() => validateSync(s, cost, m));
  }

  /// Generates a stamp of at least [cost] for [messageId] synchronously.
  static ({Uint8List stamp, double value}) generateSync(
    List<int> messageId,
    double cost,
  ) {
    final wb = workblock(messageId);
    final s = Stamps.generate(wb, cost, size: stampSize)!;
    return (stamp: s, value: Stamps.value(wb, s));
  }

  /// [generateSync] on a background isolate (`LXStamper.generate_stamp`).
  static Future<({Uint8List stamp, double value})> generate(
    List<int> messageId,
    double cost,
  ) {
    final m = Uint8List.fromList(messageId);
    return Isolate.run(() => generateSync(m, cost));
  }

  /// Ticket stamp (LXMessage.get_stamp with an outbound ticket).
  static Uint8List ticketStamp(List<int> ticket, List<int> messageId) =>
      truncatedHash([...ticket, ...messageId]);

  /// Validity of a propagation-node stamp (`LXStamper.validate_pn_stamp`):
  /// transient id with the non-expanded workblock first, then the legacy
  /// 1000 rounds.
  static double? validatePnSync(
    List<int> stamp,
    double cost,
    List<int> transientId,
  ) {
    if (Stamps.isValid(stamp, cost, transientId)) {
      return Stamps.value(transientId, stamp);
    }
    final wb =
        workblock(transientId, expandRounds: workblockExpandRoundsPnLegacy);
    if (Stamps.isValid(stamp, cost, wb)) return Stamps.value(wb, stamp);
    return null;
  }

  /// Synchronous propagation stamp for [transientId] at [cost]
  /// (`LXMessage.get_propagation_stamp`).
  static ({Uint8List stamp, double value}) generatePnSync(
    List<int> transientId,
    double cost,
  ) {
    final wb = workblock(transientId);
    final s = Stamps.generate(wb, cost, size: stampSize)!;
    return (stamp: s, value: Stamps.value(wb, s));
  }

  /// [generatePnSync] on a background isolate.
  static Future<({Uint8List stamp, double value})> generatePn(
    List<int> transientId,
    double cost,
  ) {
    final m = Uint8List.fromList(transientId);
    return Isolate.run(() => generatePnSync(m, cost));
  }
}
