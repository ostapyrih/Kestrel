import 'dart:async';
import 'dart:typed_data';

typedef SerialWriteFunction = int Function(Uint8List bytes);

Future<void> writeSerialBytes(
  Uint8List bytes,
  SerialWriteFunction write,
  String portName, {
  Duration timeout = const Duration(seconds: 2),
  Duration pollInterval = const Duration(milliseconds: 1),
}) async {
  final elapsed = Stopwatch()..start();
  var offset = 0;
  while (offset < bytes.length) {
    final remaining = Uint8List.sublistView(bytes, offset);
    final written = write(remaining);
    if (written < 0 || written > remaining.length) {
      throw StateError('invalid serial write result on $portName: $written');
    }
    if (written == 0) {
      if (elapsed.elapsed >= timeout) {
        throw TimeoutException(
          'serial write timed out to $portName after $offset of '
          '${bytes.length} bytes',
          timeout,
        );
      }
      await Future<void>.delayed(pollInterval);
      continue;
    }
    offset += written;
  }
}
