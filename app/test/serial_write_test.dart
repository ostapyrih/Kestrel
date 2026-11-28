import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kestrel/lora/serial_write.dart';

void main() {
  test('completes a serial write across partial writes', () async {
    final bytes = Uint8List.fromList([1, 2, 3, 4, 5]);
    final written = <int>[];
    var calls = 0;

    await writeSerialBytes(bytes, (remaining) {
      calls++;
      final count = remaining.length < 2 ? remaining.length : 2;
      written.addAll(remaining.take(count));
      return count;
    }, 'COM3');

    expect(written, bytes);
    expect(calls, greaterThan(1));
  });

  test(
    'waits for the serial port when a nonblocking write makes no progress',
    () async {
      final bytes = Uint8List.fromList([1, 2]);
      var calls = 0;

      await writeSerialBytes(bytes, (remaining) {
        calls++;
        return calls == 1 ? 0 : remaining.length;
      }, 'COM3');

      expect(calls, 2);
    },
  );

  test('times out when the serial port never accepts bytes', () async {
    await expectLater(
      writeSerialBytes(
        Uint8List.fromList([1]),
        (_) => 0,
        'COM3',
        timeout: const Duration(milliseconds: 5),
        pollInterval: const Duration(milliseconds: 1),
      ),
      throwsA(isA<TimeoutException>()),
    );
  });
}
