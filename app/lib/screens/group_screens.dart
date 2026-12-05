import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kestrel_core/kestrel_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../group/group_runtime.dart';
import '../l10n/strings.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import '../providers.dart';
import 'bridge_setup_screen.dart';
import 'settings_screen.dart' show DeviceNameField;

/// Progress of the history backfill on a freshly paired device (null while
/// no backfill runs). Polled: the runtime starts and stops with the router.
final historyBackfillProvider = StreamProvider.autoDispose<BackfillProgress?>((
  ref,
) async* {
  final node = ref.watch(nodeProvider);
  var disposed = false;
  ref.onDispose(() => disposed = true);
  Object? last = Object();
  while (!disposed) {
    final p = node.groupRuntime?.backfill.progress;
    final visible = p != null && ((p.active && !p.done) || p.issue != null)
        ? p
        : null;
    final state = visible == null
        ? null
        : (
            visible.active,
            visible.done,
            visible.applied,
            visible.total,
            visible.retries,
            visible.issue,
          );
    if (state != last) {
      last = state;
      yield visible;
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
});

/// Per-sibling sync diagnostics, polled (presence changes without a group
/// change event).
final siblingStatusProvider = StreamProvider.autoDispose<List<SiblingStatus>>((
  ref,
) async* {
  final node = ref.watch(nodeProvider);
  var disposed = false;
  ref.onDispose(() => disposed = true);
  String? last;
  while (!disposed) {
    final list = node.groupRuntime?.siblingStatus ?? const <SiblingStatus>[];
    final key = [
      for (final s in list)
        '${s.id}:${s.isOnline}:${s.heardAgoSec}:${s.viaAnnounce}:${s.announcing}:${s.pathKnown}',
    ].join('|');
    if (key != last) {
      last = key;
      yield list;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
  }
});

String _platformName(String p) => switch (p) {
  'android' => 'Android',
  'ios' => 'iOS',
  'windows' => 'Windows',
  'macos' => 'macOS',
  'linux' => 'Linux',
  _ => p,
};

/// "3 дні", "12 с": the largest whole unit of a duration in seconds.
String agoText(Strings s, int sec) {
  if (sec < 60) return s.t('ago_s', {'n': '$sec'});
  if (sec < 3600) return s.t('ago_m', {'n': '${sec ~/ 60}'});
  if (sec < 86400) return s.t('ago_h', {'n': '${sec ~/ 3600}'});
  final d = sec ~/ 86400;
  final form = d % 10 == 1 && d % 100 != 11
      ? 'one'
      : (d % 10 >= 2 && d % 10 <= 4 && (d % 100 < 12 || d % 100 > 14))
      ? 'few'
      : 'many';
  return s.t('ago_d_$form', {'n': '$d'});
}

/// "My devices" (`Devices.dc.html`, `DesktopDevices.dc.html`): the devices
/// of the group (all share one address), sync, add, join, rename, remove.
class MyDevicesScreen extends ConsumerStatefulWidget {
  const MyDevicesScreen({super.key});

  @override
  ConsumerState<MyDevicesScreen> createState() => _MyDevicesState();
}

class _MyDevicesState extends ConsumerState<MyDevicesScreen> {
  /// Desktop: the pairing card is shown under the buttons.
  bool _pairing = false;

  /// "Leave the group" is telling the other devices.
  bool _leaving = false;

  void _add(bool desktop) {
    if (desktop) {
      setState(() => _pairing = !_pairing);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const AddGroupDeviceScreen()),
    );
  }

  void _join(bool desktop) => desktop
      ? showKDialog<void>(context, (_) => const JoinGroupScreen(dialog: true))
      : Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const JoinGroupScreen()),
        );

  Future<void> _sync() async {
    final s = Strings.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await ref.read(nodeProvider).catchUp(force: true);
    messenger.showSnackBar(
      SnackBar(content: Text(s.t('group_sync_now_started'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    ref.watch(groupChangesProvider);
    // the device keys load with the node: until then there is nothing to list
    if (!ref.watch(nodeReadyProvider).hasValue) {
      return SettingsPage(
        title: s.t('group_devices'),
        children: [Text(s.t('starting'))],
      );
    }
    final node = ref.watch(nodeProvider);
    final g = node.group;
    final rt = node.groupRuntime;
    final statuses = ref.watch(siblingStatusProvider).value ?? const [];
    final bf = ref.watch(historyBackfillProvider).value;
    final desktop = SettingsPage.isDesktopPane(context);

    Widget row(GroupDevice d) {
      final own = d.id == g.ownId;
      SiblingStatus? st;
      for (final x in statuses) {
        if (x.id == d.id) st = x;
      }
      final online = own || (st?.isOnline ?? false);
      final announcer = own
          ? (rt?.isAnnouncer ?? false)
          : (st?.isOnline == true && st!.announcing);
      final ago = st?.heardAgoSec;
      final sub = [
        _platformName(d.platform),
        if (online)
          s.t('group_online')
        else if (ago != null)
          '${s.t('group_offline')} ${agoText(s, ago)}'
        else
          s.t('group_offline'),
        if (!own && online && ago != null)
          s.t(st!.viaAnnounce ? 'device_heard_ago' : 'device_synced_ago', {
            't': agoText(s, ago),
          }),
      ].join(' · ');
      // a tap opens the actions in a MenuCard under the row
      return Builder(
        key: ValueKey('group-device-menu-${d.id}'),
        builder: (anchor) => KestrelRow(
          key: ValueKey('group-device-${d.id}'),
          onTap: () => showMenuCard(
            anchor,
            key: ValueKey('group-device-actions-${d.id}'),
            width: 220,
            items: [
              MenuCardItem(
                s.t('device_rename'),
                key: const ValueKey('device-rename'),
                onTap: () => _rename(context, d),
              ),
              if (!own)
                MenuCardItem(
                  s.t('device_remove'),
                  key: const ValueKey('device-remove'),
                  danger: true,
                  onTap: () => _remove(context, d),
                ),
              if (own && g.isGroup)
                MenuCardItem(
                  s.t('group_leave'),
                  key: const ValueKey('device-leave'),
                  danger: true,
                  onTap: () => _leave(context),
                ),
            ],
          ),
          leading: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: online ? c.accent : c.muted,
              shape: BoxShape.circle,
            ),
          ),
          title: own ? '${d.name} (${s.t('device_this_short')})' : d.name,
          subtitle: sub,
          trailing: announcer
              ? StatusChip(
                  key: ValueKey('announcer-${d.id}'),
                  s.t('group_voice'),
                  tone: ChipTone.accent,
                  fontSize: 11,
                )
              : const SizedBox.shrink(),
        ),
      );
    }

    final sync = FilledButton(
      key: const ValueKey('group-sync-now'),
      onPressed: g.isGroup ? _sync : null,
      child: Text(s.t('group_sync_now')),
    );
    final add = OutlinedButton(
      key: const ValueKey('group-add'),
      onPressed: () => _add(desktop),
      child: Text(s.t('add_group_device')),
    );
    final join = OutlinedButton(
      key: const ValueKey('group-join'),
      onPressed: () => _join(desktop),
      child: Text(desktop ? s.t('join_group') : s.t('join_group_short')),
    );

    return SettingsPage(
      title: s.t('group_devices'),
      children: [
        Text(
          s.t('group_devices_hint'),
          style: TextStyle(color: c.muted, fontSize: 13, height: 1.45),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: desktop ? 420 : double.infinity,
            ),
            child: const DeviceNameField(),
          ),
        ),
        KCardList(children: [for (final d in g.devices) row(d)]),
        if (_leaving) ...[
          const RepaintBoundary(child: LinearProgressIndicator(minHeight: 2)),
          Text(
            s.t('group_leaving'),
            key: const ValueKey('group-leaving'),
            style: TextStyle(color: c.muted, fontSize: 13),
          ),
        ],
        if (bf != null && bf.active && !bf.done)
          RepaintBoundary(
            child: LinearProgressIndicator(
              key: const ValueKey('group-backfill'),
              value: bf.total > 0 ? bf.applied / bf.total : null,
              minHeight: 2,
            ),
          ),
        if (desktop)
          Wrap(spacing: 8, runSpacing: 8, children: [sync, add, join])
        else ...[
          sync,
          Row(
            children: [
              Expanded(child: add),
              const SizedBox(width: 8),
              Expanded(child: join),
            ],
          ),
        ],
        if (desktop && _pairing)
          PairingPanel(
            key: const ValueKey('group-pairing'),
            wide: true,
            onDone: () => setState(() => _pairing = false),
          ),
      ],
    );
  }

  Future<void> _rename(BuildContext context, GroupDevice d) async {
    final s = Strings.of(context);
    final c = TextEditingController(text: d.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('device_rename')),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: Text(s.t('apply')),
          ),
        ],
      ),
    );
    if (name != null) {
      await ref.read(nodeProvider).group.renameDevice(d.id, name);
    }
  }

  Future<void> _remove(BuildContext context, GroupDevice d) async {
    final s = Strings.of(context);
    final node = ref.read(nodeProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('remove-device-dialog'),
        title: Text(s.t('device_remove_title', {'name': d.name})),
        content: Text(s.t('device_remove_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.t('device_remove')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await node.removeDevice(d.id);
  }

  /// This device leaves: it is told what goes, the rest of the group keeps
  /// everything.
  Future<void> _leave(BuildContext context) async {
    final s = Strings.of(context);
    final node = ref.read(nodeProvider);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('leave-group-dialog'),
        title: Text(s.t('group_leave_title')),
        content: Text(s.t('group_leave_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            key: const ValueKey('leave-group-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.t('group_leave')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (context.mounted) setState(() => _leaving = true);
    try {
      await node.leaveGroup();
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }
}

/// Existing device, phone (`AddDevice.dc.html`): the pairing panel on a page.
class AddGroupDeviceScreen extends StatelessWidget {
  const AddGroupDeviceScreen({super.key});

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: Strings.of(context).t('add_group_device'),
    children: [PairingPanel(onDone: () => Navigator.of(context).maybePop())],
  );
}

/// A group pairing QR (invite or join request) on a white card.
Widget _groupQr(String text, double size, {required Key key}) => Container(
  // QR codes need a light background in every theme
  width: size,
  height: size,
  padding: const EdgeInsets.all(14),
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
  ),
  child: QrImageView(
    key: key,
    data: text,
    padding: EdgeInsets.zero,
    errorCorrectionLevel: QrErrorCorrectLevel.L,
    eyeStyle: const QrEyeStyle(
      eyeShape: QrEyeShape.square,
      color: Color(0xFF1D1A17),
    ),
    dataModuleStyle: const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: Color(0xFF1D1A17),
    ),
  ),
);

/// Opens a pairing window: the invite QR, and the code of the device that
/// wants to join to compare. [wide]: the desktop card of
/// `DesktopDevices.dc.html` (QR on the left, text and buttons on the right).
class PairingPanel extends ConsumerStatefulWidget {
  const PairingPanel({super.key, this.wide = false, this.onDone});

  final bool wide;
  final VoidCallback? onDone;

  @override
  ConsumerState<PairingPanel> createState() => _PairingPanelState();
}

class _PairingPanelState extends ConsumerState<PairingPanel> {
  PairingHost? _host;
  String? _error;
  bool _done = false;
  PairingRequest? _request;
  Completer<bool>? _answer;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
    // the "valid for" countdown
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _open() async {
    try {
      final h = await ref
          .read(nodeProvider)
          .startPairing(
            confirm: _confirm,
            onPaired: (_) {
              if (mounted) setState(() => _done = true);
            },
          );
      if (mounted) setState(() => _host = h);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  bool _inviting = false;

  /// Reverse pairing: scan the join request a new device (desktop) shows.
  Future<void> _scanNew() async {
    final s = Strings.of(context);
    final v = await scanQr(context);
    if (v == null || !mounted) return;
    final req = JoinRequest.parse(v);
    if (req == null) {
      setState(() => _error = s.t('pair_scan_invalid'));
      return;
    }
    setState(() {
      _inviting = true;
      _error = null;
    });
    try {
      await ref.read(nodeProvider).inviteDevice(req, confirm: _confirm);
      if (mounted) setState(() => _done = true);
      unawaited(_host?.close());
    } on PairingException catch (e) {
      if (mounted) {
        setState(() => _error = s.t('join_failed', {'error': e.error.name}));
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = s.t('join_failed', {'error': '$e'}));
    } finally {
      if (mounted) setState(() => _inviting = false);
    }
  }

  Future<bool> _confirm(PairingRequest r) {
    if (!mounted) return Future.value(false);
    final answer = Completer<bool>();
    setState(() {
      _request = r;
      _answer = answer;
    });
    return answer.future;
  }

  void _reply(bool ok) {
    _answer?.complete(ok);
    setState(() {
      _answer = null;
      _request = null;
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    if (_answer?.isCompleted == false) _answer!.complete(false);
    unawaited(_host?.close());
    super.dispose();
  }

  String? _validFor() {
    final h = _host;
    if (h == null) return null;
    final left =
        h.invite.expiresAt - DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (left <= 0) return null;
    final m = left ~/ 60;
    final sec = (left % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final text = _host?.invite.encode();
    final r = _request;
    final valid = _validFor();
    final hint = TextStyle(color: c.muted, fontSize: 13, height: 1.45);
    final lead = TextStyle(color: c.text, fontSize: 13, height: 1.45);
    const h2 = TextStyle(fontSize: 18, fontWeight: FontWeight.w600);
    final code = r == null
        ? null
        : Text(
            r.code,
            key: const ValueKey('pair-code'),
            textAlign: widget.wide ? TextAlign.start : TextAlign.center,
            style: monoStyle(
              context,
              fontSize: widget.wide ? 28 : 30,
              color: c.text,
            ).copyWith(fontWeight: FontWeight.w600, letterSpacing: 6),
          );
    final no = OutlinedButton(
      key: const ValueKey('pair-no'),
      onPressed: () => _reply(false),
      child: Text(s.t('pair_no')),
    );
    final yes = FilledButton(
      key: const ValueKey('pair-match'),
      onPressed: () => _reply(true),
      child: Text(s.t('pair_match')),
    );
    final copy = OutlinedButton(
      key: const ValueKey('group-invite-copy'),
      onPressed: text == null
          ? null
          : () => Clipboard.setData(ClipboardData(text: text)),
      child: Text(s.t('pair_copy_code')),
    );
    // a desktop shows codes and phones scan them; a Mac's camera is no
    // way to aim at a phone screen, so the desktop card has no scan button
    final scanNew = canScanQr && !widget.wide && !_done
        ? OutlinedButton(
            key: const ValueKey('pair-scan-new'),
            onPressed: _inviting ? null : _scanNew,
            child: Text(s.t(_inviting ? 'pair_inviting' : 'pair_scan_new')),
          )
        : null;
    Widget status() {
      if (_error != null) return Text(_error!, style: hint);
      if (_done) {
        return Text(
          s.t('join_done'),
          key: const ValueKey('pair-done'),
          style: lead,
        );
      }
      return const SizedBox.shrink();
    }

    BoxDecoration card({bool accent = false}) => BoxDecoration(
      color: c.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: accent ? c.accent : c.line),
    );

    if (widget.wide) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: card(accent: true),
        child: Row(
          children: [
            if (text != null && !_done) ...[
              _groupQr(text, 176, key: const ValueKey('group-invite-qr')),
              const SizedBox(width: 20),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.t('add_group_device'), style: h2),
                  const SizedBox(height: 10),
                  if (r == null) ...[
                    Text(s.t('pair_host_hint'), style: lead),
                    if (valid != null && !_done) ...[
                      const SizedBox(height: 6),
                      Text(s.t('pair_valid_for', {'t': valid}), style: hint),
                    ],
                    const SizedBox(height: 10),
                    if (!_done) copy,
                    if (scanNew != null) ...[
                      const SizedBox(height: 8),
                      scanNew,
                    ],
                  ] else ...[
                    Text(
                      s.t('pair_code_lead', {
                        'name': r.name,
                        'platform': _platformName(r.platform),
                      }),
                      style: lead,
                    ),
                    const SizedBox(height: 10),
                    code!,
                    const SizedBox(height: 10),
                    Row(children: [no, const SizedBox(width: 8), yes]),
                  ],
                  status(),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.t('pair_host_hint'), style: hint),
        const SizedBox(height: 14),
        if (text != null && !_done)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: card(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: _groupQr(
                    text,
                    196,
                    key: const ValueKey('group-invite-qr'),
                  ),
                ),
                if (valid != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    s.t('pair_valid_for', {'t': valid}),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: c.muted, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 12),
                copy,
                if (scanNew != null) ...[const SizedBox(height: 8), scanNew],
              ],
            ),
          ),
        if (r != null) ...[
          const SizedBox(height: 14),
          Container(
            key: const ValueKey('pair-confirm-card'),
            padding: const EdgeInsets.all(16),
            decoration: card(accent: true),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(s.t('pair_code_title'), style: h2),
                const SizedBox(height: 10),
                Text(
                  s.t('pair_code_lead', {
                    'name': r.name,
                    'platform': _platformName(r.platform),
                  }),
                  style: lead,
                ),
                const SizedBox(height: 10),
                code!,
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: no),
                    const SizedBox(width: 8),
                    Expanded(child: yes),
                  ],
                ),
              ],
            ),
          ),
        ],
        status(),
      ],
    );
  }
}

/// New device: paste or scan the code, compare the code, join
/// (`JoinGroup.dc.html`). Desktop: a [KDialog] over My devices.
class JoinGroupScreen extends ConsumerStatefulWidget {
  const JoinGroupScreen({super.key, this.dialog = false});

  final bool dialog;

  @override
  ConsumerState<JoinGroupScreen> createState() => _JoinState();
}

class _JoinState extends ConsumerState<JoinGroupScreen> {
  final _text = TextEditingController();
  String? _code;
  String? _message;
  bool _busy = false;
  bool _done = false;
  Completer<bool>? _answer;

  /// Reverse pairing on a desktop (or any device without a camera): the
  /// join request QR a phone of the group scans. A Mac has a camera, but a
  /// phone scanning the screen is the easy way there too.
  JoinRequestHost? _request;

  @override
  void initState() {
    super.initState();
    if (widget.dialog || !canScanQr) unawaited(_openRequest());
  }

  @override
  void dispose() {
    if (_answer?.isCompleted == false) _answer!.complete(false);
    unawaited(_request?.close());
    _text.dispose();
    super.dispose();
  }

  Future<void> _openRequest() async {
    final node = ref.read(nodeProvider);
    try {
      final h = await node.openJoinRequest(confirm: _confirmCode);
      if (!mounted) {
        await h.close();
        return;
      }
      setState(() => _request = h);
      final r = await h.result;
      if (!mounted) return;
      setState(() => _busy = true);
      await node.finishJoin(r);
      if (mounted) {
        setState(() {
          _done = true;
          _message = Strings.of(context).t('join_done');
        });
      }
    } on PairingException catch (e) {
      // cancelled: closed here (dialog gone, the code was pasted instead)
      if (mounted && e.error != PairingError.cancelled) {
        setState(
          () =>
              _message = Strings.of(context)
                  .t('join_failed', {'error': e.error.name}),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        setState(
          () =>
              _message = Strings.of(context).t('join_failed', {'error': '$e'}),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmCode(String c) {
    if (!mounted) return Future.value(false);
    final answer = Completer<bool>();
    setState(() {
      _code = c;
      _answer = answer;
    });
    return answer.future;
  }

  Future<void> _scan() async {
    final v = await scanQr(context);
    if (v != null && mounted) setState(() => _text.text = v);
  }

  void _reply(bool ok) {
    _answer?.complete(ok);
    setState(() => _answer = null);
  }

  Future<void> _join() async {
    final s = Strings.of(context);
    final invite = PairingInvite.parse(_text.text);
    if (invite == null) {
      setState(() => _message = s.t('join_invalid'));
      return;
    }
    // one way at a time: the pasted code wins over the QR
    unawaited(_request?.close());
    setState(() {
      _busy = true;
      _message = null;
      _request = null;
    });
    try {
      await ref
          .read(nodeProvider)
          .joinGroup(
            invite,
            onCode: (c) {
              if (mounted) setState(() => _code = c);
            },
            confirm: (c) {
              if (!mounted) return Future.value(false);
              final answer = Completer<bool>();
              setState(() {
                _code = c;
                _answer = answer;
              });
              return answer.future;
            },
          );
      if (mounted) {
        setState(() {
          _done = true;
          _message = s.t('join_done');
        });
      }
    } on PairingException catch (e) {
      if (mounted) {
        setState(() => _message = s.t('join_failed', {'error': e.error.name}));
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _message = s.t('join_failed', {'error': '$e'}));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final hint = TextStyle(color: c.muted, fontSize: 13, height: 1.45);
    final field = KField(
      label: s.t(
        canScanQr && !widget.dialog ? 'join_paste_label' : 'join_code_label',
      ),
      child: TextField(
        key: const ValueKey('join-text'),
        controller: _text,
        autofocus: widget.dialog,
        minLines: 3,
        maxLines: 3,
        style: monoStyle(context, fontSize: 13, color: c.text),
        decoration: const InputDecoration(hintText: 'kestrel-pair:v1:…'),
      ),
    );
    final join = FilledButton(
      key: const ValueKey('join-button'),
      onPressed: _busy || _done ? null : _join,
      child: Text(s.t('join_button')),
    );
    final codeCard = _code == null
        ? null
        : Container(
            key: const ValueKey('join-code'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: widget.dialog ? c.surface2 : c.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _answer != null ? c.accent : c.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: s.t('join_code_title')),
                      TextSpan(
                        text: _code,
                        style: monoStyle(
                          context,
                          fontSize: 18,
                          color: c.text,
                        ).copyWith(letterSpacing: 4),
                      ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.t(_answer != null ? 'join_confirm' : 'join_code_hint'),
                  style: hint,
                ),
                if (_answer != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const ValueKey('join-no'),
                          onPressed: () => _reply(false),
                          child: Text(s.t('pair_no')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('join-match'),
                          onPressed: () => _reply(true),
                          child: Text(s.t('pair_match')),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          );
    final message = _message == null
        ? null
        : Text(
            _message!,
            key: const ValueKey('join-message'),
            style: _done ? TextStyle(color: c.text, fontSize: 14) : hint,
          );
    final req = _request;
    if (widget.dialog) {
      return KDialog(
        key: const ValueKey('join-dialog'),
        title: s.t('join_group'),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(s.t(_done ? 'contact_close' : 'cancel')),
          ),
          if (!_done) join,
        ],
        children: [
          if (req != null && !_done) ...[
            Text(
              s.t('join_qr_title'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            Text(s.t('join_qr_hint'), style: hint),
            Center(
              child: _groupQr(
                req.request.encode(),
                200,
                key: const ValueKey('join-request-qr'),
              ),
            ),
            Text(s.t('join_qr_or'), style: hint),
          ] else
            Text(s.t('join_hint'), style: hint),
          field,
          ?codeCard,
          ?message,
          if (req != null && !_done) Text(s.t('join_hint'), style: hint),
        ],
      );
    }
    return SettingsPage(
      title: s.t('join_group'),
      children: [
        Text(s.t('join_hint'), style: hint),
        if (canScanQr)
          OutlinedButton(
            key: const ValueKey('join-scan'),
            onPressed: _busy ? null : _scan,
            child: Text(s.t('bridge_scan')),
          ),
        field,
        join,
        ?codeCard,
        ?message,
      ],
    );
  }
}

/// "My address": the group identity, the one synced name, "Change address".
