import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../framing/hdlc.dart';
import 'interface.dart';

/// Opens a socket; injectable for tests.
typedef SocketConnector = Future<Socket> Function(
  String host,
  int port,
  Duration timeout,
);

/// Reticulum `TCPClientInterface` (RNS/Interfaces/TCPInterface.py): HDLC
/// framed packets over a TCP connection, with automatic reconnect.
///
/// Parameters mirror the reference: `HW_MTU = 262144`, `BITRATE_GUESS =
/// 10 Mbit/s`, `AUTOCONFIGURE_MTU`, connect timeout 5 s, reconnect wait 5 s
/// (here with optional exponential backoff up to [maxReconnectDelay]).
/// Does not implement IFAC or KISS framing (`kiss_framing`).
///
/// A dead connection is detected like the reference does: TCP keepalive
/// probes after 5 s of silence, every 2 s, 12 of them (plus
/// `TCP_USER_TIMEOUT` on Linux/Android). On top of that writes are watched:
/// a socket whose send buffer stops draining (a half-open connection after
/// sleep, Doze or a network change) is dropped after [writeStallTimeout] or
/// once [maxQueuedBytes] wait to be written, instead of buffering forever
/// while the interface still reports online.
class TcpClientInterface implements RnsInterface {
  TcpClientInterface({
    required this.host,
    required this.port,
    this.connectTimeout = const Duration(seconds: 5),
    this.reconnectDelay = const Duration(seconds: 5),
    Duration? maxReconnectDelay,
    this.maxReconnectTries,
    this.hwMtu = Hdlc.defaultHwMtu,
    this.writeStallTimeout = const Duration(seconds: 30),
    this.maxQueuedBytes = 4 * 1024 * 1024,
    SocketConnector? connector,
  })  : maxReconnectDelay = maxReconnectDelay ?? reconnectDelay,
        _connector = connector ?? _defaultConnector;

  final String host;
  final int port;
  final Duration connectTimeout;
  final Duration reconnectDelay;
  final Duration maxReconnectDelay;
  final int? maxReconnectTries;

  /// A flush that has not completed after this long marks the link dead.
  final Duration writeStallTimeout;

  /// More than this many bytes waiting to be written marks the link dead.
  final int maxQueuedBytes;
  final SocketConnector _connector;

  @override
  final int hwMtu;
  @override
  bool get autoconfigureMtu => true;
  @override
  int get bitrate => 10 * 1000 * 1000;
  @override
  String get name => 'TCPInterface[$host:$port]';

  final _state = StreamController<InterfaceState>.broadcast();
  final _rx = StreamController<Uint8List>.broadcast();
  InterfaceState _current = InterfaceState.offline;
  Socket? _socket;
  HdlcDecoder _decoder = HdlcDecoder();
  bool _stopped = false;
  Timer? _retryTimer;
  int _attempts = 0;

  // frames waiting while a flush is in progress (adding to an IOSink during
  // a flush throws), and the bytes not yet confirmed as handed to the OS
  final _outQueue = <Uint8List>[];
  int _outBytes = 0;
  bool _flushing = false;
  Timer? _stallTimer;

  @override
  InterfaceState get state => _current;
  @override
  bool get online => _current == InterfaceState.online;
  @override
  Stream<InterfaceState> get stateChanges => _state.stream;
  @override
  Stream<Uint8List> get received => _rx.stream;

  static Future<Socket> _defaultConnector(
    String host,
    int port,
    Duration timeout,
  ) =>
      Socket.connect(host, port, timeout: timeout);

  void _set(InterfaceState s) {
    if (_current == s) return;
    _current = s;
    if (!_state.isClosed) _state.add(s);
  }

  @override
  Future<void> start() async {
    _stopped = false;
    unawaited(_connect());
  }

  Future<void> _connect() async {
    if (_stopped) return;
    _set(InterfaceState.connecting);
    try {
      final s = await _connector(host, port, connectTimeout);
      if (_stopped) {
        s.destroy();
        return;
      }
      s.setOption(SocketOption.tcpNoDelay, true);
      _enableKeepalive(s);
      _socket = s;
      _resetWriter();
      _decoder = HdlcDecoder(hwMtu: hwMtu);
      _attempts = 0;
      _set(InterfaceState.online);
      s.listen(
        (chunk) {
          for (final f in _decoder.feed(chunk)) {
            if (!_rx.isClosed) _rx.add(f);
          }
        },
        onError: (Object _) => _lost(s),
        onDone: () => _lost(s),
        cancelOnError: true,
      );
    } on Object {
      _set(InterfaceState.offline);
      _scheduleRetry();
    }
  }

  void _lost(Socket s) {
    if (!identical(_socket, s)) return;
    _socket = null;
    _resetWriter();
    s.destroy();
    _set(InterfaceState.offline);
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (_stopped) return;
    _attempts++;
    final max = maxReconnectTries;
    if (max != null && _attempts > max) return;
    final factor = pow(2, min(_attempts - 1, 10)).toInt();
    var d = reconnectDelay * factor;
    if (d > maxReconnectDelay) d = maxReconnectDelay;
    _retryTimer?.cancel();
    _retryTimer = Timer(d, _connect);
  }

  @override
  Future<bool> send(Uint8List raw) async {
    final s = _socket;
    if (s == null || !online) return false;
    final frame = Hdlc.frame(raw);
    if (_outBytes + frame.length > maxQueuedBytes) {
      // the peer stopped reading: the connection is as good as dead
      _lost(s);
      return false;
    }
    _outQueue.add(frame);
    _outBytes += frame.length;
    _pump(s);
    return true;
  }

  /// Hands queued frames to the socket and flushes them; one flush at a time.
  void _pump(Socket s) {
    if (_flushing || _outQueue.isEmpty || !identical(_socket, s)) return;
    final batch = List<Uint8List>.of(_outQueue);
    _outQueue.clear();
    var size = 0;
    try {
      for (final f in batch) {
        s.add(f);
        size += f.length;
      }
    } on Object {
      _lost(s);
      return;
    }
    _flushing = true;
    _stallTimer?.cancel();
    _stallTimer = Timer(writeStallTimeout, () => _lost(s));
    s.flush().then(
      (_) {
        if (!identical(_socket, s)) return;
        _stallTimer?.cancel();
        _stallTimer = null;
        _flushing = false;
        _outBytes -= size;
        _pump(s);
      },
      onError: (Object _) => _lost(s),
    );
  }

  void _resetWriter() {
    _stallTimer?.cancel();
    _stallTimer = null;
    _outQueue.clear();
    _outBytes = 0;
    _flushing = false;
  }

  /// TCP keepalive as the reference sets it: first probe after 5 s idle,
  /// then every 2 s, dead after 12 unanswered (about 30 s). Option numbers
  /// are per platform; one the OS rejects is skipped.
  static void _enableKeepalive(Socket s) {
    const idle = 5, interval = 2, probes = 12;
    void opt(int level, int option, int value) {
      try {
        s.setRawOption(RawSocketOption.fromInt(level, option, value));
      } on Object {
        // unsupported here: keep the defaults
      }
    }

    final sol = RawSocketOption.levelSocket;
    final tcp = RawSocketOption.levelTcp;
    if (Platform.isLinux || Platform.isAndroid) {
      opt(sol, 9, 1); // SO_KEEPALIVE
      opt(tcp, 4, idle); // TCP_KEEPIDLE
      opt(tcp, 5, interval); // TCP_KEEPINTVL
      opt(tcp, 6, probes); // TCP_KEEPCNT
      opt(tcp, 18, 24000); // TCP_USER_TIMEOUT (ms): unacked data
    } else if (Platform.isWindows) {
      opt(sol, 8, 1); // SO_KEEPALIVE
      opt(tcp, 3, idle); // TCP_KEEPIDLE
      opt(tcp, 17, interval); // TCP_KEEPINTVL
      opt(tcp, 16, probes); // TCP_KEEPCNT
    } else if (Platform.isMacOS || Platform.isIOS) {
      opt(sol, 8, 1); // SO_KEEPALIVE
      opt(tcp, 0x10, idle); // TCP_KEEPALIVE
      opt(tcp, 0x101, interval); // TCP_KEEPINTVL
      opt(tcp, 0x102, probes); // TCP_KEEPCNT
    }
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _retryTimer?.cancel();
    _resetWriter();
    final s = _socket;
    _socket = null;
    s?.destroy();
    _set(InterfaceState.offline);
    await _state.close();
    await _rx.close();
  }
}
