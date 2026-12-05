import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/lora/ios_keep_alive.dart';
import 'package:kestrel/lora/lora_model.dart';
import 'package:reticulum/reticulum.dart';

import 'lora_test.dart' show FakeLora;

void main() {
  test('on while the RNode is connected, off after a grace or when LoRa is '
      'switched off', () {
    fakeAsync((async) {
      final lora = FakeLora(settings: const LoraSettings(enabled: true));
      final calls = <bool>[];
      LoraKeepAlive(
        lora: lora,
        set: (on) async => calls.add(on),
        grace: const Duration(minutes: 2),
      ).start();
      async.flushMicrotasks();
      expect(calls, isEmpty, reason: 'not connected yet');

      lora.setStatus(const RNodeStatus(state: InterfaceState.online));
      async.flushMicrotasks();
      expect(calls, [true]);

      // a short Bluetooth drop does not flap it
      lora.setStatus(const RNodeStatus());
      async.elapse(const Duration(seconds: 30));
      lora.setStatus(const RNodeStatus(state: InterfaceState.online));
      async.elapse(const Duration(minutes: 5));
      expect(calls, [true]);

      // gone for longer than the grace
      lora.setStatus(const RNodeStatus());
      async.elapse(const Duration(minutes: 2, seconds: 1));
      expect(calls, [true, false]);

      // back, then LoRa switched off: off at once
      lora.setStatus(const RNodeStatus(state: InterfaceState.online));
      async.flushMicrotasks();
      lora.update(const LoraSettings());
      async.flushMicrotasks();
      expect(calls, [true, false, true, false]);
    });
  });
}
