import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../node/location_fields.dart';
import '../node/node_service.dart' show NodeConnection;
import '../platform.dart';
import '../providers.dart';
import '../storage/chat_target.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import '../theme/notices.dart';
import 'share_strings.dart';

// ---------------------------------------------------------------- position

/// Why no position could be read.
enum LocationError { off, denied, failed }

class LocationUnavailable implements Exception {
  const LocationUnavailable(this.reason);
  final LocationError reason;
}

/// Reads the current position (asks for the permission the first time).
typedef LocationSource = Future<GeoFix> Function();

Future<GeoFix> _systemLocation() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationUnavailable(LocationError.off);
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.denied ||
        p == LocationPermission.deniedForever) {
      throw const LocationUnavailable(LocationError.denied);
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 30),
      ),
    );
    return GeoFix(
      lat: pos.latitude,
      lon: pos.longitude,
      accuracy: pos.accuracy,
      altitude: pos.altitude,
      speed: math.max(0, pos.speed),
      bearing: pos.heading,
      at: pos.timestamp,
    );
  } on LocationUnavailable {
    rethrow;
  } on Object {
    throw const LocationUnavailable(LocationError.failed);
  }
}

/// Where positions come from (tests override it).
final locationSourceProvider = Provider<LocationSource>(
  (ref) => _systemLocation,
);

// ------------------------------------------------------------ live sharing

/// A live location running in a chat.
class LiveShare {
  const LiveShare({required this.messageId, required this.until});

  /// The bubble the updates move.
  final int messageId;
  final DateTime until;
}

/// Live locations by chat: after the first message, the position goes out
/// as a telemetry update every minute over the internet and every five
/// minutes otherwise (LoRa), until the chosen time or a stop. Runs while
/// the app runs.
class LiveLocations extends Notifier<Map<int, LiveShare>> {
  final _timers = <int, Timer>{};
  final _ends = <int, Timer>{};

  /// Between updates over the internet and otherwise (LoRa).
  static const onlineEvery = Duration(minutes: 1);
  static const radioEvery = Duration(minutes: 5);

  @override
  Map<int, LiveShare> build() {
    ref.onDispose(() {
      for (final t in [..._timers.values, ..._ends.values]) {
        t.cancel();
      }
    });
    return const {};
  }

  /// Starts (or restarts) sharing in [chatId] until [until]; [messageId]
  /// is the bubble that started it.
  void start(int chatId, int messageId, DateTime until) {
    state = {...state, chatId: LiveShare(messageId: messageId, until: until)};
    _ends.remove(chatId)?.cancel();
    _ends[chatId] = Timer(until.difference(DateTime.now()), () => stop(chatId));
    _schedule(chatId);
  }

  void stop(int chatId) {
    _timers.remove(chatId)?.cancel();
    _ends.remove(chatId)?.cancel();
    if (!state.containsKey(chatId)) return;
    state = {...state}..remove(chatId);
  }

  void _schedule(int chatId) {
    _timers.remove(chatId)?.cancel();
    // the node itself: the stream provider may have no listener yet
    final online = ref.read(nodeProvider).connection == NodeConnection.online;
    _timers[chatId] = Timer(
      online ? onlineEvery : radioEvery,
      () => _tick(chatId),
    );
  }

  Future<void> _tick(int chatId) async {
    final share = state[chatId];
    if (share == null) return;
    if (!DateTime.now().isBefore(share.until)) {
      stop(chatId);
      return;
    }
    try {
      final fix = await ref.read(locationSourceProvider)();
      await ref
          .read(nodeProvider)
          .sendLocationUpdate(chatId, share.messageId, fix);
    } on Object {
      // no fix or no route this time: the next update tries again
    }
    if (state[chatId] == share) _schedule(chatId);
  }
}

final liveLocationsProvider =
    NotifierProvider<LiveLocations, Map<int, LiveShare>>(LiveLocations.new);

// ------------------------------------------------------------------ screen

/// Opens the location screen for [target]: a page with a sheet on phones
/// (LocationShare.dc.html), a dialog on desktop (DesktopLocation.dc.html).
/// [onCreated] gets the chat a draft becomes.
Future<void> openLocationShare(
  BuildContext context, {
  required ChatTarget target,
  required String name,
  ValueChanged<int>? onCreated,
}) {
  final desktop = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
  final pane = LocationSharePane(
    target: target,
    name: name,
    desktop: desktop,
    onCreated: onCreated,
  );
  if (desktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: pane,
        ),
      ),
    );
  }
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (ctx) => Scaffold(
        extendBodyBehindAppBar: true,
        appBar: TopBarNav(title: sst(ctx, 'loc_title', {'name': name})),
        body: pane,
      ),
    ),
  );
}

enum _Live { min15, hour1, hour8 }

extension on _Live {
  Duration get duration => switch (this) {
    _Live.min15 => const Duration(minutes: 15),
    _Live.hour1 => const Duration(hours: 1),
    _Live.hour8 => const Duration(hours: 8),
  };
}

class LocationSharePane extends ConsumerStatefulWidget {
  const LocationSharePane({
    super.key,
    required this.target,
    required this.name,
    required this.desktop,
    this.onCreated,
  });

  final ChatTarget target;
  final String name;
  final bool desktop;
  final ValueChanged<int>? onCreated;

  @override
  ConsumerState<LocationSharePane> createState() => _LocationSharePaneState();
}

class _LocationSharePaneState extends ConsumerState<LocationSharePane> {
  GeoFix? _fix;
  LocationError? _error;
  bool _locating = false;
  bool _sending = false;
  _Live _live = _Live.min15;
  late int? _chatId = widget.target.chatId;

  final _lat = TextEditingController();
  final _lon = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_locate());
  }

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final fix = await ref.read(locationSourceProvider)();
      if (!mounted) return;
      setState(() => _fix = fix);
    } on LocationUnavailable catch (e) {
      if (mounted) setState(() => _error = e.reason);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// The position to send: the one read, or the typed coordinates.
  GeoFix? _current() {
    final fix = _fix;
    if (fix != null) return fix;
    double? parse(String s) => double.tryParse(s.trim().replaceAll(',', '.'));
    final lat = parse(_lat.text);
    final lon = parse(_lon.text);
    if (lat == null || lon == null) return null;
    final typed = GeoFix(lat: lat, lon: lon, at: DateTime.now());
    return typed.valid ? typed : null;
  }

  Future<void> _send({required bool live}) async {
    final fix = _current();
    final notice = noticesOf(context);
    final failed = sst(context, 'loc_failed');
    if (fix == null) {
      notice(sst(context, 'loc_bad_coords'), error: true);
      return;
    }
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final target = ChatTarget(
        chatId: _chatId,
        identity: widget.target.identity,
        peer: widget.target.peer,
        name: widget.target.name,
      );
      final sent = await ref.read(nodeProvider).sendAttachmentsToPeer(target, [
        encodeLocationAttachment(fix),
      ], caption: locationFallbackText(fix));
      if (_chatId == null) widget.onCreated?.call(sent.chatId);
      _chatId = sent.chatId;
      if (live) {
        ref
            .read(liveLocationsProvider.notifier)
            .start(
              sent.chatId,
              sent.messageId,
              DateTime.now().add(_live.duration),
            );
      }
      if (mounted) Navigator.of(context).pop();
    } on Object {
      notice(failed, error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final id = _chatId;
    final live = id == null ? null : ref.watch(liveLocationsProvider)[id];
    final fix = _fix;
    final status = fix != null
        ? '${fix.coords} · ${sst(context, 'loc_accuracy', {'m': fix.accuracy.round().toString()})}'
        : _locating
        ? sst(context, 'loc_locating')
        : sst(context, switch (_error) {
            LocationError.off => 'loc_off',
            LocationError.denied => 'loc_denied',
            _ => 'loc_failed',
          });
    final manual = fix == null && !_locating && widget.desktop;
    final ready = !_sending && (fix != null || manual);

    final liveControls = live != null
        ? [
            Text(
              sst(context, 'loc_live_until', {'time': _hm(live.until)}),
              key: const ValueKey('loc-live-until'),
              style: TextStyle(color: c.accentText, fontSize: 13.5),
            ),
            OutlinedButton(
              key: const ValueKey('loc-live-stop'),
              onPressed: () =>
                  ref.read(liveLocationsProvider.notifier).stop(id!),
              child: Text(sst(context, 'loc_live_stop')),
            ),
          ]
        : [
            KestrelSegmented<_Live>(
              keyPrefix: 'loc-live',
              values: _Live.values,
              labels: [
                sst(context, 'loc_min', {'n': '15'}),
                sst(context, 'loc_hour', {'n': '1'}),
                sst(context, 'loc_hour', {'n': '8'}),
              ],
              selected: _live,
              onChanged: (v) => setState(() => _live = v),
            ),
            OutlinedButton(
              key: const ValueKey('loc-live-start'),
              // a typed position does not move: live needs the system one
              onPressed: ready && fix != null ? () => _send(live: true) : null,
              child: Text(sst(context, 'loc_live_start')),
            ),
          ];

    final coordFields = Row(
      children: [
        Expanded(
          child: KField(
            label: sst(context, 'loc_lat'),
            child: TextField(
              key: const ValueKey('loc-lat'),
              controller: _lat,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: KField(
            label: sst(context, 'loc_lon'),
            child: TextField(
              key: const ValueKey('loc-lon'),
              controller: _lon,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
            ),
          ),
        ),
      ],
    );

    final sendOnce = FilledButton(
      key: const ValueKey('loc-send-once'),
      onPressed: ready ? () => _send(live: false) : null,
      child: Text(sst(context, 'loc_send_once')),
    );

    if (widget.desktop) {
      return Padding(
        key: const ValueKey('loc-pane'),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    sst(context, 'loc_title', {'name': widget.name}),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    status,
                    key: const ValueKey('loc-status'),
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      color: c.muted,
                      fontSize: 12.5,
                      fontFamily: kestrelMonoFamily,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 240,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: PositionView(fix: fix),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              sst(context, 'loc_desktop_hint'),
              style: TextStyle(color: c.muted, fontSize: 12.5),
            ),
            if (manual) ...[const SizedBox(height: 12), coordFields],
            const SizedBox(height: 16),
            // live sharing on one line, the one-off send under it: the
            // Ukrainian labels do not fit one row of a 640 px dialog
            Row(
              children: [
                Expanded(child: liveControls[0]),
                const SizedBox(width: 10),
                liveControls[1],
              ],
            ),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: sendOnce),
          ],
        ),
      );
    }

    return Stack(
      key: const ValueKey('loc-pane'),
      children: [
        Positioned.fill(child: PositionView(fix: fix)),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: GlassSurface(
            frosted: true,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                sst(context, 'loc_current'),
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                status,
                                key: const ValueKey('loc-status'),
                                style: TextStyle(
                                  color: c.muted,
                                  fontSize: 12.5,
                                  fontFamily: kestrelMonoFamily,
                                ),
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          key: const ValueKey('loc-refresh'),
                          onPressed: _locating ? null : _locate,
                          child: Text(sst(context, 'loc_refresh')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    sendOnce,
                    const SizedBox(height: 14),
                    SectionTitle(sst(context, 'loc_live_title')),
                    const SizedBox(height: 8),
                    liveControls[0],
                    const SizedBox(height: 8),
                    liveControls[1],
                    const SizedBox(height: 10),
                    Text(
                      sst(context, 'loc_hint'),
                      style: TextStyle(color: c.muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The area above the sheet: the position as a pin with its accuracy
/// circle on a coordinate grid. Kestrel draws no street map (no map tiles
/// over the mesh); "Open in a map" on the card shows the place.
class PositionView extends StatelessWidget {
  const PositionView({super.key, required this.fix});

  final GeoFix? fix;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Semantics(
      label: fix?.coords,
      child: ColoredBox(
        color: c.surface2,
        child: CustomPaint(
          painter: _GridPainter(line: c.line),
          child: Center(
            child: fix == null
                ? KIcon(KIcons.place, size: 36, color: c.muted)
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.accentSoft,
                          border: Border.all(color: c.accent),
                        ),
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: c.accent,
                            border: Border.all(color: Colors.white, width: 3),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.line});

  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = line
      ..strokeWidth = 1;
    const step = 32.0;
    for (var x = (size.width / 2) % step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = (size.height / 2) % step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.line != line;
}

// --------------------------------------------------------------- the card

/// A location in a message bubble: the coordinates, how exact, when it was
/// taken, and a link that opens it in a map.
class LocationCard extends StatelessWidget {
  const LocationCard({super.key, required this.fix});

  final GeoFix fix;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final meta = [
      if (fix.accuracy > 0)
        sst(context, 'loc_accuracy', {'m': fix.accuracy.round().toString()}),
      if (fix.at.millisecondsSinceEpoch > 0)
        sst(context, 'loc_updated', {'time': _hm(fix.at.toLocal())}),
    ].join(' · ');
    return SizedBox(
      width: 240,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.accentSoft,
                ),
                child: KIcon(KIcons.place, size: 22, color: c.accentText),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sst(context, 'loc_bubble'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      fix.coords,
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 12.5,
                        fontFamily: kestrelMonoFamily,
                      ),
                    ),
                    if (meta.isNotEmpty)
                      Text(
                        meta,
                        style: TextStyle(color: c.muted, fontSize: 12),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(height: 1, thickness: 1, color: c.line),
          TextButton(
            onPressed: () =>
                launchUrl(fix.mapUri, mode: LaunchMode.externalApplication),
            style: TextButton.styleFrom(
              foregroundColor: c.accentText,
              padding: const EdgeInsets.only(top: 8),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              sst(context, 'loc_open_map'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
