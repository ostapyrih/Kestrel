import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'installer.dart';
import 'release_key.dart';
import 'update_outcome.dart';
import 'releases.dart';
import 'verify.dart';
import 'version.dart';
import 'windows_launch.dart';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  installing,
  error,
}

enum UpdateError {
  network,
  assetMissing,
  badSignature,
  checksumMismatch,
  noPermission,
  installFailed,
}

class UpdateState {
  const UpdateState({
    this.status = UpdateStatus.idle,
    this.current,
    this.release,
    this.progress,
    this.error,
    this.errorDetail = '',
    this.manualOnly = false,
    this.dismissed = false,
    this.lastChecked,
    this.failure,
  });

  final UpdateStatus status;
  final AppVersion? current;

  /// The newer release, when one was found.
  final ReleaseInfo? release;

  /// Download progress 0..1 (null when unknown).
  final double? progress;
  final UpdateError? error;
  final String errorDetail;

  /// A newer release exists but this install cannot update itself (Linux
  /// without AppImage): the UI links to the release page instead.
  final bool manualOnly;

  /// The user closed the banner for this release.
  final bool dismissed;
  final DateTime? lastChecked;

  /// The previous start tried to update and the old version came back: where
  /// the installer log is and the installer to run by hand.
  final UpdateOutcome? failure;

  UpdateState copyWith({
    UpdateStatus? status,
    ReleaseInfo? release,
    bool clearRelease = false,
    double? progress,
    bool clearProgress = false,
    UpdateError? error,
    String? errorDetail,
    bool clearError = false,
    bool? manualOnly,
    bool? dismissed,
    DateTime? lastChecked,
    UpdateOutcome? failure,
    bool clearFailure = false,
  }) => UpdateState(
    status: status ?? this.status,
    current: current,
    release: clearRelease ? null : (release ?? this.release),
    progress: clearProgress ? null : (progress ?? this.progress),
    error: clearError ? null : (error ?? this.error),
    errorDetail: clearError ? '' : (errorDetail ?? this.errorDetail),
    manualOnly: manualOnly ?? this.manualOnly,
    dismissed: dismissed ?? this.dismissed,
    lastChecked: lastChecked ?? this.lastChecked,
    failure: clearFailure ? null : (failure ?? this.failure),
  );

  UpdateState withCurrent(AppVersion? v) => UpdateState(
    status: status,
    current: v,
    release: release,
    progress: progress,
    error: error,
    errorDetail: errorDetail,
    manualOnly: manualOnly,
    dismissed: dismissed,
    lastChecked: lastChecked,
    failure: failure,
  );
}

typedef FetchBytes = Future<List<int>> Function(Uri url, {int maxBytes});
typedef DownloadFile = Future<void> Function(
  Uri url,
  File dest,
  void Function(int received, int? total) onProgress,
);

const _userAgent = 'kestrel-updater';

HttpClient _client() => HttpClient()
  ..userAgent = _userAgent
  ..connectionTimeout = const Duration(seconds: 20)
  ..idleTimeout = const Duration(seconds: 15);

Future<List<int>> httpFetchBytes(Uri url, {int maxBytes = 4 << 20}) async {
  final client = _client();
  try {
    final req = await client.getUrl(url);
    // only the API wants the GitHub media type; release downloads are files
    if (url.host == 'api.github.com') {
      req.headers.set('Accept', 'application/vnd.github+json');
    }
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode}', uri: url);
    }
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(const Duration(seconds: 60))) {
      out.add(chunk);
      if (out.length > maxBytes) throw HttpException('too large', uri: url);
    }
    return out.takeBytes();
  } finally {
    client.close(force: true);
  }
}

Future<void> httpDownloadFile(
  Uri url,
  File dest,
  void Function(int received, int? total) onProgress,
) async {
  final client = _client();
  try {
    final req = await client.getUrl(url);
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode}', uri: url);
    }
    final total = res.contentLength >= 0 ? res.contentLength : null;
    final sink = dest.openWrite();
    var got = 0;
    try {
      // a stalled connection fails instead of hanging the progress bar
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        got += chunk.length;
        onProgress(got, total);
      }
    } finally {
      await sink.close();
    }
  } finally {
    client.close(force: true);
  }
}

/// Errors of the connection itself (offline, DNS, TLS, timeouts, HTTP
/// status): everything else is a local failure and must not be reported as
/// "check your connection".
bool isNetworkError(Object e) =>
    e is SocketException ||
    e is HttpException ||
    e is TlsException ||
    e is TimeoutException ||
    e is HandshakeException;

/// Worth another attempt: the connection dropped or the server had a hiccup,
/// not a 4xx answer that would only repeat.
bool _transient(Object e) {
  if (e is HttpException) {
    final m = RegExp(r'HTTP (\d{3})').firstMatch(e.message);
    final code = m == null ? null : int.parse(m[1]!);
    return code == null || code >= 500 || code == 429;
  }
  return e is SocketException ||
      e is TimeoutException ||
      e is HandshakeException;
}

/// Checks GitHub Releases for a newer `app-v*` release and installs it after
/// verifying the Ed25519 signature of `SHA256SUMS.txt` and the asset's SHA-256.
class UpdateService {
  UpdateService({
    required this.currentVersion,
    required this.platform,
    required this.tempDir,
    this.installer,
    this.linuxAppImage = false,
    this.windowsArm64 = false,
    this.autoCheckEnabled,
    this.betaChannel,
    FetchBytes? fetch,
    DownloadFile? download,
    this.publicKeyB64 = releasePublicKeyB64,
    this.exitApp = defaultExit,
    this.checkInterval = const Duration(hours: 6),
    this.retryDelays = const [Duration(seconds: 3), Duration(seconds: 10)],
    this.autoRetryAfter = const Duration(minutes: 10),
  }) : _fetch = fetch ?? httpFetchBytes,
       _download = download ?? httpDownloadFile,
       _state = UpdateState(current: currentVersion);

  /// Inert service (tests, mobile): never checks and never touches the network.
  UpdateService.disabled()
    : currentVersion = null,
      platform = null,
      tempDir = Directory.systemTemp,
      installer = null,
      linuxAppImage = false,
      windowsArm64 = false,
      autoCheckEnabled = null,
      betaChannel = null,
      publicKeyB64 = releasePublicKeyB64,
      exitApp = defaultExit,
      checkInterval = const Duration(hours: 6),
      retryDelays = const [],
      autoRetryAfter = const Duration(minutes: 10),
      _fetch = httpFetchBytes,
      _download = httpDownloadFile,
      _state = const UpdateState(),
      _disabled = true;

  static void defaultExit() => exit(0);

  final AppVersion? currentVersion;
  final UpdatePlatform? platform;
  final Directory tempDir;
  final UpdateInstaller? installer;
  final bool linuxAppImage;

  /// Windows on ARM: updates come from the arm64 installer.
  final bool windowsArm64;

  /// Reads the "check automatically" setting (default on when null).
  final Future<bool> Function()? autoCheckEnabled;

  /// Reads the update channel: true to offer beta (pre-release) builds too.
  final Future<bool> Function()? betaChannel;
  final String publicKeyB64;
  final void Function() exitApp;
  final Duration checkInterval;

  /// Pauses between attempts of one download or request that failed on the
  /// way (Wi-Fi coming back after sleep, a dropped connection).
  final List<Duration> retryDelays;

  /// A background check that failed is tried again after this, quietly.
  final Duration autoRetryAfter;
  final FetchBytes _fetch;
  final DownloadFile _download;
  bool _disabled = false;

  final _changes = StreamController<UpdateState>.broadcast();
  UpdateState _state;
  Timer? _timer;
  Timer? _retryTimer;

  bool get enabled => !_disabled;
  UpdateState get state => _state;
  Stream<UpdateState> get changes => _changes.stream;

  void _set(UpdateState s) {
    _state = s;
    if (!_changes.isClosed) _changes.add(s);
  }

  /// Starts the first check shortly after launch and then every [checkInterval].
  void start() {
    if (_disabled) return;
    _timer?.cancel();
    unawaited(checkPreviousInstall());
    Timer(const Duration(seconds: 5), _auto);
    _timer = Timer.periodic(checkInterval, (_) => _auto());
  }

  /// After an update attempt: says whether the new version is running. A
  /// failed attempt (the old version came back) puts the log path and the
  /// installer in [UpdateState.failure]; a successful one only clears the
  /// marker.
  Future<UpdateOutcome> checkPreviousInstall({DateTime? now}) async {
    final cur = currentVersion;
    if (_disabled || cur == null) {
      return const UpdateOutcome(UpdateOutcomeKind.none);
    }
    final pending = await readPendingUpdate(tempDir);
    final out = evaluateUpdateOutcome(
      pending: pending,
      running: cur,
      now: now ?? DateTime.now(),
      log: pending == null ? null : await readInstallerLog(pending),
    );
    if (out.failed) {
      _set(_state.copyWith(failure: out));
    }
    // the verdict is shown once: the marker goes either way
    if (pending != null) await clearPendingUpdate(tempDir);
    if (out.kind == UpdateOutcomeKind.succeeded) {
      await deleteUpdateDir(pending!);
    }
    return out;
  }

  /// Hides the "update failed" notice.
  void dismissFailure() => _set(_state.copyWith(clearFailure: true));

  /// Runs the installer of a failed attempt visibly (the manual fallback).
  Future<void> installManually(UpdateOutcome failure) async {
    final path = failure.pending?.installerPath;
    if (path == null || !await File(path).exists()) return;
    if (Platform.isWindows) {
      // the installer closes this app itself: it must outlive it
      launchDetachedWindows('"$path"');
    } else {
      await Process.start(Platform.isMacOS ? 'open' : 'xdg-open', [
        path,
      ], mode: ProcessStartMode.detached);
    }
  }

  Future<void> _auto() async {
    if (_busy) return;
    final on = autoCheckEnabled == null ? true : await autoCheckEnabled!();
    if (on) await checkNow(background: true);
  }

  Future<T> _attempt<T>(Future<T> Function() op) async {
    for (var i = 0; ; i++) {
      try {
        return await op();
      } on Object catch (e) {
        if (i >= retryDelays.length || !_transient(e)) rethrow;
        await Future<void>.delayed(retryDelays[i]);
      }
    }
  }

  bool get _busy => switch (_state.status) {
    UpdateStatus.checking ||
    UpdateStatus.downloading ||
    UpdateStatus.verifying ||
    UpdateStatus.installing => true,
    _ => false,
  };

  void dispose() {
    _timer?.cancel();
    _retryTimer?.cancel();
    _changes.close();
  }

  void dismiss() => _set(_state.copyWith(dismissed: true));

  /// Looks for a newer release. Errors of a check the user asked for are
  /// reported in the state; a [background] check that fails (the Mac just
  /// woke and Wi-Fi is not back yet) keeps what was known and quietly tries
  /// again after [autoRetryAfter].
  Future<void> checkNow({bool background = false}) async {
    if (_disabled || _busy || currentVersion == null) return;
    _retryTimer?.cancel();
    final before = _state;
    _set(_state.copyWith(status: UpdateStatus.checking, clearError: true));
    try {
      final beta = betaChannel == null ? false : await betaChannel!();
      final raw = await _attempt(() => _fetch(Uri.parse(releasesApiUrl)));
      final newest = newestUpdate(
        parseAppReleases(
          jsonDecode(utf8.decode(raw)),
          includePrereleases: beta,
        ).where((r) => r.published).toList(),
        currentVersion!,
      );
      final now = DateTime.now();
      if (newest == null) {
        _set(
          _state.copyWith(
            status: UpdateStatus.upToDate,
            clearRelease: true,
            lastChecked: now,
          ),
        );
        return;
      }
      final same = _state.release?.version == newest.version;
      final manual =
          platform != null &&
          platform != UpdatePlatform.android &&
          platform != UpdatePlatform.ios &&
          selectAsset(
                newest,
                platform!,
                linuxAppImage: linuxAppImage,
                windowsArm64: windowsArm64,
              ) ==
              null;
      _set(
        _state.copyWith(
          status: UpdateStatus.available,
          release: newest,
          manualOnly: manual,
          dismissed: same ? _state.dismissed : false,
          lastChecked: now,
        ),
      );
    } on Object catch (e) {
      if (background) {
        _set(
          before.status == UpdateStatus.checking
              ? before.copyWith(status: UpdateStatus.idle)
              : before,
        );
        _retryTimer = Timer(autoRetryAfter, _auto);
        return;
      }
      _set(
        _state.copyWith(
          status: UpdateStatus.error,
          error: isNetworkError(e)
              ? UpdateError.network
              : UpdateError.installFailed,
          errorDetail: '$e',
        ),
      );
    }
  }

  /// Downloads, verifies and installs the available release.
  Future<void> install() async {
    final release = _state.release;
    if (_disabled || _busy || release == null || platform == null) return;
    final asset = selectAsset(
      release,
      platform!,
      linuxAppImage: linuxAppImage,
      windowsArm64: windowsArm64,
    );
    final sumsAsset = release.asset('SHA256SUMS.txt');
    final sigAsset = release.asset('SHA256SUMS.txt.sig');
    if (asset == null ||
        sumsAsset == null ||
        sigAsset == null ||
        installer == null) {
      _fail(
        UpdateError.assetMissing,
        asset == null ? 'installer asset' : 'SHA256SUMS.txt or .sig',
      );
      return;
    }
    File? file;
    try {
      _set(
        _state.copyWith(
          status: UpdateStatus.downloading,
          progress: 0,
          clearError: true,
        ),
      );
      // macOS hands out the sandbox's Caches folder before it exists
      await tempDir.create(recursive: true);
      final dir = await tempDir.createTemp('kestrel-update');
      file = File(p.join(dir.path, asset.name));
      final dest = file;
      await _attempt(
        () => _download(Uri.parse(asset.url), dest, (got, total) {
          _set(
            _state.copyWith(
              progress: total == null || total == 0 ? null : got / total,
              clearProgress: total == null || total == 0,
            ),
          );
        }),
      );
      final sums = await _attempt(() => _fetch(Uri.parse(sumsAsset.url)));
      final sig = await _attempt(
        () => _fetch(Uri.parse(sigAsset.url), maxBytes: 1024),
      );

      _set(
        _state.copyWith(status: UpdateStatus.verifying, clearProgress: true),
      );
      await verifySumsSignature(
        sums,
        utf8.decode(sig),
        publicKeyB64: publicKeyB64,
      );
      verifyAssetDigest(
        parseSums(utf8.decode(sums)),
        asset.name,
        await sha256OfFile(file),
      );

      _set(_state.copyWith(status: UpdateStatus.installing));
      // remembered across the restart: the next start checks that the new
      // version is really the one running
      await writePendingUpdate(
        tempDir,
        PendingUpdate(
          from: '${currentVersion ?? ''}',
          target: '${release.version}',
          installerPath: file.path,
          logPath: updateLogPath(file),
          startedAt: DateTime.now(),
        ),
      );
      await installer!.install(file, exitApp: exitApp);
    } on UpdateVerifyException catch (e) {
      await _discard(file);
      _fail(switch (e.failure) {
        VerifyFailure.checksumMismatch ||
        VerifyFailure.notListed => UpdateError.checksumMismatch,
        VerifyFailure.badSignature => UpdateError.badSignature,
      }, e.detail);
    } on InstallException catch (e) {
      await clearPendingUpdate(tempDir);
      _fail(
        e.noPermission ? UpdateError.noPermission : UpdateError.installFailed,
        e.message,
      );
    } on Object catch (e) {
      await _discard(file);
      if (!isNetworkError(e)) await clearPendingUpdate(tempDir);
      _fail(
        isNetworkError(e) ? UpdateError.network : UpdateError.installFailed,
        '$e',
      );
    }
  }

  Future<void> _discard(File? f) async {
    try {
      if (f != null && await f.exists()) await f.parent.delete(recursive: true);
    } on FileSystemException {
      // best effort
    }
  }

  void _fail(UpdateError e, String detail) => _set(
    _state.copyWith(
      status: UpdateStatus.error,
      error: e,
      errorDetail: detail,
      clearProgress: true,
    ),
  );
}

/// Overridden in main() on desktop; the default is inert so tests never poll.
final updateServiceProvider = Provider<UpdateService>(
  (ref) => UpdateService.disabled(),
);

final updateStateProvider = StreamProvider<UpdateState>((ref) async* {
  final s = ref.watch(updateServiceProvider);
  yield s.state;
  yield* s.changes;
});
