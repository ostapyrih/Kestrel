import 'package:reticulum/reticulum.dart';

import '../storage/repo.dart';

/// How the RNode is attached.
enum LoraKind { ble, usb }

/// The highest TX power (dBm) the rules allow at [frequency] (Hz), used as
/// the default so the radio sends as far as it legally may. The RNode
/// firmware lowers it to what the board can do (SX1262 22 dBm, SX127x
/// 17 dBm, boards with a PA up to 28-30 dBm) and reports the value it uses.
///
/// EU short-range devices (ERC Rec. 70-03 Annex 1, also used in Ukraine):
/// 869.4-869.65 MHz 500 mW ERP (27 dBm), 869.7-870 MHz 5 mW (7 dBm, no
/// duty cycle limit), the rest of 863-870 MHz 25 mW
/// (14 dBm), 433.05-434.79 MHz 10 mW (10 dBm). 902-928 MHz: 30 dBm
/// (FCC 15.247 in the US, ISED RSS-247 in Canada; Brazil's ANATEL allows the
/// same in 902-907.5 and 915-928 MHz). FCC 15.247 gives non-hopping digital
/// modulation 30 dBm only from 500 kHz of bandwidth, which is why the
/// Americas presets use 500 kHz. Anything else: 14 dBm. ERP counts the antenna gain, so an
/// antenna above ~2 dBi needs a lower setting.
int legalMaxTxPower(int frequency) {
  if (frequency >= 869400000 && frequency <= 869650000) return 27;
  // 869.7-870 MHz: 5 mW ERP, no duty cycle limit (ERC Rec. 70-03 Annex 1)
  if (frequency >= 869700000 && frequency <= 870000000) return 7;
  if (frequency >= 863000000 && frequency <= 870000000) return 14;
  if (frequency >= 433050000 && frequency <= 434790000) return 10;
  if (frequency >= 902000000 && frequency <= 928000000) return 30;
  return 14;
}

/// A radio preset. Only presets with a documented source are listed; the
/// other entries are variations of the same frequency with a different
/// speed/range trade-off, labelled as such.
class LoraPreset {
  const LoraPreset(
    this.id,
    this.frequency,
    this.bandwidth,
    this.spreadingFactor,
    this.codingRate,
    this.txPower, {
    this.airtimeLimit = 0,
  });

  final String id;
  final int frequency;
  final int bandwidth;
  final int spreadingFactor;
  final int codingRate;
  final int txPower;

  /// Duty cycle in percent over one hour (0 = no limit), enforced by the
  /// RNode firmware (`airtime_limit_long`).
  final double airtimeLimit;

  /// EU 868 MHz g3 sub-band (869.4-869.65 MHz), where a 10 % duty cycle is
  /// allowed (the frequency of Meshtastic's EU_868 preset): 869.525 MHz,
  /// 125 kHz, SF8, CR 4/5, 10 % airtime. The default.
  static const eu869 = LoraPreset(
    'eu869',
    869525000,
    125000,
    8,
    5,
    27,
    airtimeLimit: 10,
  );

  /// Same sub-band, narrow channel used by many EU mesh nodes (MeshCore
  /// EU narrow): 869.618 MHz, 62.5 kHz, SF8, CR 4/5, 10 % airtime.
  static const eu869Narrow = LoraPreset(
    'eu869_narrow',
    869618000,
    62500,
    8,
    5,
    27,
    airtimeLimit: 10,
  );

  /// The example RNode interface of the Reticulum manual
  /// (https://reticulum.network/manual/interfaces.html): 867.2 MHz, 125 kHz,
  /// SF8, CR 4/5; that sub-band allows 14 dBm (the manual's example uses
  /// 7 dBm) and a 1 % duty cycle.
  static const reticulumEu = LoraPreset(
    'reticulum_eu',
    867200000,
    125000,
    8,
    5,
    14,
    airtimeLimit: 1,
  );

  /// Same channel as the default, faster and shorter range.
  static const faster = LoraPreset(
    'faster',
    869525000,
    125000,
    7,
    5,
    27,
    airtimeLimit: 10,
  );

  /// Same channel as the default, slower and longer range.
  static const longer = LoraPreset(
    'longer',
    869525000,
    125000,
    10,
    5,
    27,
    airtimeLimit: 10,
  );

  /// The Americas: 917.5 MHz, 500 kHz, SF10, CR 4/5, 30 dBm, no duty
  /// cycle. 500 kHz is the minimum bandwidth FCC 15.247 allows 30 dBm for
  /// without frequency hopping (Meshtastic's US default became LongTurbo,
  /// 500 kHz, in 2.8 for this reason); SF10 at 500 kHz reaches about as far
  /// as the EU default (SF8 at 125 kHz) and is a bit faster. 917.25-917.75
  /// MHz lies in 915-928 MHz, the band the US, Canada, Mexico, Brazil and
  /// most of Latin America share, between the LoRaWAN US915 uplink
  /// (902.3-914.9 MHz) and downlink (923.3-927.5 MHz) channels and away from
  /// the Meshtastic (906.875, 908.75 MHz) and MeshCore (910.525 MHz) US
  /// defaults.
  static const americas = LoraPreset('americas', 917500000, 500000, 10, 5, 30);

  /// Same channel as [americas], slower and longer range (SF12).
  static const americasLonger = LoraPreset(
    'americas_longer',
    917500000,
    500000,
    12,
    5,
    30,
  );

  /// The channel US Reticulum communities use (Reticulum wiki, "Popular
  /// RNode Settings": Portsmouth NH, Olympia WA, Chicago IL): 914.875 MHz,
  /// 125 kHz, SF8, CR 4/5. Not inside Brazil's bands. Whether 125 kHz
  /// without hopping may use 30 dBm under FCC 15.247 is disputed.
  static const usReticulum = LoraPreset(
    'us_reticulum',
    914875000,
    125000,
    8,
    5,
    30,
  );

  /// Voice calls in the EU. A call sends a Codec2 700C frame every 400 ms
  /// each way (about 115 bytes on air), far more than the 10 % duty cycle of
  /// the 869.4-869.65 MHz sub-band allows. 869.7-870 MHz has no duty cycle
  /// limit at 5 mW ERP (7 dBm), and a 250 kHz channel at 869.85 MHz fits
  /// inside it: 869.85 MHz, 250 kHz, SF7, CR 4/5 (about 11 kbit/s, ~100 ms
  /// per frame, so both directions use about half of the air). Short range:
  /// a few kilometres line of sight. All radios of a call need this preset.
  static const euCalls = LoraPreset('eu_calls', 869850000, 250000, 7, 5, 7);

  /// Voice calls in the Americas: 920.0 MHz, 500 kHz, SF7, CR 4/5 (about
  /// 22 kbit/s, ~50 ms per frame), 30 dBm, no duty cycle limit (FCC 15.247
  /// digital modulation needs at least 500 kHz). 919.75-920.25 MHz stays
  /// inside 915-928 MHz, which Brazil also allows, and clear of LoRaWAN
  /// US915 downlinks (923.3 MHz and up).
  static const usCalls = LoraPreset('us_calls', 920000000, 500000, 7, 5, 30);

  static const all = [
    eu869,
    eu869Narrow,
    reticulumEu,
    faster,
    longer,
    americas,
    americasLonger,
    usReticulum,
    euCalls,
    usCalls,
  ];
  static const custom = 'custom';

  RNodeConfig toConfig() => RNodeConfig(
    frequency: frequency,
    bandwidth: bandwidth,
    txPower: txPower,
    spreadingFactor: spreadingFactor,
    codingRate: codingRate,
    longAirtimeLimit: airtimeLimit > 0 ? airtimeLimit : null,
  );
}

/// Every setting of the LoRa interface, persisted in the settings table.
class LoraSettings {
  const LoraSettings({
    this.enabled = false,
    this.kind,
    this.deviceId,
    this.deviceName,
    this.frequency = 869525000,
    this.bandwidth = 125000,
    this.spreadingFactor = 8,
    this.codingRate = 5,
    this.txPower = 27,
    this.airtimeLimit = 10,
    this.flowControl = false,
    this.regulationsAcknowledged = false,
  });

  final bool enabled;
  final LoraKind? kind;

  /// BLE remote id or serial port name.
  final String? deviceId;
  final String? deviceName;
  final int frequency;
  final int bandwidth;
  final int spreadingFactor;
  final int codingRate;
  final int txPower;

  /// Duty cycle, % of airtime per hour (0 = no limit).
  final double airtimeLimit;
  final bool flowControl;

  /// The user confirmed the local-regulations notice (shown before the radio
  /// is switched on for the first time).
  final bool regulationsAcknowledged;

  bool get hasDevice => kind != null && (deviceId ?? '').isNotEmpty;

  RNodeConfig get config => RNodeConfig(
    frequency: frequency,
    bandwidth: bandwidth,
    txPower: txPower,
    spreadingFactor: spreadingFactor,
    codingRate: codingRate,
    flowControl: flowControl,
    longAirtimeLimit: airtimeLimit > 0 ? airtimeLimit : null,
  );

  /// Id of the preset these parameters equal, or [LoraPreset.custom].
  String get presetId {
    for (final p in LoraPreset.all) {
      if (p.frequency == frequency &&
          p.bandwidth == bandwidth &&
          p.spreadingFactor == spreadingFactor &&
          p.codingRate == codingRate &&
          p.txPower == txPower &&
          p.airtimeLimit == airtimeLimit) {
        return p.id;
      }
    }
    return LoraPreset.custom;
  }

  /// Invalid field names (`frequency`, `bandwidth`, `txPower`,
  /// `spreadingFactor`, `codingRate`).
  List<String> validate() => config.validate();

  LoraSettings copyWith({
    bool? enabled,
    LoraKind? kind,
    String? deviceId,
    String? deviceName,
    int? frequency,
    int? bandwidth,
    int? spreadingFactor,
    int? codingRate,
    int? txPower,
    double? airtimeLimit,
    bool? flowControl,
    bool? regulationsAcknowledged,
    bool clearDevice = false,
  }) => LoraSettings(
    enabled: enabled ?? this.enabled,
    kind: clearDevice ? null : (kind ?? this.kind),
    deviceId: clearDevice ? null : (deviceId ?? this.deviceId),
    deviceName: clearDevice ? null : (deviceName ?? this.deviceName),
    frequency: frequency ?? this.frequency,
    bandwidth: bandwidth ?? this.bandwidth,
    spreadingFactor: spreadingFactor ?? this.spreadingFactor,
    codingRate: codingRate ?? this.codingRate,
    txPower: txPower ?? this.txPower,
    airtimeLimit: airtimeLimit ?? this.airtimeLimit,
    flowControl: flowControl ?? this.flowControl,
    regulationsAcknowledged:
        regulationsAcknowledged ?? this.regulationsAcknowledged,
  );

  LoraSettings withPreset(LoraPreset p) => copyWith(
    frequency: p.frequency,
    bandwidth: p.bandwidth,
    spreadingFactor: p.spreadingFactor,
    codingRate: p.codingRate,
    txPower: p.txPower,
    airtimeLimit: p.airtimeLimit,
  );
}

/// Keys of the LoRa settings in the settings table.
abstract final class LoraKeys {
  static const enabled = 'lora_enabled';
  static const kind = 'lora_kind';
  static const deviceId = 'lora_device_id';
  static const deviceName = 'lora_device_name';
  static const frequency = 'lora_frequency';
  static const bandwidth = 'lora_bandwidth';
  static const spreadingFactor = 'lora_sf';
  static const codingRate = 'lora_cr';
  static const txPower = 'lora_txpower';
  static const airtimeLimit = 'lora_airtime_limit';
  static const flowControl = 'lora_flow_control';
  static const regulations = 'lora_regulations_ack';

  /// Set once the settings were saved with the legal-max power defaults;
  /// before that a stored 7 dBm is the old default, not the user's choice.
  static const txPowerMax = 'lora_txpower_max';
}

class LoraStore {
  LoraStore(this.repo);
  final Repo repo;

  Future<LoraSettings> load() async {
    const d = LoraSettings();
    Future<int> i(String k, int def) async =>
        int.tryParse(await repo.getSetting(k) ?? '') ?? def;
    final kind = await repo.getSetting(LoraKeys.kind);
    final frequency = await i(LoraKeys.frequency, d.frequency);
    var txPower = await i(LoraKeys.txPower, legalMaxTxPower(frequency));
    if (txPower == 7 && await repo.getSetting(LoraKeys.txPowerMax) != '1') {
      txPower = legalMaxTxPower(frequency); // the old 7 dBm default
    }
    return LoraSettings(
      enabled: await repo.getSetting(LoraKeys.enabled) == '1',
      kind: kind == 'ble'
          ? LoraKind.ble
          : kind == 'usb'
          ? LoraKind.usb
          : null,
      deviceId: await repo.getSetting(LoraKeys.deviceId),
      deviceName: await repo.getSetting(LoraKeys.deviceName),
      frequency: frequency,
      bandwidth: await i(LoraKeys.bandwidth, d.bandwidth),
      spreadingFactor: await i(LoraKeys.spreadingFactor, d.spreadingFactor),
      codingRate: await i(LoraKeys.codingRate, d.codingRate),
      txPower: txPower,
      airtimeLimit:
          double.tryParse(await repo.getSetting(LoraKeys.airtimeLimit) ?? '') ??
          d.airtimeLimit,
      flowControl: await repo.getSetting(LoraKeys.flowControl) == '1',
      regulationsAcknowledged:
          await repo.getSetting(LoraKeys.regulations) == '1',
    );
  }

  Future<void> save(LoraSettings s) async {
    Future<void> w(String k, String v) => repo.setSetting(k, v);
    await w(LoraKeys.enabled, s.enabled ? '1' : '0');
    await w(LoraKeys.kind, s.kind?.name ?? '');
    await w(LoraKeys.deviceId, s.deviceId ?? '');
    await w(LoraKeys.deviceName, s.deviceName ?? '');
    await w(LoraKeys.frequency, '${s.frequency}');
    await w(LoraKeys.bandwidth, '${s.bandwidth}');
    await w(LoraKeys.spreadingFactor, '${s.spreadingFactor}');
    await w(LoraKeys.codingRate, '${s.codingRate}');
    await w(LoraKeys.txPower, '${s.txPower}');
    await w(LoraKeys.airtimeLimit, '${s.airtimeLimit}');
    await w(LoraKeys.flowControl, s.flowControl ? '1' : '0');
    await w(LoraKeys.regulations, s.regulationsAcknowledged ? '1' : '0');
    await w(LoraKeys.txPowerMax, '1');
  }
}

/// A BLE or USB device found by a scan.
class LoraDevice {
  const LoraDevice(this.kind, this.id, this.name, {this.detail});
  final LoraKind kind;
  final String id;
  final String name;
  final String? detail;
}
