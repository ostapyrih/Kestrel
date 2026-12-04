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

/// The LoRa tab (`Lora.dc.html`, `DesktopLora.dc.html`): the RNode state
/// card with the on switch and live numbers, and the radio channel. On a
/// phone the channel opens its own page (`LoraChannel.dc.html`); on desktop
/// it is edited in place.
class LoraScreen extends ConsumerWidget {
  const LoraScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(loraControllerProvider);
    final v = ref.watch(loraViewProvider).value ?? c.view;
    final desktop = SettingsPage.isDesktopPane(context);
    if (desktop) return _DesktopLora(view: v);
    return Scaffold(
      appBar: TopBarNav(title: lt(context, 'lora_title')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          _StatusCard(view: v),
          const SizedBox(height: 12),
          _ChannelCard(
            settings: v.settings,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LoraChannelScreen(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _SmallPrint(view: v),
        ],
      ),
    );
  }
}

class _DesktopLora extends StatelessWidget {
  const _DesktopLora({required this.view});
  final LoraView view;

  @override
  Widget build(BuildContext context) {
    final s = view.settings;
    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.fromLTRB(36, 28, 36, 28),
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
                _stateLine(context, view),
                key: const ValueKey('lora-state'),
                dot: true,
                tone: view.connected ? ChipTone.lora : ChipTone.plain,
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                key: const ValueKey('lora-pick-device'),
                onPressed: () => changeLoraDevice(context, view),
                child: Text(_pickLabel(context, s)),
              ),
              const SizedBox(width: 12),
              _EnableSwitch(view: view),
            ],
          ),
          if (_errorOf(view) case final e?) ...[
            const SizedBox(height: 8),
            _ErrorText(e),
          ],
          const SizedBox(height: 18),
          _StatGrid(view: view, columns: 4),
          const SizedBox(height: 18),
          const _ChannelForm(desktop: true),
          const SizedBox(height: 14),
          _SmallPrint(view: view),
        ],
      ),
    );
  }
}

/// Phone: Settings-style page with the channel parameters.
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

/// The on switch: off at once; on picks a device first if there is none and
/// asks to acknowledge the local regulations once.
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
    final ok = await showKDialog<bool>(
      context,
      (ctx) => KDialog(
        key: const ValueKey('lora-regs-dialog'),
        title: lt(ctx, 'lora_regs_title'),
        actions: [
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
        children: [Text(lt(ctx, 'lora_regs_body'))],
      ),
    );
    if (ok != true) return;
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

String _stateLine(BuildContext context, LoraView v) {
  final s = v.settings;
  if (!(s.hasDevice && s.enabled)) return lt(context, 'lora_subtitle_off');
  final key = switch (v.state) {
    InterfaceState.online => 'lora_state_online',
    InterfaceState.connecting => 'lora_state_connecting',
    InterfaceState.offline => 'lora_state_offline',
  };
  return '${s.deviceName ?? s.deviceId} · ${lt(context, key)}';
}

String _pickLabel(BuildContext context, LoraSettings s) => s.hasDevice
    ? lt(context, 'lora_change_device')
    : lt(context, s.kind == LoraKind.ble ? 'lora_pick_ble' : 'lora_pick_usb');

String? _errorOf(LoraView v) =>
    v.status?.error != null && !v.connected ? v.status!.error : null;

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

class _EnableSwitch extends StatelessWidget {
  const _EnableSwitch({required this.view});
  final LoraView view;

  @override
  Widget build(BuildContext context) => Semantics(
    label: lt(context, 'lora_enable'),
    child: Switch(
      key: const ValueKey('lora-enable'),
      value: view.settings.enabled,
      onChanged: (on) => toggleLora(context, view, on),
    ),
  );
}

/// The top card of `Lora.dc.html`: a LoRa dot, the state, the device (tap
/// to change it), the switch and the numbers.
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
                        _stateLine(context, view),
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
              _EnableSwitch(view: view),
            ],
          ),
          if (error != null) ...[const SizedBox(height: 8), _ErrorText(error)],
          if (view.connected && view.status != null) ...[
            const SizedBox(height: 12),
            _StatGrid(view: view, columns: 2, inCard: true),
          ],
        ],
      ),
    );
  }
}

/// The live numbers as tiles: 2 per row inside the phone card, 4 cards per
/// row on desktop.
class _StatGrid extends StatelessWidget {
  const _StatGrid({
    required this.view,
    required this.columns,
    this.inCard = false,
  });
  final LoraView view;
  final int columns;
  final bool inCard;

  List<(String, String)> _stats(BuildContext context) {
    final st = view.status;
    if (st == null || !view.connected) return const [];
    final s = view.settings;
    final rows = <(String, String)>[];
    if (st.firmware != null) {
      rows.add((lt(context, 'lora_firmware'), st.firmware!));
    }
    if (st.platform != null) {
      rows.add((lt(context, 'lora_platform'), st.platform!));
    }
    if (st.reportedTxPower != null) {
      rows.add((
        lt(context, 'lora_txpower_used'),
        lt(context, 'lora_dbm', {'v': '${st.reportedTxPower}'}),
      ));
    }
    final cfg = s.config;
    final bitrate = st.bitrate > 0 ? st.bitrate : cfg.bitrate;
    rows.add((
      lt(context, 'lora_bitrate'),
      lt(context, 'lora_bitrate_value', {'v': bitrate.toStringAsFixed(0)}),
    ));
    rows.add((
      lt(context, 'lora_airtime_packet'),
      lt(context, 'lora_airtime_value', {
        's': RNodeInterface.airtimeOf(500, cfg).toStringAsFixed(1),
      }),
    ));
    if (st.airtimeShort != null) {
      rows.add((
        lt(context, 'lora_airtime_used'),
        lt(context, 'lora_airtime_used_value', {
          'short': st.airtimeShort!.toStringAsFixed(1),
          'long': (st.airtimeLong ?? 0).toStringAsFixed(1),
        }),
      ));
    }
    if (st.channelLoadShort != null) {
      // like a load average: short and long window
      rows.add((
        lt(context, 'lora_channel_load'),
        lt(context, 'lora_airtime_used_value', {
          'short': st.channelLoadShort!.toStringAsFixed(1),
          'long': (st.channelLoadLong ?? 0).toStringAsFixed(1),
        }),
      ));
    }
    if (st.noiseFloor != null) {
      rows.add((
        lt(context, 'lora_noise_floor'),
        lt(context, 'lora_dbm', {'v': '${st.noiseFloor}'}),
      ));
    }
    if (st.batteryPercent != null) {
      final state = st.batteryState;
      final drain = st.batteryDrainPerHour;
      final parts = <String>[
        '${st.batteryPercent} %',
        if (state != null) lt(context, 'lora_battery_$state'),
        if (drain != null)
          lt(context, 'lora_battery_drain', {
            'v': drain.toStringAsFixed(1),
            'h': drain > 0
                ? (st.batteryPercent! / drain).toStringAsFixed(1)
                : '–',
          }),
      ];
      rows.add((lt(context, 'lora_battery'), parts.join(' · ')));
    }
    if (st.temperature != null) {
      rows.add((
        lt(context, 'lora_temperature'),
        lt(context, 'lora_celsius', {'v': '${st.temperature}'}),
      ));
    }
    rows.add((
      lt(context, 'lora_last_packet'),
      st.rssi == null && st.snr == null
          ? lt(context, 'lora_last_packet_none')
          : lt(context, 'lora_rssi_snr', {
              'rssi': '${st.rssi ?? '–'}',
              'snr': st.snr?.toStringAsFixed(2) ?? '–',
            }),
    ));
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final stats = _stats(context);
    if (stats.isEmpty) return const SizedBox.shrink();
    final gap = inCard ? 8.0 : 12.0;
    return LayoutBuilder(
      builder: (context, box) {
        final w = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value) in stats)
              Container(
                width: w,
                padding: inCard
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
                    : const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: inCard ? c.field : c.surface,
                  border: inCard ? null : Border.all(color: c.line),
                  borderRadius: BorderRadius.circular(inCard ? 14 : 20),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(color: c.muted, fontSize: 12)),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: inCard
                          ? const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            )
                          : TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: c.lora,
                              fontFamily: kestrelMonoFamily,
                            ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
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
                      lt(context, 'lora_mhz', {'v': _mhz(s.frequency)}),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      lt(context, 'lora_channel_sub', {
                        'bw': _khz(s.bandwidth),
                        'sf': '${s.spreadingFactor}',
                        'cr': '${s.codingRate}',
                        'duty': _trim(s.airtimeLimit),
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

class _SmallPrint extends StatelessWidget {
  const _SmallPrint({required this.view});
  final LoraView view;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(
      lt(context, 'lora_large_hint', {
        'kb': '${const LxmRouterConfig().slowInterfaceMaxResource ~/ 1024}',
      }),
      style: TextStyle(
        color: KestrelColors.of(context).muted,
        fontSize: 13,
        height: 1.4,
      ),
    ),
  );
}

// ------------------------------------------------------------------ channel

/// `LoraChannel.dc.html`: presets with a check, the parameters, the legal
/// power hint, the regulations link and "Зберегти". On desktop the presets
/// and the parameters sit side by side (`DesktopLora.dc.html`).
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

    final presets = KCardList(
      key: const ValueKey('lora-preset'),
      children: [
        for (final p in [...LoraPreset.all.map((p) => p.id), LoraPreset.custom])
          KestrelRow(
            key: ValueKey('lora-preset-$p'),
            leading: _Check(
              on: _preset == p,
              key: ValueKey(_preset == p ? 'preset-picked-$p' : 'preset-$p'),
            ),
            title: lt(context, 'lora_preset_$p'),
            onTap: p == LoraPreset.custom
                ? () => setState(() => _preset = p)
                : () => _pickPreset(s, p),
            trailing: const SizedBox.shrink(),
          ),
      ],
    );

    Widget pair(Widget a, Widget b) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: a),
        const SizedBox(width: 10),
        Expanded(child: b),
      ],
    );
    final params = Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _input('lora-frequency', 'lora_frequency', _freq, 'frequency'),
          const SizedBox(height: 10),
          pair(
            _input('lora-bandwidth', 'lora_bandwidth', _bw, 'bandwidth'),
            _dropdown('lora-sf', 'lora_sf', _sf, [
              for (var i = 5; i <= 12; i++) (i, 'SF$i'),
            ], (x) => _sf = x),
          ),
          const SizedBox(height: 10),
          pair(
            _dropdown('lora-cr', 'lora_cr', _cr, [
              for (var i = 5; i <= 8; i++) (i, '4/$i'),
            ], (x) => _cr = x),
            _input('lora-txpower', 'lora_txpower', _txp, 'txPower'),
          ),
          const SizedBox(height: 10),
          _input('lora-duty', 'lora_duty', _duty, 'longAirtimeLimit'),
        ],
      ),
    );

    final flow = KCardList(
      children: [
        KestrelRow(
          title: lt(context, 'lora_flow'),
          subtitle: lt(context, 'lora_flow_hint'),
          trailing: Switch(
            key: const ValueKey('lora-flow'),
            value: _flow,
            onChanged: (x) => setState(() => _flow = x),
          ),
        ),
      ],
    );

    final txp = _txpHint();
    final notes = <Widget>[
      if (txp != null)
        Text(txp, key: const ValueKey('lora-txp-hint'), style: hint),
      Text(
        lt(context, 'lora_warning_short'),
        key: const ValueKey('lora-warning'),
        style: hint.copyWith(color: c.danger),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          key: const ValueKey('lora-regs-link'),
          onTap: () => showKDialog<void>(
            context,
            (ctx) => KDialog(
              title: lt(ctx, 'lora_regs_title'),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(lt(ctx, 'lora_ok')),
                ),
              ],
              children: [
                Text(lt(ctx, 'lora_regs_body')),
                Text(
                  lt(ctx, 'lora_preset_source'),
                  style: TextStyle(color: c.muted, fontSize: 13),
                ),
              ],
            ),
          ),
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
      ),
    ];

    final save = FilledButton(
      key: const ValueKey('lora-apply'),
      onPressed: () => _apply(v),
      child: Text(lt(context, 'lora_apply')),
    );

    List<Widget> spaced(List<Widget> ws, double gap) => [
      for (final (i, w) in ws.indexed) ...[if (i > 0) SizedBox(height: gap), w],
    ];

    if (widget.desktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: spaced([
                SectionTitle(lt(context, 'lora_presets')),
                presets,
                flow,
              ], 10),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: spaced([
                SectionTitle(lt(context, 'lora_params')),
                params,
                ...notes,
                Align(alignment: Alignment.centerRight, child: save),
              ], 10),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: spaced([
        SectionTitle(lt(context, 'lora_presets')),
        presets,
        SectionTitle(lt(context, 'lora_params')),
        params,
        flow,
        ...notes,
        save,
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
