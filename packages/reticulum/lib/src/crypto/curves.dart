import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as cg;

import 'hashes.dart' show sha256;

// Thin async wrappers over `package:cryptography` for the two curves RNS uses.
//
// `package:cryptography` is used (rather than pointycastle) because it
// provides pure-Dart X25519/Ed25519/AES-CBC that can later be swapped for
// native implementations via `cryptography_flutter` without touching this
// code. Hashes/HMAC use `package:crypto` (synchronous), see `hashes.dart`.

final cg.X25519 _x25519 = cg.X25519();
final cg.Ed25519 _ed25519 = cg.Ed25519();

/// A faster implementation of the curve operations, e.g. libsodium through
/// FFI. Pure-Dart Ed25519 takes milliseconds per signature check, and a busy
/// network sends announces in bursts of hundreds; an app sets
/// [curveBackend] at startup to move that work to native code. Synchronous:
/// native calls return in microseconds. Results must match RFC 7748 / RFC
/// 8032 (the golden vectors), like the built-in pure-Dart implementation.
abstract class CurveBackend {
  /// X25519 public key for a 32-byte private key (clamped like pyca).
  Uint8List x25519PublicKey(List<int> privateKey);

  /// X25519 shared secret; throws [StateError] for an all-zero result.
  Uint8List x25519Exchange(List<int> privateKey, List<int> peerPublicKey);

  /// Ed25519 public key for a 32-byte seed.
  Uint8List ed25519PublicKey(List<int> seed);

  /// Deterministic Ed25519 signature (RFC 8032) with a 32-byte seed.
  Uint8List ed25519Sign(List<int> seed, List<int> message);

  /// Ed25519 verification; false on a bad signature or malformed input.
  bool ed25519Verify(
    List<int> publicKey,
    List<int> signature,
    List<int> message,
  );
}

/// The backend used for X25519/Ed25519 on this isolate; null: pure Dart.
/// Per isolate: an isolate the app spawns starts with the pure-Dart code.
CurveBackend? curveBackend;

// Key pairs by private key: building one computes the public key (a full
// scalar multiplication in pure Dart), and the same few keys (identity,
// ratchets, device keys) are used for every packet.
final Map<String, Future<cg.SimpleKeyPair>> _x25519Pairs = {};
final Map<String, Future<cg.SimpleKeyPair>> _ed25519Pairs = {};
const int _maxCachedPairs = 2048;

String _k(List<int> b) => String.fromCharCodes(b);

Future<cg.SimpleKeyPair> _x25519Pair(List<int> privateKey) {
  if (_x25519Pairs.length > _maxCachedPairs) _x25519Pairs.clear();
  return _x25519Pairs.putIfAbsent(
    _k(privateKey),
    () => _x25519.newKeyPairFromSeed(privateKey),
  );
}

Future<cg.SimpleKeyPair> _ed25519Pair(List<int> seed) {
  if (_ed25519Pairs.length > _maxCachedPairs) _ed25519Pairs.clear();
  return _ed25519Pairs.putIfAbsent(
    _k(seed),
    () => _ed25519.newKeyPairFromSeed(seed),
  );
}

/// X25519 public key for a 32-byte private key (RFC 7748 clamping applied by
/// the backend, like pyca/OpenSSL).
Future<Uint8List> x25519PublicKey(List<int> privateKey) async {
  final b = curveBackend;
  if (b != null) return b.x25519PublicKey(privateKey);
  final kp = await _x25519Pair(privateKey);
  final pub = await kp.extractPublicKey();
  return Uint8List.fromList(pub.bytes);
}

/// X25519 shared secret. Throws [StateError] if the result is all-zero
/// (low-order peer point), matching pyca's rejection.
Future<Uint8List> x25519Exchange(
  List<int> privateKey,
  List<int> peerPublicKey,
) async {
  final b = curveBackend;
  if (b != null) return b.x25519Exchange(privateKey, peerPublicKey);
  final kp = await _x25519Pair(privateKey);
  final secret = await _x25519.sharedSecretKey(
    keyPair: kp,
    remotePublicKey: cg.SimplePublicKey(
      peerPublicKey,
      type: cg.KeyPairType.x25519,
    ),
  );
  final bytes = Uint8List.fromList(await secret.extractBytes());
  if (bytes.every((b) => b == 0)) {
    throw StateError('X25519 produced an all-zero shared secret');
  }
  return bytes;
}

/// Ed25519 public key for a 32-byte seed.
Future<Uint8List> ed25519PublicKey(List<int> seed) async {
  final b = curveBackend;
  if (b != null) return b.ed25519PublicKey(seed);
  final kp = await _ed25519Pair(seed);
  final pub = await kp.extractPublicKey();
  return Uint8List.fromList(pub.bytes);
}

/// Deterministic Ed25519 signature (RFC 8032).
Future<Uint8List> ed25519Sign(List<int> seed, List<int> message) async {
  final b = curveBackend;
  if (b != null) return b.ed25519Sign(seed, message);
  final kp = await _ed25519Pair(seed);
  final sig = await _ed25519.sign(message, keyPair: kp);
  return Uint8List.fromList(sig.bytes);
}

/// Ed25519 verification; never throws, returns false on malformed input.
///
/// Pure-Dart verification takes milliseconds (about 3 ms on a desktop CPU),
/// and every announce on the network needs one: on the UI isolate that is a
/// dropped frame per announce. So it runs on a worker isolate
/// ([ed25519VerifyOffThread], default on), and results are cached because
/// the same announce often arrives more than once.
Future<bool> ed25519Verify(
  List<int> publicKey,
  List<int> signature,
  List<int> message,
) async {
  if (publicKey.length != 32 || signature.length != 64) return false;
  final b = curveBackend;
  if (b != null) {
    try {
      return b.ed25519Verify(publicKey, signature, message);
    } on Object {
      return false;
    }
  }
  final key = _verifyKey(publicKey, signature, message);
  final hit = _verified[key];
  if (hit != null) return hit;
  final ok = ed25519VerifyOffThread
      ? await _VerifyWorker.verify(publicKey, signature, message)
      : await _verifyHere(publicKey, signature, message);
  if (_verified.length >= _maxVerified) {
    _verified.remove(_verified.keys.first);
  }
  _verified[key] = ok;
  return ok;
}

/// Runs [ed25519Verify] on a worker isolate (see there). Off: on the
/// calling isolate.
bool ed25519VerifyOffThread = true;

const int _maxVerified = 4096;
final Map<String, bool> _verified = {};

// The signature is unique per (key, message) in practice; the message hash
// guards against a replayed signature over different bytes.
String _verifyKey(List<int> pub, List<int> sig, List<int> msg) =>
    '${String.fromCharCodes(pub)}${String.fromCharCodes(sig)}'
    '${String.fromCharCodes(sha256(msg))}';

Future<bool> _verifyHere(
  List<int> publicKey,
  List<int> signature,
  List<int> message,
) async {
  try {
    return await _ed25519.verify(
      message,
      signature: cg.Signature(
        signature,
        publicKey: cg.SimplePublicKey(publicKey, type: cg.KeyPairType.ed25519),
      ),
    );
  } on Object {
    return false;
  }
}

/// One long-lived isolate that verifies signatures. It shuts down after
/// [_idle] without work (an open port would keep a CLI process alive) and
/// starts again on the next call. If it cannot start, verification runs
/// on the calling isolate.
class _VerifyWorker {
  _VerifyWorker._(this._isolate, this._to, this._rx);

  static const _idle = Duration(seconds: 10);
  static Future<_VerifyWorker?>? _starting;

  final Isolate _isolate;
  final SendPort _to;
  final ReceivePort _rx;
  final Map<int, Completer<bool>> _pending = {};
  int _next = 0;
  Timer? _idleTimer;
  bool _closed = false;

  static Future<bool> verify(
    List<int> publicKey,
    List<int> signature,
    List<int> message,
  ) async {
    var w = await (_starting ??= _start());
    if (w == null || w._closed) {
      _starting = null;
      w = await (_starting ??= _start());
    }
    if (w == null) return _verifyHere(publicKey, signature, message);
    return w._ask(publicKey, signature, message);
  }

  static Future<_VerifyWorker?> _start() async {
    final rx = ReceivePort();
    try {
      final isolate = await Isolate.spawn(
        _main,
        rx.sendPort,
        debugName: 'rns-verify',
        errorsAreFatal: false,
      );
      final first = Completer<SendPort>();
      late final _VerifyWorker w;
      rx.listen((m) {
        if (m is SendPort) {
          first.complete(m);
        } else if (m is List && m.length == 2) {
          w._pending.remove(m[0] as int)?.complete(m[1] as bool);
          if (w._pending.isEmpty) w._armIdle();
        }
      });
      final to = await first.future.timeout(const Duration(seconds: 5));
      w = _VerifyWorker._(isolate, to, rx);
      return w;
    } on Object {
      rx.close();
      return null;
    }
  }

  Future<bool> _ask(List<int> pub, List<int> sig, List<int> msg) {
    _idleTimer?.cancel();
    final id = _next++;
    final c = Completer<bool>();
    _pending[id] = c;
    _to.send([
      id,
      Uint8List.fromList(pub),
      Uint8List.fromList(sig),
      Uint8List.fromList(msg),
    ]);
    return c.future;
  }

  void _armIdle() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idle, () {
      if (_pending.isNotEmpty) return;
      _closed = true;
      _starting = null;
      _rx.close();
      _isolate.kill(priority: Isolate.immediate);
    });
  }

  static void _main(SendPort back) {
    final rx = ReceivePort();
    back.send(rx.sendPort);
    final ed = cg.Ed25519();
    rx.listen((m) async {
      final l = m as List;
      var ok = false;
      try {
        ok = await ed.verify(
          l[3] as Uint8List,
          signature: cg.Signature(
            l[2] as Uint8List,
            publicKey: cg.SimplePublicKey(
              l[1] as Uint8List,
              type: cg.KeyPairType.ed25519,
            ),
          ),
        );
      } on Object {
        ok = false;
      }
      back.send([l[0], ok]);
    });
  }
}
