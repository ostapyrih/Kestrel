import 'dart:async';
import 'dart:convert';

import 'package:reticulum/reticulum.dart';

import '../node/node_service.dart';
import 'lora_model.dart';
import 'lora_transports.dart';

/// A peer or node whose announce came in over the radio (`Lora.dc.html`:
/// the map and the list under it). RSSI/SNR are those of the packet that
/// carried the announce, i.e. of the last radio hop.
class LoraHeard {
  const LoraHeard({
    required this.hash,
    required this.name,
    required this.hops,
    required this.at,
    this.rssi,
    this.snr,
  });

  /// Destination hash, hex.
  final String hash;

  /// Announced name, or null.
  final String? name;
  final int hops;
  final int? rssi;
  final double? snr;
  final DateTime at;
}

/// What the LoRa settings page shows.
class LoraView {
  const LoraView({
    required this.settings,
    this.status,
    this.starting = false,
    this.heard = const [],
  });

  final LoraSettings settings;

  /// Heard over the radio since the RNode connected, newest first.
  final List<LoraHeard> heard;

  /// Null while no interface exists (disabled / not configured).
  final RNodeStatus? status;
  final bool starting;

  InterfaceState get state => status?.state ?? InterfaceState.offline;
  bool get connected => state == InterfaceState.online;
}

/// What the settings page needs from the service (faked in widget tests).
abstract class LoraController {
  LoraView get view;
  Stream<LoraView> get changes;
  Set<LoraKind> get supportedKinds;
  Stream<List<LoraDevice>> scanBle();
  List<LoraDevice> listUsb();

  /// Persists and applies new settings.
  Future<void> update(LoraSettings next);
}

/// Owns the RNode interface: creates it from the stored settings, attaches
/// it to the node next to the TCP interface, reconfigures the radio live
/// when parameters change, reconnects automatically (the interface retries
/// every few seconds) and switches the radio off on disconnect/exit.
class LoraService implements LoraController {
  LoraService({
    required this.store,
    required this.node,
    required this.transports,
    this.announces,
  });

  final LoraStore store;
  final NodeService node;
  final LoraTransports transports;

  /// Every accepted announce (the node's Reticulum), read after the RNode
  /// was attached; the ones that came in over the RNode are kept.
  final Stream<AnnounceEvent> Function()? announces;

  /// At most this many heard destinations are kept.
  static const maxHeard = 40;
  final Map<String, LoraHeard> _heard = {};
  StreamSubscription<AnnounceEvent>? _annSub;

  LoraSettings _settings = const LoraSettings();
  RNodeInterface? _iface;
  StreamSubscription<RNodeStatus>? _sub;
  final _changes = StreamController<LoraView>.broadcast();
  Future<void> _tail = Future.value();
  bool _stopped = false;

  @override
  Set<LoraKind> get supportedKinds => transports.supported;
  @override
  Stream<List<LoraDevice>> scanBle() => transports.scanBle();
  @override
  List<LoraDevice> listUsb() => transports.listUsb();

  LoraSettings get settings => _settings;
  RNodeInterface? get iface => _iface;
  @override
  LoraView get view => LoraView(
    settings: _settings,
    status: _iface?.status,
    starting: _iface != null && !_iface!.online && _iface!.status.error == null,
    heard: _heardList(),
  );

  List<LoraHeard> _heardList() =>
      _heard.values.toList()..sort((a, b) => b.at.compareTo(a.at));

  static final _deliveryName = toHex(
    Destination.nameHashFor('lxmf', const ['delivery']),
  );
  static final _nomadName = toHex(
    Destination.nameHashFor('nomadnetwork', const ['node']),
  );

  void _onAnnounce(AnnounceEvent e) {
    final i = _iface;
    if (i == null || !identical(e.interface, i)) return;
    final nh = toHex(e.announce.nameHash);
    String? name;
    if (nh == _deliveryName) {
      name = LxmAnnounceData.parse(e.appData).displayName;
    } else if (nh == _nomadName && e.appData.isNotEmpty) {
      name = utf8.decode(e.appData, allowMalformed: true);
    } else {
      return; // propagation nodes, other apps
    }
    final st = i.status;
    final hash = toHex(e.destinationHash);
    _heard[hash] = LoraHeard(
      hash: hash,
      name: (name ?? '').trim().isEmpty ? null : name!.trim(),
      hops: e.hops,
      rssi: st.rssi,
      snr: st.snr,
      at: DateTime.now(),
    );
    if (_heard.length > maxHeard) {
      final oldest = _heardList().last;
      _heard.remove(oldest.hash);
    }
    _emit();
  }

  @override
  Stream<LoraView> get changes => _changes.stream;

  void _emit() {
    if (!_changes.isClosed) _changes.add(view);
  }

  /// Loads the stored settings and connects if the interface is enabled.
  Future<void> start() => _serial(() async {
    _settings = await store.load();
    await _apply(null);
  });

  /// Persists [next] and applies it: connects, disconnects, reconnects (other
  /// device) or reconfigures the radio in place (changed parameters).
  @override
  Future<void> update(LoraSettings next) => _serial(() async {
    final prev = _settings;
    _settings = next;
    await store.save(next);
    await _apply(prev);
  });

  Future<void> _serial(Future<void> Function() f) =>
      _tail = _tail.then((_) => f()).catchError((Object _) {});

  Future<void> _apply(LoraSettings? prev) async {
    if (_stopped) return;
    final s = _settings;
    final want =
        s.enabled &&
        s.hasDevice &&
        s.regulationsAcknowledged &&
        s.config.isValid;
    final sameDevice =
        prev != null &&
        prev.kind == s.kind &&
        prev.deviceId == s.deviceId &&
        prev.deviceName == s.deviceName;
    if (!want) {
      await _disconnect();
    } else if (_iface == null || !sameDevice) {
      await _disconnect();
      await _connect();
    } else if (prev.config != s.config) {
      await _iface!.reconfigure(s.config);
    }
    _emit();
  }

  Future<void> _connect() async {
    final s = _settings;
    final kind = s.kind!;
    final id = s.deviceId!;
    final name = s.deviceName ?? id;
    final i = RNodeInterface(
      label: name,
      opener: () => transports.open(kind, id, name),
      config: s.config,
      timing: transports.timing(kind),
    );
    _iface = i;
    _sub = i.statusChanges.listen((_) => _emit());
    await node.addInterface(i);
    if (identical(_iface, i)) {
      _annSub = announces?.call().listen(_onAnnounce);
    }
  }

  Future<void> _disconnect() async {
    final i = _iface;
    if (i == null) return;
    _iface = null;
    await _sub?.cancel();
    _sub = null;
    await _annSub?.cancel();
    _annSub = null;
    _heard.clear();
    await node.removeInterface(i);
    await i.stop(); // radio off, "leave", close the port
  }

  /// Switches the radio off (app exit).
  Future<void> stop() async {
    _stopped = true;
    await _tail;
    await _disconnect();
    await _changes.close();
  }
}
