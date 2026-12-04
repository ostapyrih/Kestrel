import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reticulum/reticulum.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'lora_model.dart';
import 'lora_providers.dart';
import 'lora_service.dart';
import 'lora_strings.dart';

String _trim(double v) {
  var s = v.toStringAsFixed(6);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return s;
}

String _mhz(int hz) => _trim(hz / 1e6);
String _khz(int hz) => _trim(hz / 1e3);

bool _uk(BuildContext context) =>
    Localizations.localeOf(context).languageCode != 'en';

/// A number as people read it: a decimal comma in Ukrainian, a real minus.
String _num(BuildContext context, String s) {
  var r = _uk(context) ? s.replaceAll('.', ',') : s;
  if (r.startsWith('-')) r = '−${r.substring(1)}';
  return r;
}

/// "ЄС" / "США" for the frequency, or null.
String? _region(BuildContext context, int hz) {
  if ((hz >= 863000000 && hz <= 870000000) ||
      (hz >= 433050000 && hz <= 434790000)) {
    return lt(context, 'lora_region_eu');
  }
  if (hz >= 902000000 && hz <= 928000000) return lt(context, 'lora_region_us');
  return null;
}

/// The LoRa tab (`Lora.dc.html`, `DesktopLora.dc.html`): the RNode state
/// card with the on switch and four numbers, the channel, the map of the
/// nodes heard on the radio and their list. On a phone the channel opens
/// its own page (`LoraChannel.dc.html`); on desktop it is edited in place.
class LoraScreen extends ConsumerWidget {
  const LoraScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(loraControllerProvider);
    final v = ref.watch(loraViewProvider).value ?? c.view;
    if (SettingsPage.isDesktopPane(context)) return _DesktopLora(view: v);
    final live = v.settings.enabled && v.connected;
    return Scaffold(
      appBar: const _LoraTopBar(),
      // the cards stay put, the heard list scrolls on its own
      body: HeaderListLayout(
        card: false,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        header: [
          _StatusCard(view: v),
          _ChannelCard(
            settings: v.settings,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LoraChannelScreen(),
              ),
            ),
          ),
          if (live) _HeardMap(heard: v.heard),
        ],
        items: [
          if (live)
            for (final n in v.heard) _HeardRow(n: n),
        ],
      ),
    );
  }
}

/// `.topbar` with the `.h1` of a tab.
class _LoraTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _LoraTopBar();

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return GlassSurface(
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                lt(context, 'lora_tab'),
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopLora extends StatelessWidget {
  const _DesktopLora({required this.view});
  final LoraView view;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final s = view.settings;
    final on = s.enabled && s.hasDevice;
    final kind = lt(
      context,
      s.kind == LoraKind.ble ? 'lora_kind_ble' : 'lora_kind_usb',
    );
    final chip = !s.hasDevice
        ? lt(context, 'lora_no_board')
        : on && view.connected
        ? '${s.deviceName ?? s.deviceId} · $kind'
        : _stateTitle(context, view);
    final error = _errorOf(view);
    final tiles = _tiles(context, view);
    Widget card({required Widget child}) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
    // the header and the numbers stay put; the heard list and the channel
    // card fill the window and scroll on their own
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.fromLTRB(36, 28, 36, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    lt(context, 'lora_tab'),
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
                StatusChip(
                  chip,
                  key: const ValueKey('lora-pick-device'),
                  dot: on,
                  tone: on && view.connected ? ChipTone.lora : ChipTone.plain,
                  onTap: () => changeLoraDevice(context, view),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  key: const ValueKey('lora-enable'),
                  onPressed: () => toggleLora(context, view, !s.enabled),
                  child: Text(
                    lt(context, s.enabled ? 'lora_disconnect' : 'lora_connect'),
                  ),
                ),
              ],
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              _ErrorText(error),
            ],
            if (tiles.isNotEmpty) ...[
              const SizedBox(height: 18),
              Row(
                children: [
                  for (final (i, t) in tiles.indexed) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(
                      child: card(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.label,
                              style: TextStyle(color: c.muted, fontSize: 12.5),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              t.value,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: c.lora,
                                fontFamily: kestrelMonoFamily,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              t.hint,
                              style: TextStyle(color: c.muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 18),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 6,
                    child: card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(lt(context, 'lora_heard'), style: _h2),
                          const SizedBox(height: 10),
                          if (view.heard.isEmpty)
                            Text(
                              lt(context, 'lora_heard_none'),
                              style: TextStyle(color: c.muted, fontSize: 13),
                            )
                          else
                            Expanded(child: _HeardList(heard: view.heard)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 5,
                    child: card(
                      child: const SingleChildScrollView(
                        child: _ChannelForm(desktop: true),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const _h2 = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

/// Phone: the channel parameters (`LoraChannel.dc.html`).
class LoraChannelScreen extends StatelessWidget {
  const LoraChannelScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: TopBarNav(title: lt(context, 'lora_channel')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: const [_ChannelForm(desktop: false)],
    ),
  );
}

// ------------------------------------------------------------------ actions

/// On: picks a device first if there is none and asks to acknowledge the
/// local regulations once. Off: at once.
Future<void> toggleLora(BuildContext context, LoraView v, bool on) async {
  final c = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(loraControllerProvider);
  var s = v.settings;
  if (!on) {
    await c.update(s.copyWith(enabled: false));
    return;
  }
  if (!s.hasDevice) {
    final picked = await _pickDevice(context, c);
    if (picked == null) return;
    s = s.copyWith(
      kind: picked.kind,
      deviceId: picked.id,
      deviceName: picked.name,
    );
  }
  if (!s.regulationsAcknowledged) {
    if (!context.mounted) return;
    if (!await showLoraRegs(context, enabling: true)) return;
    s = s.copyWith(regulationsAcknowledged: true);
  }
  await c.update(s.copyWith(enabled: true));
}

/// Picks another RNode and stores it.
Future<void> changeLoraDevice(BuildContext context, LoraView v) async {
  final c = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(loraControllerProvider);
  final d = await _pickDevice(context, c);
  if (d == null) return;
  await c.update(
    v.settings.copyWith(kind: d.kind, deviceId: d.id, deviceName: d.name),
  );
}

/// `LoraRegs.dc.html`: the bands and their power limits. When [enabling],
/// the user accepts them (true) or cancels.
Future<bool> showLoraRegs(BuildContext context, {bool enabling = false}) async {
  final ok = await showKDialog<bool>(context, (ctx) {
    final c = KestrelColors.of(ctx);
    final rows = [
      ('869.4–869.65', 'lora_regs_eu_10', 27),
      ('863–870', 'lora_regs_eu_other', 14),
      ('433', 'lora_regs_eu', 10),
      ('902–928', 'lora_regs_us', 30),
    ];
    return KDialog(
      key: const ValueKey('lora-regs-dialog'),
      title: lt(ctx, 'lora_regs_dialog_title'),
      actions: [
        if (enabling) ...[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(lt(ctx, 'lora_cancel')),
          ),
          FilledButton(
            key: const ValueKey('lora-regs-accept'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(lt(ctx, 'lora_regs_accept')),
          ),
        ],
      ],
      children: [
        KCardList(
          color: c.surface2,
          children: [
            for (final (band, where, max) in rows)
              KestrelRow(
                title: lt(ctx, 'lora_mhz', {'v': band}),
                subtitle: lt(ctx, where),
                trailing: StatusChip('$max dBm', tone: ChipTone.lora),
              ),
          ],
        ),
        Text(
          lt(ctx, enabling ? 'lora_regs_body' : 'lora_regs_note'),
          style: TextStyle(color: c.muted, fontSize: 13, height: 1.45),
        ),
        if (!enabling)
          FilledButton(
            key: const ValueKey('lora-regs-ok'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(lt(ctx, 'lora_ok')),
          ),
      ],
    );
  });
  return ok ?? false;
}

/// `LoraDevice.dc.html` as a sheet on a phone, `DesktopLoraConnect.dc.html`
/// as a dialog on desktop.
Future<LoraDevice?> _pickDevice(BuildContext context, LoraController c) {
  if (SettingsPage.isDesktopPane(context)) {
    return showKDialog<LoraDevice>(
      context,
      (ctx) => KDialog(
        title: lt(ctx, 'lora_pick_title'),
        width: 560,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(lt(ctx, 'lora_cancel')),
          ),
        ],
        children: [_DevicePicker(controller: c)],
      ),
    );
  }
  return showModalBottomSheet<LoraDevice>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(lt(ctx, 'lora_pick_title')),
            _DevicePicker(controller: c),
          ],
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------- pieces

/// "RNode підключено" and the like.
String _stateTitle(BuildContext context, LoraView v) {
  final s = v.settings;
  if (!(s.hasDevice && s.enabled)) return lt(context, 'lora_subtitle_off');
  return lt(context, switch (v.state) {
    InterfaceState.online => 'lora_rnode_online',
    InterfaceState.connecting => 'lora_rnode_connecting',
    InterfaceState.offline => 'lora_rnode_offline',
  });
}

String? _errorOf(LoraView v) =>
    v.status?.error != null && !v.connected ? v.status!.error : null;

typedef _Tile = ({String label, String value, String hint});

/// The four numbers of `Lora.dc.html`: power, airtime, noise, battery (or
/// the speed when the board reports no battery).
List<_Tile> _tiles(BuildContext context, LoraView view) {
  final st = view.status;
  if (st == null || !view.connected) return const [];
  final s = view.settings;
  String dbm(num v) => lt(context, 'lora_dbm', {'v': _num(context, '$v')});
  final max = legalMaxTxPower(s.frequency);
  final power = st.reportedTxPower ?? s.txPower;
  final tiles = <_Tile>[
    (
      label: lt(context, 'lora_stat_power'),
      value: dbm(power),
      hint: power < s.txPower
          ? lt(context, 'lora_stat_power_capped', {'max': '$max'})
          : lt(context, 'lora_stat_power_law', {'max': '$max'}),
    ),
    (
      label: lt(context, 'lora_stat_airtime'),
      value: '${_num(context, (st.airtimeLong ?? 0).toStringAsFixed(1))} %',
      hint: lt(context, 'lora_stat_airtime_limit', {
        'v': _num(context, _trim(s.airtimeLimit)),
      }),
    ),
  ];
  if (st.noiseFloor != null) {
    final load = st.channelLoadShort ?? 0;
    tiles.add((
      label: lt(context, 'lora_stat_noise'),
      value: dbm(st.noiseFloor!),
      hint: load < 5
          ? lt(context, 'lora_stat_noise_free')
          : lt(context, 'lora_stat_noise_busy', {
              'v': _num(context, load.toStringAsFixed(0)),
            }),
    ));
  }
  if (st.batteryPercent != null) {
    final drain = st.batteryDrainPerHour;
    final state = st.batteryState;
    tiles.add((
      label: lt(context, 'lora_stat_battery'),
      value: '${st.batteryPercent} %',
      hint: drain != null && drain > 0
          ? lt(context, 'lora_stat_battery_hours', {
              'h': (st.batteryPercent! / drain).toStringAsFixed(0),
            })
          : state != null
          ? lt(context, 'lora_battery_$state')
          : '',
    ));
  }
  if (tiles.length < 4) {
    final cfg = s.config;
    final bitrate = st.bitrate > 0 ? st.bitrate : cfg.bitrate;
    tiles.add((
      label: lt(context, 'lora_stat_speed'),
      value: lt(context, 'lora_bitrate_value', {
        'v': bitrate.toStringAsFixed(0),
      }),
      hint: lt(context, 'lora_stat_speed_hint', {
        's': _num(
          context,
          RNodeInterface.airtimeOf(500, cfg).toStringAsFixed(1),
        ),
      }),
    ));
  }
  return tiles;
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.error);
  final String error;

  @override
  Widget build(BuildContext context) => Text(
    lt(context, 'lora_error', {'e': error}),
    key: const ValueKey('lora-error'),
    style: TextStyle(
      color: KestrelColors.of(context).danger,
      fontSize: 13,
      height: 1.4,
    ),
  );
}

/// The top card of `Lora.dc.html`: a LoRa dot, the state, the connection
/// and firmware (tap to change the board), the switch and the numbers.
class _StatusCard extends ConsumerWidget {
  const _StatusCard({required this.view});
  final LoraView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final s = view.settings;
    final kinds = ref.watch(loraControllerProvider).supportedKinds;
    final fw = view.connected ? view.status?.firmware : null;
    final kind = s.kind == LoraKind.ble ? 'lora_kind_ble' : 'lora_kind_usb';
    final sub = s.hasDevice
        ? [
            lt(context, kind),
            if (fw != null) lt(context, 'lora_fw_short', {'v': fw}),
            lt(context, 'lora_change_lc'),
          ].join(' · ')
        : lt(
            context,
            kinds.contains(LoraKind.usb) ? 'lora_pick_usb' : 'lora_pick_ble',
          );
    final error = _errorOf(view);
    final tiles = _tiles(context, view);
    return Container(
      key: const ValueKey('lora-status'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: view.connected ? c.lora : c.muted,
                  boxShadow: view.connected
                      ? [BoxShadow(color: c.loraSoft, spreadRadius: 4)]
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: InkWell(
                  key: const ValueKey('lora-pick-device'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => changeLoraDevice(context, view),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _stateTitle(context, view),
                        key: const ValueKey('lora-state'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(sub, style: TextStyle(color: c.muted, fontSize: 13)),
                    ],
                  ),
                ),
              ),
              Semantics(
                label: lt(context, 'lora_enable'),
                child: Switch(
                  key: const ValueKey('lora-enable'),
                  value: s.enabled,
                  onChanged: (on) => toggleLora(context, view, on),
                ),
              ),
            ],
          ),
          if (error != null) ...[const SizedBox(height: 8), _ErrorText(error)],
          if (tiles.isNotEmpty) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, box) {
                final w = (box.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in tiles)
                      Container(
                        width: w,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: c.field,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.label,
                              style: TextStyle(color: c.muted, fontSize: 12),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              t.value,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (t.hint.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                t.hint,
                                style: TextStyle(color: c.muted, fontSize: 11),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// `Lora.dc.html`: the channel summary with a "Змінити" button.
class _ChannelCard extends StatelessWidget {
  const _ChannelCard({required this.settings, required this.onTap});
  final LoraSettings settings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final s = settings;
    final region = _region(context, s.frequency);
    final freq = lt(context, 'lora_mhz', {
      'v': _num(context, _mhz(s.frequency)),
    });
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: c.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('lora-channel'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      lt(context, 'lora_channel'),
                      style: TextStyle(color: c.muted, fontSize: 12),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      region == null ? freq : '$region $freq',
                      key: const ValueKey('lora-channel-title'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      lt(context, 'lora_channel_sub', {
                        'bw': _num(context, _khz(s.bandwidth)),
                        'sf': '${s.spreadingFactor}',
                        'cr': '${s.codingRate}',
                        'duty': _num(context, _trim(s.airtimeLimit)),
                      }),
                      style: TextStyle(color: c.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: onTap,
                child: Text(lt(context, 'lora_change_device')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------- heard

String _heardName(LoraHeard h) => h.name ?? '${h.hash.substring(0, 8)}…';

String _ago(BuildContext context, DateTime at, DateTime now) {
  final d = now.difference(at);
  if (d.inMinutes < 1) return lt(context, 'lora_ago_now');
  if (d.inMinutes < 60) {
    return lt(context, 'lora_ago_min', {'n': '${d.inMinutes}'});
  }
  return lt(context, 'lora_ago_hour', {'n': '${d.inHours}'});
}

String _signal(BuildContext context, LoraHeard h) =>
    lt(context, 'lora_signal', {
      'rssi': h.rssi == null ? '–' : _num(context, '${h.rssi}'),
      'snr': h.snr == null ? '–' : _num(context, _trim(h.snr!)),
    });

String _heardCount(BuildContext context, int n) {
  if (n == 0) return lt(context, 'lora_heard_none');
  final key = n % 10 == 1 && n % 100 != 11
      ? 'lora_heard_one'
      : n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)
      ? 'lora_heard_few'
      : 'lora_heard_many';
  return lt(context, key, {'n': '$n'});
}

/// `Lora.dc.html`: a grid with this device in the middle and the heard
/// nodes around it, closer when their signal is stronger (no positions are
/// known: the direction is only a stable spread by address).
class _HeardMap extends StatelessWidget {
  const _HeardMap({required this.heard});
  final List<LoraHeard> heard;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final now = DateTime.now();
    return Semantics(
      label: lt(context, 'lora_map'),
      child: Container(
        key: const ValueKey('lora-map'),
        height: 168,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(20),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final h = box.maxHeight;
            final cx = w / 2;
            final cy = h / 2;
            Widget dot(
              double x,
              double y,
              double size,
              Color color, {
              double glow = 0,
              double opacity = 1,
            }) => Positioned(
              left: x - size / 2,
              top: y - size / 2,
              child: Opacity(
                opacity: opacity,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    boxShadow: glow > 0
                        ? [BoxShadow(color: c.accentSoft, spreadRadius: glow)]
                        : null,
                  ),
                ),
              ),
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(painter: _GridPainter(c.line)),
                ),
                for (final n in heard.take(16))
                  () {
                    final a =
                        int.parse(n.hash.substring(0, 4), radix: 16) /
                        0xFFFF *
                        2 *
                        math.pi;
                    final r = (((n.rssi ?? -110).abs() - 60) / 70).clamp(
                      0.3,
                      1.0,
                    );
                    final old = now.difference(n.at).inMinutes >= 15;
                    return dot(
                      cx + math.cos(a) * r * (cx - 16),
                      cy + math.sin(a) * r * (cy - 16),
                      10,
                      c.lora,
                      opacity: old ? 0.5 : 1,
                    );
                  }(),
                dot(cx, cy, 14, c.accent, glow: 6),
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: GlassSurface(
                    borderRadius: BorderRadius.circular(999),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Text(
                        _heardCount(context, heard.length),
                        key: const ValueKey('lora-heard-count'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 28) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = 0.0; y < size.height; y += 28) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.color != color;
}

/// One heard node: name, signal, how long ago.
class _HeardRow extends StatelessWidget {
  const _HeardRow({required this.n, this.avatars = false});
  final LoraHeard n;

  /// Desktop (`DesktopLora.dc.html`): an avatar, the signal under the name.
  final bool avatars;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final now = DateTime.now();
    return Padding(
      key: ValueKey('lora-heard-${n.hash}'),
      padding: EdgeInsets.symmetric(horizontal: 4, vertical: avatars ? 10 : 9),
      child: avatars
          ? Row(
              children: [
                KestrelAvatar(name: _heardName(n), size: 34, lora: true),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _heardName(n),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        _signal(context, n),
                        style: TextStyle(
                          color: c.muted,
                          fontSize: 13,
                          fontFamily: kestrelMonoFamily,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  _ago(context, n.at, now),
                  style: TextStyle(color: c.muted, fontSize: 12),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    _heardName(n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Text(
                  _signal(context, n),
                  style: TextStyle(color: c.muted, fontSize: 13),
                ),
                SizedBox(
                  width: 54,
                  child: Text(
                    _ago(context, n.at, now),
                    textAlign: TextAlign.right,
                    style: TextStyle(color: c.lora, fontSize: 13),
                  ),
                ),
              ],
            ),
    );
  }
}

/// The heard nodes, scrolling on their own (desktop card).
class _HeardList extends StatelessWidget {
  const _HeardList({required this.heard});
  final List<LoraHeard> heard;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return ListView.separated(
      key: const ValueKey('lora-heard-list'),
      padding: EdgeInsets.zero,
      itemCount: heard.length,
      separatorBuilder: (_, _) =>
          Divider(height: 1, thickness: 1, color: c.line),
      itemBuilder: (_, i) => _HeardRow(n: heard[i], avatars: true),
    );
  }
}

// ------------------------------------------------------------------ channel

/// `LoraChannel.dc.html`: presets with a check, the parameters, the legal
/// power hint, the regulations link and "Зберегти". On desktop it is the
/// "Канал" card of `DesktopLora.dc.html`: presets as chips, the fields
/// three in a row.
class _ChannelForm extends ConsumerStatefulWidget {
  const _ChannelForm({required this.desktop});
  final bool desktop;

  @override
  ConsumerState<_ChannelForm> createState() => _ChannelFormState();
}

class _ChannelFormState extends ConsumerState<_ChannelForm> {
  final _freq = TextEditingController();
  final _bw = TextEditingController();
  final _txp = TextEditingController();
  final _duty = TextEditingController();
  int _sf = 8;
  int _cr = 5;
  bool _flow = false;
  String _preset = LoraPreset.reticulumEu.id;
  Map<String, String> _errors = {};
  bool _loaded = false;

  @override
  void dispose() {
    _freq.dispose();
    _bw.dispose();
    _txp.dispose();
    _duty.dispose();
    super.dispose();
  }

  void _fill(LoraSettings s) {
    _freq.text = _mhz(s.frequency);
    _bw.text = _khz(s.bandwidth);
    _txp.text = '${s.txPower}';
    _duty.text = _trim(s.airtimeLimit);
    _sf = s.spreadingFactor;
    _cr = s.codingRate;
    _flow = s.flowControl;
    _preset = s.presetId;
  }

  /// The radio fields as settings, or null (with [_errors] set) if a field
  /// is not a number or out of range.
  LoraSettings? _draft(LoraSettings base, String lang) {
    final errors = <String, String>{};
    final f = double.tryParse(_freq.text.trim().replaceAll(',', '.'));
    final b = double.tryParse(_bw.text.trim().replaceAll(',', '.'));
    final p = int.tryParse(_txp.text.trim());
    final dc = double.tryParse(_duty.text.trim().replaceAll(',', '.'));
    if (dc == null) errors['longAirtimeLimit'] = ltFor(lang, 'lora_err_number');
    if (f == null) errors['frequency'] = ltFor(lang, 'lora_err_number');
    if (b == null) errors['bandwidth'] = ltFor(lang, 'lora_err_number');
    if (p == null) errors['txPower'] = ltFor(lang, 'lora_err_number');
    final next = base.copyWith(
      frequency: f == null ? null : (f * 1e6).round(),
      bandwidth: b == null ? null : (b * 1e3).round(),
      txPower: p,
      airtimeLimit: dc,
      spreadingFactor: _sf,
      codingRate: _cr,
      flowControl: _flow,
    );
    for (final k in next.validate()) {
      errors.putIfAbsent(k, () => ltFor(lang, 'lora_err_$k'));
    }
    setState(() => _errors = errors);
    return errors.isEmpty ? next : null;
  }

  Future<void> _apply(LoraView v) async {
    final lang = Localizations.localeOf(context).languageCode;
    final next = _draft(v.settings, lang);
    if (next == null) return;
    await ref.read(loraControllerProvider).update(next);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(lt(context, 'lora_applied'))));
  }

  void _pickPreset(LoraSettings s, String id) => setState(() {
    _errors = {};
    for (final p in LoraPreset.all) {
      if (p.id == id) _fill(s.withPreset(p).copyWith(flowControl: _flow));
    }
    _preset = id;
  });

  /// The legal maximum for the frequency in the form, and a warning when the
  /// power field is above it.
  String? _txpHint() {
    final f = double.tryParse(_freq.text.trim().replaceAll(',', '.'));
    if (f == null) return null;
    final max = legalMaxTxPower((f * 1e6).round());
    final p = int.tryParse(_txp.text.trim());
    return lt(
      context,
      p != null && p > max ? 'lora_txpower_over' : 'lora_txpower_hint',
      {'max': '$max'},
    );
  }

  Widget _input(
    String key,
    String label,
    TextEditingController ctl,
    String errKey,
  ) => KField(
    label: lt(context, label),
    child: TextField(
      key: ValueKey(key),
      controller: ctl,
      style: TextStyle(fontFamily: kestrelMonoFamily),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() => _preset = LoraPreset.custom),
      decoration: InputDecoration(errorText: _errors[errKey], errorMaxLines: 2),
    ),
  );

  Widget _dropdown(
    String key,
    String label,
    int value,
    List<(int, String)> items,
    ValueChanged<int> onChanged,
  ) => KField(
    label: lt(context, label),
    child: KeyedSubtree(
      key: ValueKey(key),
      child: DropdownButtonFormField<int>(
        key: ValueKey('$key-$value'),
        isExpanded: true,
        initialValue: value,
        style: TextStyle(
          fontFamily: kestrelMonoFamily,
          color: KestrelColors.of(context).text,
        ),
        items: [
          for (final (v, t) in items)
            DropdownMenuItem(value: v, child: Text(t)),
        ],
        onChanged: (x) {
          if (x == null) return;
          setState(() {
            onChanged(x);
            _preset = LoraPreset.custom;
          });
        },
      ),
    ),
  );

  String _presetSub(LoraPreset p) =>
      '${_mhz(p.frequency)} · ${_khz(p.bandwidth)} kHz · '
      'SF${p.spreadingFactor} · CR 4/${p.codingRate}';

  @override
  Widget build(BuildContext context) {
    final ctl = ref.watch(loraControllerProvider);
    final v = ref.watch(loraViewProvider).value ?? ctl.view;
    if (!_loaded) {
      _loaded = true;
      _fill(v.settings);
    }
    final c = KestrelColors.of(context);
    final s = v.settings;
    final hint = TextStyle(color: c.muted, fontSize: 13, height: 1.4);
    final ids = [...LoraPreset.all.map((p) => p.id), LoraPreset.custom];
    void tapPreset(String id) => id == LoraPreset.custom
        ? setState(() => _preset = id)
        : _pickPreset(s, id);

    final presets = widget.desktop
        ? Wrap(
            key: const ValueKey('lora-preset'),
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final id in ids)
                StatusChip(
                  lt(context, 'lora_pname_$id'),
                  key: ValueKey(
                    _preset == id ? 'preset-picked-$id' : 'lora-preset-$id',
                  ),
                  tone: _preset == id ? ChipTone.accent : ChipTone.plain,
                  onTap: () => tapPreset(id),
                ),
            ],
          )
        : KCardList(
            key: const ValueKey('lora-preset'),
            children: [
              for (final id in ids)
                KestrelRow(
                  key: ValueKey('lora-preset-$id'),
                  leading: _Check(
                    on: _preset == id,
                    key: ValueKey(
                      _preset == id ? 'preset-picked-$id' : 'preset-$id',
                    ),
                  ),
                  title: lt(context, 'lora_pname_$id'),
                  subtitle: [
                    for (final p in LoraPreset.all)
                      if (p.id == id) _presetSub(p),
                  ].firstOrNull,
                  monoSubtitle: true,
                  onTap: () => tapPreset(id),
                  trailing: const SizedBox.shrink(),
                ),
            ],
          );

    Widget cols(List<Widget> ws) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, w) in ws.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: w),
        ],
      ],
    );
    final freq = _input('lora-frequency', 'lora_frequency', _freq, 'frequency');
    final bw = _input('lora-bandwidth', 'lora_bandwidth', _bw, 'bandwidth');
    final sf = _dropdown('lora-sf', 'lora_sf', _sf, [
      for (var i = 5; i <= 12; i++) (i, 'SF$i'),
    ], (x) => _sf = x);
    final cr = _dropdown('lora-cr', 'lora_cr', _cr, [
      for (var i = 5; i <= 8; i++) (i, '4/$i'),
    ], (x) => _cr = x);
    final txp = _input('lora-txpower', 'lora_txpower', _txp, 'txPower');
    final duty = _input('lora-duty', 'lora_duty', _duty, 'longAirtimeLimit');
    final fields = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widget.desktop
          ? [
              freq,
              const SizedBox(height: 10),
              cols([bw, sf, txp]),
              const SizedBox(height: 10),
              cols([cr, duty]),
            ]
          : [
              freq,
              const SizedBox(height: 10),
              cols([bw, sf]),
              const SizedBox(height: 10),
              cols([cr, txp]),
              const SizedBox(height: 10),
              duty,
            ],
    );

    final flowRow = Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lt(context, 'lora_flow'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(lt(context, 'lora_flow_hint'), style: hint),
            ],
          ),
        ),
        Switch(
          key: const ValueKey('lora-flow'),
          value: _flow,
          onChanged: (x) => setState(() => _flow = x),
        ),
      ],
    );

    final txpHint = _txpHint();
    final regsLink = Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        key: const ValueKey('lora-regs-link'),
        onTap: () => showLoraRegs(context),
        child: Text(
          lt(context, 'lora_regs_link'),
          style: TextStyle(
            color: c.accentText,
            fontSize: 13,
            decoration: TextDecoration.underline,
            decorationColor: c.accentText,
          ),
        ),
      ),
    );
    final save = FilledButton(
      key: const ValueKey('lora-apply'),
      onPressed: () => _apply(v),
      child: Text(lt(context, 'lora_apply')),
    );
    final large = Text(
      lt(context, 'lora_large_hint', {
        'kb': '${const LxmRouterConfig().slowInterfaceMaxResource ~/ 1024}',
      }),
      style: hint,
    );

    List<Widget> spaced(List<Widget> ws, double gap) => [
      for (final (i, w) in ws.indexed) ...[if (i > 0) SizedBox(height: gap), w],
    ];

    if (widget.desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: spaced([
          Text(lt(context, 'lora_channel'), style: _h2),
          presets,
          fields,
          flowRow,
          if (txpHint != null)
            Text(txpHint, key: const ValueKey('lora-txp-hint'), style: hint),
          regsLink,
          save,
        ], 12),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: spaced([
        SectionTitle(lt(context, 'lora_presets')),
        presets,
        SectionTitle(lt(context, 'lora_params')),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.line),
            borderRadius: BorderRadius.circular(20),
          ),
          child: fields,
        ),
        if (txpHint != null)
          Text(txpHint, key: const ValueKey('lora-txp-hint'), style: hint),
        regsLink,
        save,
        KCardList(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: flowRow,
            ),
          ],
        ),
        large,
      ], 12),
    );
  }
}

/// `.check` of the mockups: a round mark, filled when picked.
class _Check extends StatelessWidget {
  const _Check({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? c.accent : Colors.transparent,
        border: on ? null : Border.all(color: c.line, width: 1.5),
      ),
      child: on ? Icon(Icons.check, size: 14, color: c.onAccent) : null,
    );
  }
}

// ------------------------------------------------------------------- picker

/// BLE scan results or the serial ports present, as rows on a card.
class _DevicePicker extends StatefulWidget {
  const _DevicePicker({required this.controller});
  final LoraController controller;

  @override
  State<_DevicePicker> createState() => _DevicePickerState();
}

class _DevicePickerState extends State<_DevicePicker> {
  Stream<List<LoraDevice>>? _scan;
  List<LoraDevice> _usb = const [];

  bool get _ble => widget.controller.supportedKinds.contains(LoraKind.ble);
  bool get _usbOk => widget.controller.supportedKinds.contains(LoraKind.usb);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    setState(() {
      if (_ble) _scan = widget.controller.scanBle();
      if (_usbOk) _usb = widget.controller.listUsb();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final hint = TextStyle(color: c.muted, fontSize: 13, height: 1.4);
    Widget list(List<LoraDevice> devices, {required bool scanning}) {
      if (devices.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(
            scanning
                ? lt(context, 'lora_scanning')
                : lt(
                    context,
                    _ble ? 'lora_no_devices_ble' : 'lora_no_devices_usb',
                  ),
            style: hint,
          ),
        );
      }
      return KCardList(
        children: [
          for (final d in devices)
            KestrelRow(
              key: ValueKey('lora-device-${d.id}'),
              leading: Icon(
                d.kind == LoraKind.usb ? Icons.usb : Icons.bluetooth,
                size: 20,
                color: c.lora,
              ),
              title: d.name,
              subtitle: d.detail,
              onTap: () => Navigator.pop(context, d),
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                lt(context, _ble ? 'lora_pick_ble' : 'lora_pick_usb'),
                style: TextStyle(
                  color: c.lora,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('lora-rescan'),
              onPressed: _refresh,
              child: Text(
                lt(context, _ble ? 'lora_scan_again' : 'lora_refresh'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (!_ble && !_usbOk)
          Text(lt(context, 'lora_unsupported'), style: hint)
        else if (_ble)
          StreamBuilder<List<LoraDevice>>(
            stream: _scan,
            builder: (_, snap) => list(
              snap.data ?? const [],
              scanning: snap.connectionState != ConnectionState.done,
            ),
          )
        else
          list(_usb, scanning: false),
        const SizedBox(height: 10),
        if (_ble) ...[
          Text(lt(context, 'lora_pairing_hint'), style: hint),
          const SizedBox(height: 6),
        ],
        Text(lt(context, 'lora_firmware_hint'), style: hint),
      ],
    );
  }
}
