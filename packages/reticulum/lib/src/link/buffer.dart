import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'channel.dart';

/// Binary stream data over a [Channel] (Buffer.py `StreamDataMessage`,
/// system message type `0xff00`).
///
/// Header (u16): `eof(1) | compressed(1) | stream_id(14)`, followed by the
/// data (bz2-compressed when flagged).
class StreamDataMessage implements ChannelMessage {
  StreamDataMessage({
    this.streamId = 0,
    Uint8List? data,
    this.eof = false,
    this.compressed = false,
  }) : data = data ?? Uint8List(0) {
    if (streamId < 0 || streamId > streamIdMax) {
      throw ArgumentError('stream_id must be 0-$streamIdMax');
    }
  }

  static const int type = 0xff00;
  static const int streamIdMax = 0x3fff;
  static const int headerLength = 2;

  /// Largest decompressed chunk accepted (RawChannelWriter.MAX_CHUNK_LEN).
  static const int maxChunkLength = 16 * 1024;

  int streamId;
  Uint8List data;
  bool eof;
  bool compressed;

  @override
  int get msgType => type;

  @override
  Uint8List pack() {
    final h =
        (streamId & 0x3fff) | (eof ? 0x8000 : 0) | (compressed ? 0x4000 : 0);
    return (BytesBuilder(copy: false)
          ..add([(h >> 8) & 0xFF, h & 0xFF])
          ..add(data))
        .toBytes();
  }

  @override
  void unpack(Uint8List raw) {
    final h = (raw[0] << 8) | raw[1];
    eof = h & 0x8000 != 0;
    compressed = h & 0x4000 != 0;
    streamId = h & 0x3fff;
    data = Uint8List.fromList(raw.sublist(2));
    if (compressed) {
      data = Uint8List.fromList(
        BZip2Decoder().decodeBytes(
          data,
          verify: true,
          throwOnError: true,
          maxOutputSize: maxChunkLength + 1,
        ),
      );
      if (data.length > maxChunkLength) {
        throw StateError(
          'Decompressed buffer chunk exceeds maximum legitimate size',
        );
      }
    }
  }
}

/// Receives one stream of a [Channel] (Buffer.py `RawChannelReader`).
class ChannelReader {
  ChannelReader(this.streamId, this.channel) {
    channel.registerMessageType(
      StreamDataMessage.type,
      StreamDataMessage.new,
      isSystemType: true,
    );
    channel.addMessageHandler(_handle);
  }

  final int streamId;
  final Channel channel;
  final BytesBuilder _buf = BytesBuilder();
  final _ready = StreamController<int>.broadcast();
  bool _eof = false;

  /// The sender closed the stream (no more data after what is buffered).
  bool get eof => _eof;

  /// Bytes waiting to be [read].
  int get available => _buf.length;

  /// Fires with [available] whenever data (or EOF) arrives.
  Stream<int> get onReady => _ready.stream;

  bool _handle(ChannelMessage m) {
    if (m is! StreamDataMessage || m.streamId != streamId) return false;
    if (m.data.isNotEmpty) _buf.add(m.data);
    if (m.eof) _eof = true;
    _ready.add(_buf.length);
    return true;
  }

  /// Takes up to [max] buffered bytes (all when null). Returns an empty list
  /// when nothing is buffered.
  Uint8List read([int? max]) {
    final all = _buf.takeBytes();
    if (max == null || max >= all.length) return all;
    _buf.add(Uint8List.sublistView(all, max));
    return Uint8List.fromList(all.sublist(0, max));
  }

  /// Reads until EOF and returns everything (completes at EOF, or with what
  /// arrived when the channel closes).
  Future<Uint8List> readAll() async {
    final out = BytesBuilder(copy: false);
    while (true) {
      out.add(read());
      if (_eof || channel.isClosed) {
        out.add(read());
        return out.toBytes();
      }
      await onReady.first.timeout(
        const Duration(seconds: 1),
        onTimeout: () => 0,
      );
    }
  }

  void close() {
    channel.removeMessageHandler(_handle);
    unawaited(_ready.close());
  }
}

/// Sends one stream over a [Channel] (Buffer.py `RawChannelWriter`).
class ChannelWriter {
  ChannelWriter(this.streamId, this.channel)
      : _mdu = channel.mdu - StreamDataMessage.headerLength {
    if (streamId < 0 || streamId > StreamDataMessage.streamIdMax) {
      throw ArgumentError(
          'stream_id must be 0-${StreamDataMessage.streamIdMax}');
    }
  }

  static const int compressionTries = 4;

  final int streamId;
  final Channel channel;
  final int _mdu;
  bool _eof = false;

  /// Sends one chunk of [b] as one message (RawChannelWriter.write): bz2
  /// when that makes it smaller and fit, else the first MDU bytes. Returns
  /// how many bytes of [b] were consumed; 0 when the channel window is full.
  Future<int> writeChunk(List<int> b) async {
    var bytes = b is Uint8List ? b : Uint8List.fromList(b);
    var chunkLen = bytes.length;
    if (chunkLen > StreamDataMessage.maxChunkLength) {
      chunkLen = StreamDataMessage.maxChunkLength;
      bytes = Uint8List.sublistView(bytes, 0, chunkLen);
    }
    var tryN = 1;
    var ok = false;
    Uint8List? compressed;
    var segLen = 0;
    while (chunkLen > 32 && tryN < compressionTries) {
      segLen = chunkLen ~/ tryN;
      compressed = Uint8List.fromList(
        BZip2Encoder().encodeBytes(Uint8List.sublistView(bytes, 0, segLen)),
      );
      if (compressed.length < _mdu && compressed.length < segLen) {
        ok = true;
        break;
      }
      tryN += 1;
    }
    final Uint8List chunk;
    final int processed;
    if (ok) {
      chunk = compressed!;
      processed = segLen;
    } else {
      chunk = Uint8List.fromList(
        bytes.sublist(0, min(_mdu, bytes.length)),
      );
      processed = chunk.length;
    }
    try {
      await channel.send(
        StreamDataMessage(
          streamId: streamId,
          data: chunk,
          eof: _eof,
          compressed: ok,
        ),
      );
      return processed;
    } on ChannelException catch (e) {
      if (e.type != ChannelError.linkNotReady) rethrow;
      return 0;
    }
  }

  /// Sends all of [data], waiting for the channel window as needed. Throws
  /// [StateError] if the channel closes or stays blocked for [timeout].
  Future<void> write(
    List<int> data, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    var rest = data is Uint8List ? data : Uint8List.fromList(data);
    while (rest.isNotEmpty) {
      if (channel.isClosed) throw StateError('channel closed');
      final n = await writeChunk(rest);
      if (n == 0) {
        if (!await channel.whenReady(timeout: timeout)) {
          throw StateError('channel not ready');
        }
        continue;
      }
      rest = Uint8List.sublistView(rest, n);
    }
  }

  /// Signals EOF to the reader (RawChannelWriter.close).
  Future<void> close({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    _eof = true;
    while (!channel.isClosed) {
      if (!await channel.whenReady(timeout: timeout)) return;
      try {
        await channel.send(StreamDataMessage(streamId: streamId, eof: true));
        return;
      } on ChannelException catch (e) {
        if (e.type != ChannelError.linkNotReady) rethrow;
      }
    }
  }
}

/// A reader for one stream id and a writer for another on one channel
/// (Buffer.create_bidirectional_buffer).
class ChannelBuffer {
  ChannelBuffer(Channel channel,
      {required int receiveStreamId, required int sendStreamId})
      : reader = ChannelReader(receiveStreamId, channel),
        writer = ChannelWriter(sendStreamId, channel);

  final ChannelReader reader;
  final ChannelWriter writer;

  Future<void> close() async {
    await writer.close();
    reader.close();
  }
}
