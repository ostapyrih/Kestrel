import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:reticulum/reticulum.dart';

/// Where secrets live. The production implementation is the platform keystore
/// (`flutter_secure_storage`); tests use [MemorySecretStore].
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class SecureSecretStore implements SecretStore {
  SecureSecretStore([FlutterSecureStorage? s])
    : _s =
          s ??
          const FlutterSecureStorage(
            // Unsigned macOS builds have no keychain-access-groups
            // entitlement, so the data-protection keychain fails (-34018);
            // use the file-based login keychain instead.
            mOptions: MacOsOptions(usesDataProtectionKeychain: false),
          );
  final FlutterSecureStorage _s;

  /// iOS background checks run while the phone is locked, when keychain items
  /// of the default accessibility ("when unlocked") cannot be read. Every
  /// secret is therefore mirrored under `<key>.bg` with "after first unlock".
  /// Existing items are never modified or deleted, only copied.
  static const _bgSuffix = '.bg';
  static const _bgOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );
  bool get _mirror => Platform.isIOS;

  @override
  Future<String?> read(String key) async {
    if (!_mirror) return _s.read(key: key);
    try {
      final b = await _s.read(key: '$key$_bgSuffix', iOptions: _bgOptions);
      if (b != null && b.isNotEmpty) return b;
    } on Object {
      // fall through to the primary item
    }
    final v = await _s.read(key: key);
    if (v != null && v.isNotEmpty) await _writeMirror(key, v);
    return v;
  }

  @override
  Future<void> write(String key, String value) async {
    await _s.write(key: key, value: value);
    if (_mirror) await _writeMirror(key, value);
  }

  Future<void> _writeMirror(String key, String value) async {
    try {
      await _s.write(key: '$key$_bgSuffix', value: value, iOptions: _bgOptions);
    } on Object {
      // best effort: the background check just cannot run while locked
    }
  }
}

/// The secret store for this platform. [dataDir] is the app's private data
/// directory (where the database lives).
///
/// macOS uses [FileSecretStore]: the desktop build is not code-signed with a
/// stable identity, so every update is a "new" app to the login keychain and
/// macOS asked for the password once per keychain item on each launch after
/// an update, even after "Always Allow". The file lives in the app's sandbox
/// container next to the database; existing keychain items are copied into
/// it once and then never touched again.
SecretStore platformSecretStore(Directory dataDir) {
  if (Platform.isMacOS) {
    return FileSecretStore(
      File(p.join(dataDir.path, FileSecretStore.fileName)),
      migrateFrom: SecureSecretStore(),
    );
  }
  return SecureSecretStore();
}

/// Secrets in one JSON file, readable only by the user (mode 0600) and
/// written atomically (temporary file, then rename).
///
/// With [migrateFrom], a key that the file does not have yet is looked up
/// there once; a value found is copied into the file, and the key is
/// remembered as checked so the old store is never asked about it again. A
/// failed lookup (e.g. the user denied keychain access) is rethrown and
/// retried on the next launch, so an existing identity is never replaced by
/// a new one.
class FileSecretStore implements SecretStore {
  FileSecretStore(this.file, {this.migrateFrom});

  static const fileName = 'secrets.json';

  final File file;
  final SecretStore? migrateFrom;

  Map<String, String>? _values;
  final Set<String> _checked = {};
  Future<void> _queue = Future.value();

  /// Runs [op] after every earlier operation, so reads and writes do not
  /// interleave (one migration prompt per key, no lost updates).
  Future<T> _serial<T>(Future<T> Function() op) {
    final r = _queue.then((_) => op());
    _queue = r.then((_) {}, onError: (_) {});
    return r;
  }

  @override
  Future<String?> read(String key) => _serial(() async {
    final values = await _load();
    final v = values[key];
    if (v != null) return v;
    final old = migrateFrom;
    if (old == null || _checked.contains(key)) return null;
    final migrated = await old.read(key);
    if (migrated != null && migrated.isNotEmpty) values[key] = migrated;
    _checked.add(key);
    await _save();
    return values[key];
  });

  @override
  Future<void> write(String key, String value) => _serial(() async {
    final values = await _load();
    values[key] = value;
    _checked.add(key);
    await _save();
  });

  Future<Map<String, String>> _load() async {
    final cached = _values;
    if (cached != null) return cached;
    final values = <String, String>{};
    if (await file.exists()) {
      // A corrupt file is an error, not an empty store: starting over would
      // create a new identity and lose the address.
      final json =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      for (final e
          in (json['secrets'] as Map<String, dynamic>? ?? {}).entries) {
        values[e.key] = e.value as String;
      }
      _checked.addAll((json['checked'] as List<dynamic>? ?? []).cast<String>());
    }
    return _values = values;
  }

  Future<void> _save() async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString('');
    _ownerOnly(tmp.path);
    await tmp.writeAsString(
      jsonEncode({
        'version': 1,
        'secrets': _values,
        'checked': (_checked.toList()..sort()),
      }),
      flush: true,
    );
    await tmp.rename(file.path);
  }

  /// chmod 0600 (POSIX only; best effort).
  static void _ownerOnly(String path) {
    if (Platform.isWindows) return;
    try {
      // mode_t is 16 bits on Apple platforms, 32 bits on Linux
      final lib = DynamicLibrary.process();
      final int Function(Pointer<Utf8>, int) chmod =
          Platform.isMacOS || Platform.isIOS
          ? lib.lookupFunction<
              Int32 Function(Pointer<Utf8>, Uint16),
              int Function(Pointer<Utf8>, int)
            >('chmod')
          : lib.lookupFunction<
              Int32 Function(Pointer<Utf8>, Uint32),
              int Function(Pointer<Utf8>, int)
            >('chmod');
      final c = path.toNativeUtf8();
      try {
        chmod(c, 384); // 0600
      } finally {
        malloc.free(c);
      }
    } on Object {
      // the sandbox container is private to the app anyway
    }
  }
}

class MemorySecretStore implements SecretStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;
}

/// Key material of this device (docs/device-sync.md):
///  * the **group identity G** ("my address"), shared by all devices of the
///    user and the only identity used for chats. It lives under the key that
///    held identity B in earlier versions, so an existing install keeps its
///    address and chats;
///  * the hidden **device key**, per device: never shown, never used for
///    chats, used between the user's own devices and to authenticate to the
///    bridge;
///  * the **legacy B key**, a copy of the old identity B kept only until this
///    device's bridge registration moved to the device key.
///
/// Private keys are stored only in the [SecretStore]. Never written to the
/// database or to logs.
class IdentityStore {
  IdentityStore(this.secrets);
  final SecretStore secrets;

  static const _key = 'kestrel.identity_b.private_key';
  static const _deviceKey = 'kestrel.device.private_key';
  static const _legacyKey = 'kestrel.legacy_b.private_key';

  /// The group identity G (created on a fresh install).
  Future<Identity> loadOrCreate() async {
    final existing = await secrets.read(_key);
    if (existing != null && existing.isNotEmpty) {
      return Identity.fromPrivateKey(base64.decode(existing));
    }
    final id = await Identity.generate();
    await secrets.write(_key, base64.encode(id.privateKey!));
    return id;
  }

  /// Replaces G (joining a group, "Change address").
  Future<void> saveGroupIdentity(Identity id) =>
      secrets.write(_key, base64.encode(id.privateKey!));

  /// The hidden device key (created on first use).
  Future<Identity> loadOrCreateDeviceKey() async {
    final existing = await secrets.read(_deviceKey);
    if (existing != null && existing.isNotEmpty) {
      return Identity.fromPrivateKey(base64.decode(existing));
    }
    final id = await Identity.generate();
    await secrets.write(_deviceKey, base64.encode(id.privateKey!));
    return id;
  }

  /// Replaces the device key (leaving a group: a new device to the network).
  Future<void> saveDeviceKey(Identity id) =>
      secrets.write(_deviceKey, base64.encode(id.privateKey!));

  /// The old identity B, if it must still be used towards the bridge.
  Future<Identity?> loadLegacy() async {
    final v = await secrets.read(_legacyKey);
    if (v == null || v.isEmpty) return null;
    return Identity.fromPrivateKey(base64.decode(v));
  }

  Future<void> saveLegacy(Identity id) =>
      secrets.write(_legacyKey, base64.encode(id.privateKey!));

  /// Forgets the legacy key (an empty value; the store has no delete).
  Future<void> clearLegacy() => secrets.write(_legacyKey, '');
}
