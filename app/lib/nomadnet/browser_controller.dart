import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:reticulum/reticulum.dart';

import 'micron/micron_parser.dart';
import 'nomad_store.dart';
import 'page_cache.dart';

/// Saves a downloaded file through the platform (save dialog / share sheet).
/// Returns a description of where it went, or null if the user cancelled.
abstract class FileSaver {
  Future<String?> save(String fileName, Uint8List bytes);
}

/// A file received from a node, not yet (or already) saved.
class NomadDownload {
  NomadDownload(this.name, this.bytes, {this.savedTo});
  final String name;
  final Uint8List bytes;
  String? savedTo;
  int get size => bytes.length;
}

/// Starts a request. `NomadClient.fetch` in production, a fake in tests.
typedef NomadFetchFn = NomadFetch Function(
  Uint8List hash,
  String path, {
  Map<String, Object?>? data,
  bool identify,
});

/// What the browser is doing right now.
enum BrowserPhase { idle, loading, loaded, failed }

/// Browser state machine over a [NomadClient]-like fetcher: current page,
/// back/forward history, page cache, bookmarks and file downloads. A
/// [ChangeNotifier] for the UI; contains no widgets.
class BrowserController extends ChangeNotifier {
  BrowserController({
    required this.fetch,
    required this.store,
    required this.cache,
    required this.saver,
    this.waitReady,
    this.dark = true,
  });

  final NomadFetchFn fetch;
  final NomadStore store;
  final PageCache cache;
  final FileSaver saver;

  /// Completes when the network node is up (requests wait for it).
  final Future<void> Function()? waitReady;

  /// Heading colour set used when parsing pages.
  bool dark;

  /// Called for `lxmf@<hash>` links: the app opens a chat with that address.
  void Function(String lxmfHashHex)? onOpenChat;

  // ------------------------------------------------------------------ state
  NomadUrl? current;
  MicronDocument? document;
  String? markup;
  String title = '';
  bool fromCache = false;
  BrowserPhase phase = BrowserPhase.idle;

  /// URL being loaded / that failed.
  NomadUrl? target;
  NomadProgress? progress;

  /// Fires on [progress] ticks during a load. Only the progress bar and the
  /// status line follow it; the rest listens to the controller itself.
  Listenable get progressChanges => _progressChanges;
  final _progressChanges = _Ticks();
  NomadFailure? failure;
  String? failureText;
  Duration? lastElapsed;
  int? lastTransferSize;
  int? lastHops;

  /// A downloaded file waiting to be saved / just saved.
  NomadDownload? download;

  /// Anchor to scroll to after the next page is shown (`var_anchor`).
  String? pendingAnchor;

  final List<NomadUrl> _back = [];
  final List<NomadUrl> _forward = [];
  NomadFetch? _active;
  int _seq = 0;

  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _forward.isNotEmpty;
  bool get loading => phase == BrowserPhase.loading;
  List<NomadUrl> get backStack => List.unmodifiable(_back);

  // ------------------------------------------------------------- navigation

  /// Opens an address typed by the user (`<hash>`, `<hash>:/page/x.mu`).
  /// Returns false (and sets an error) if it is malformed.
  Future<bool> open(String input) async {
    final u = NomadUrl.tryParse(input, current: current?.hash);
    if (u == null) {
      _setFailure(null, 'malformed');
      return false;
    }
    await go(u);
    return true;
  }

  /// Navigates to [url] as a new history entry.
  Future<void> go(NomadUrl url, {Map<String, String>? data}) =>
      _load(url, data: data, history: _HistoryOp.push);

  Future<void> back() async {
    if (_back.isEmpty) return;
    final u = _back.removeLast();
    if (current != null) _forward.add(current!);
    await _load(u, history: _HistoryOp.none);
  }

  Future<void> forward() async {
    if (_forward.isEmpty) return;
    final u = _forward.removeLast();
    if (current != null) _back.add(current!);
    await _load(u, history: _HistoryOp.none);
  }

  /// Reloads the current page, bypassing (and dropping) the cache.
  Future<void> reload() async {
    final u = current ?? target;
    if (u == null) return;
    await cache.remove(u.text);
    await _load(u, history: _HistoryOp.none, useCache: false);
  }

  /// Aborts a running request.
  Future<void> cancel() async {
    final f = _active;
    if (f == null) return;
    _seq++;
    _active = null;
    await f.cancel();
    phase = document == null ? BrowserPhase.idle : BrowserPhase.loaded;
    progress = null;
    notifyListeners();
  }

  /// Activates a link from the page: [rawTarget] as written in the markup,
  /// [data] the request data built from the form (`var_*`/`field_*`).
  Future<void> followLink(String rawTarget, Map<String, String>? data) async {
    final link = NomadLink.parse(rawTarget);
    switch (link.kind) {
      case NomadLinkKind.node:
        final u = NomadUrl.tryParse(link.url!, current: current?.hash);
        if (u == null) {
          _setFailure(null, 'malformed');
          return;
        }
        await go(u, data: data);
      case NomadLinkKind.lxmf:
        onOpenChat?.call(link.lxmfHash!);
      case NomadLinkKind.anchor:
        pendingAnchor = link.anchor;
        notifyListeners();
      case NomadLinkKind.partial:
        // `p:<id>` reloads partials; the page view handles it
        break;
      case NomadLinkKind.rrc || NomadLinkKind.unknown:
        _setFailure(null, 'unsupported:${link.raw}');
    }
  }

  void _setFailure(NomadFailure? f, String text) {
    failure = f;
    failureText = text;
    phase = BrowserPhase.failed;
    notifyListeners();
  }

  // ---------------------------------------------------------------- loading

  Future<void> _load(
    NomadUrl url, {
    Map<String, String>? data,
    required _HistoryOp history,
    bool useCache = true,
  }) async {
    final prev = _active;
    if (prev != null) unawaited(prev.cancel());
    final my = ++_seq;

    final merged = <String, String>{...?url.requestData, ...?data};
    final requestData = merged.isEmpty ? null : merged;

    target = url;
    failure = null;
    failureText = null;
    progress = null;
    pendingAnchor = null;

    // pages without request data may come from the cache (not files)
    if (requestData == null && useCache && !url.isFile) {
      final hit = await cache.get(url.text);
      if (my != _seq) return;
      if (hit != null) {
        final doc = await _parse(utf8.decode(hit, allowMalformed: true));
        if (my != _seq) return;
        _show(url, hit, history, fromCache: true, parsed: doc);
        return;
      }
    }

    phase = BrowserPhase.loading;
    await store.ensureNode(url.hashHex);
    if (my != _seq) return;
    final node = await store.node(url.hashHex);
    if (my != _seq) return;
    notifyListeners();
    if (waitReady != null) {
      try {
        await waitReady!();
      } on Object {
        if (my != _seq) return;
        failure = NomadFailure.linkFailed;
        failureText = 'node not ready';
        phase = BrowserPhase.failed;
        notifyListeners();
        return;
      }
      if (my != _seq) return;
    }

    final f = fetch(
      url.hash,
      url.path,
      data: requestData,
      identify: node?.identify ?? false,
    );
    _active = f;
    // progress can tick per part; repaint at most ~10 times a second
    var lastPaint = DateTime.fromMillisecondsSinceEpoch(0);
    final sub = f.progress.listen((p) {
      if (my != _seq) return;
      progress = p;
      final now = DateTime.now();
      if (now.difference(lastPaint) < const Duration(milliseconds: 100)) {
        return;
      }
      lastPaint = now;
      _progressChanges.tick();
    });
    try {
      final r = await f.result;
      if (my != _seq) return;
      lastElapsed = r.elapsed;
      lastTransferSize = r.transferSize;
      lastHops = r.hops;
      if (url.isFile || r.isFile) {
        download = NomadDownload(
          _safeFileName(r.fileName ?? url.path.split('/').last),
          r.data,
        );
        phase = document == null ? BrowserPhase.idle : BrowserPhase.loaded;
        progress = null;
        notifyListeners();
        return;
      }
      final text = r.text;
      final doc = await _parse(text);
      if (my != _seq) return;
      if (requestData == null) {
        await cache.put(url.text, r.data, doc.cacheSeconds);
      }
      _show(url, r.data, history, fromCache: false, parsed: doc);
    } on NomadException catch (e) {
      if (my != _seq) return;
      failure = e.failure;
      failureText = e.message;
      phase = BrowserPhase.failed;
      progress = null;
      if (e.failure == NomadFailure.cancelled) {
        phase = document == null ? BrowserPhase.idle : BrowserPhase.loaded;
        failure = null;
      }
      notifyListeners();
    } finally {
      await sub.cancel();
      if (my == _seq) _active = null;
    }
  }

  void _show(
    NomadUrl url,
    Uint8List data,
    _HistoryOp history, {
    required bool fromCache,
    MicronDocument? parsed,
  }) {
    final text = utf8.decode(data, allowMalformed: true);
    final doc = parsed ?? parseMicron(text, dark: dark);
    if (history == _HistoryOp.push) {
      if (current != null && current != url) _back.add(current!);
      _forward.clear();
    }
    current = url;
    target = url;
    document = doc;
    markup = text;
    this.fromCache = fromCache;
    title = _titleOf(doc, url);
    phase = BrowserPhase.loaded;
    progress = null;
    pendingAnchor = url.vars['anchor'];
    _active = null;
    unawaited(store.addHistory(url.text, title));
    notifyListeners();
  }

  /// Parses on a background isolate for large pages so the UI thread
  /// (and Android's input watchdog) never waits on a big Micron document.
  Future<MicronDocument> _parse(String text) {
    if (text.length < _backgroundParseChars) {
      return Future.value(parseMicron(text, dark: dark));
    }
    return _parseOffIsolate(text, dark);
  }

  static const _backgroundParseChars = 8 * 1024;

  static String _titleOf(MicronDocument doc, NomadUrl url) {
    for (final b in doc.blocks) {
      if (b.kind == MicronBlockKind.heading) {
        final t = b.plainText.trim();
        if (t.isNotEmpty) return t;
      }
    }
    return url.hashHex.substring(0, 8);
  }

  // ------------------------------------------------- images and partials

  final _images = <String, Uint8List>{};
  static const _imageCacheSize = 32;
  static const _fastLinkBitsPerSecond = 10000;

  /// Whether page images load by themselves: like NomadNet's automatic
  /// mode, only when the last page came quickly (over 10 kbit/s; a cached
  /// page counts as fast). Otherwise each image waits for a tap.
  bool get autoLoadImages {
    if (fromCache) return true;
    final ms = lastElapsed?.inMilliseconds;
    final size = lastTransferSize;
    if (ms == null || size == null) return false;
    if (ms <= 0) return true;
    return size * 8 * 1000 / ms > _fastLinkBitsPerSecond;
  }

  /// Loads an image of the current page from its node's `/media` handler.
  /// [url] as written in the page (`hash:/path`, `:/path`). Returns the
  /// image bytes; throws [NomadException] on failure.
  Future<Uint8List> loadImage(String url) async {
    final u = NomadUrl.tryParse(url, current: current?.hash);
    if (u == null) throw NomadException(NomadFailure.badResponse, 'malformed');
    final key = u.location;
    final hit = _images.remove(key);
    if (hit != null) return _images[key] = hit;
    final node = await store.node(u.hashHex);
    final f = fetch(
      u.hash,
      '/media',
      data: nomadMediaRequestData(u.path),
      identify: node?.identify ?? false,
    );
    final r = await f.result;
    _images[key] = r.data;
    while (_images.length > _imageCacheSize) {
      _images.remove(_images.keys.first);
    }
    return r.data;
  }

  /// Loads a partial of the current page: Micron text from [url] (resolved
  /// like a link) with request [data]. Throws [NomadException] on failure.
  Future<String> loadPartial(String url, Map<String, String>? data) async {
    final u = NomadUrl.tryParse(url, current: current?.hash);
    if (u == null) throw NomadException(NomadFailure.badResponse, 'malformed');
    final node = await store.node(u.hashHex);
    final merged = <String, String>{...?u.requestData, ...?data};
    final f = fetch(
      u.hash,
      u.path,
      data: merged,
      identify: node?.identify ?? false,
    );
    final r = await f.result;
    return utf8.decode(r.data, allowMalformed: true).trimRight();
  }

  // -------------------------------------------------------------- downloads

  /// Saves the pending download through [saver]. Returns true if saved.
  Future<bool> saveDownload() async {
    final d = download;
    if (d == null) return false;
    final where = await saver.save(d.name, d.bytes);
    if (where != null) {
      d.savedTo = where;
      notifyListeners();
      return true;
    }
    return false;
  }

  void dismissDownload() {
    download = null;
    notifyListeners();
  }

  // -------------------------------------------------------------- bookmarks

  Future<bool> isBookmarked() async {
    final u = current;
    return u != null && await store.isBookmarked(u.text);
  }

  Future<void> toggleBookmark() async {
    final u = current;
    if (u == null) return;
    if (await store.isBookmarked(u.text)) {
      await store.removeBookmark(u.text);
    } else {
      await store.addBookmark(u.text, title);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _seq++;
    unawaited(_active?.cancel());
    _progressChanges.dispose();
    super.dispose();
  }
}

enum _HistoryOp { push, none }

/// A file name suggested by a remote node: base name only, no path separators
/// or control characters, never empty or a dot name.
String _safeFileName(String name) {
  final base = name.split(RegExp(r'[/\\]')).last;
  final clean = base.replaceAll(RegExp(r'[\x00-\x1f:*?"<>|]'), '_').trim();
  return (clean.isEmpty || clean == '.' || clean == '..') ? 'download' : clean;
}

/// Top-level so the isolate closure captures only the text, never the
/// controller.
Future<MicronDocument> _parseOffIsolate(String text, bool dark) =>
    Isolate.run(() => parseMicron(text, dark: dark));

class _Ticks extends ChangeNotifier {
  void tick() => notifyListeners();
}
