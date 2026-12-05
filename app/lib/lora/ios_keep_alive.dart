import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'lora_service.dart';

/// iOS: keeps Kestrel running in the background while an RNode is connected
/// (`KeepAlivePlugin` in AppDelegate.swift: coarse background location with
/// the blue indicator, like Meshtastic). Off again [grace] after the radio
/// went away, so a short Bluetooth drop does not flap it; off at once when
/// LoRa is switched off.
class LoraKeepAlive {
  LoraKeepAlive({
    required this.lora,
    Future<void> Function(bool on)? set,
    this.grace = const Duration(minutes: 2),
  }) : _set = set ?? _platformSet;

  final LoraController lora;
  final Duration grace;
  final Future<void> Function(bool on) _set;

  static const _channel = MethodChannel('com.ostapyrih.kestrel/keepalive');

  static Future<void> _platformSet(bool on) async {
    try {
      await _channel.invokeMethod<Object?>(on ? 'start' : 'stop');
    } on Object {
      // not on iOS, or the plugin is missing: nothing to keep alive
    }
  }

  StreamSubscription<LoraView>? _sub;
  Timer? _off;
  bool _on = false;

  /// Only on iOS; elsewhere the platform keeps the app alive (Android
  /// foreground service, desktops).
  static bool get supported => Platform.isIOS;

  void start() {
    _sub = lora.changes.listen(_onView);
    _onView(lora.view);
  }

  void _onView(LoraView v) {
    final enabled = v.settings.enabled;
    final connected = v.connected;
    if (enabled && connected) {
      _off?.cancel();
      _off = null;
      _turn(true);
    } else if (!enabled) {
      _off?.cancel();
      _off = null;
      _turn(false);
    } else if (_on) {
      _off ??= Timer(grace, () {
        _off = null;
        _turn(false);
      });
    }
  }

  void _turn(bool on) {
    if (on == _on) return;
    _on = on;
    unawaited(_set(on));
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _off?.cancel();
    _turn(false);
  }
}
