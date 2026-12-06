import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../desktop/desktop_settings.dart';
import '../l10n/strings.dart';
import '../node/node_service.dart' show NodeConnection;
import '../notifications/notification_settings.dart';
import '../platform.dart';
import '../providers.dart';
import '../storage/database.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import '../update/update_ui.dart';
import 'add_device_screen.dart';
import 'appearance_screen.dart';
import 'bridge_setup_screen.dart';
import 'bridge_widgets.dart';
import 'devices_screen.dart';
import 'group_screens.dart';
import 'profile_screen.dart';
import 'propagation_widgets.dart';
import 'vault_widgets.dart';

/// The areas of the settings, in hub order.
enum SettingsArea {
  profile,
  devices,
  network,
  notifications,
  appearance,
  bridge,
  about,
}

Widget settingsPage(SettingsArea a) => switch (a) {
  SettingsArea.profile => const ProfileScreen(),
  SettingsArea.devices => const MyDevicesScreen(),
  SettingsArea.network => const NetworkSettingsScreen(),
  SettingsArea.notifications => const NotificationSettingsScreen(),
  SettingsArea.appearance => const AppearanceScreen(),
  SettingsArea.bridge => const BridgeSettingsScreen(),
  SettingsArea.about => const AboutScreen(),
};

/// Settings. Phone: a hub of cards, each area on its own page. Desktop: the
/// areas on the left, the chosen page on the right.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  SettingsArea _area = SettingsArea.profile;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    if (!wide) {
      return _Hub(
        onOpen: (a) =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => settingsPage(a))),
      );
    }
    return Row(
      children: [
        SizedBox(
          width: DesktopListPane.width,
          child: _Nav(
            selected: _area,
            onSelect: (a) => setState(() => _area = a),
          ),
        ),
        Expanded(
          child: KeyedSubtree(
            key: ValueKey('settings-pane-${_area.name}'),
            child: settingsPage(_area),
          ),
        ),
      ],
    );
  }
}

/// Title and subtitle of each area for the current state.
({IconData icon, String title, String subtitle}) _areaInfo(
  BuildContext context,
  WidgetRef ref,
  SettingsArea a,
) {
  final s = Strings.of(context);
  switch (a) {
    case SettingsArea.profile:
      return (
        icon: Icons.person_outline,
        title: s.t('profile'),
        subtitle: s.t('st_profile_hint'),
      );
    case SettingsArea.devices:
      return (
        icon: Icons.devices_other,
        title: s.t('group_devices'),
        subtitle: s.t('group_devices_hint'),
      );
    case SettingsArea.network:
      final host = ref.watch(settingProvider(SettingKeys.serverHost)).value;
      final port = ref.watch(settingProvider(SettingKeys.serverPort)).value;
      return (
        icon: Icons.lan_outlined,
        title: s.t('st_network'),
        subtitle: serverLabel(host, port),
      );
    case SettingsArea.notifications:
      return (
        icon: Icons.notifications_outlined,
        title: s.t('st_notifications'),
        subtitle: s.t('st_notifications_hint'),
      );
    case SettingsArea.appearance:
      final a = ref.watch(appearanceProvider);
      return (
        icon: Icons.palette_outlined,
        title: s.t('st_appearance'),
        subtitle: s.t('theme_${a.theme.name}'),
      );
    case SettingsArea.bridge:
      return (
        icon: Icons.hub_outlined,
        title: s.t('bridge'),
        subtitle: ref.watch(bridgeModeProvider)
            ? s.t('st_bridge_on')
            : s.t('st_bridge_hint'),
      );
    case SettingsArea.about:
      final v = ref.watch(appVersionProvider).value;
      return (
        icon: Icons.info_outline,
        title: s.t('st_about'),
        subtitle: v == null ? s.t('st_about_hint') : s.t('version_n', {'v': v}),
      );
  }
}

const _hubGroups = [
  [SettingsArea.devices, SettingsArea.network],
  [SettingsArea.notifications, SettingsArea.appearance],
  [SettingsArea.bridge, SettingsArea.about],
];

/// Stable keys of the hub entries (tests, screenshots).
String _areaKey(SettingsArea a) => switch (a) {
  SettingsArea.profile => 'settings-profile',
  SettingsArea.devices => 'group-devices',
  _ => 'settings-${a.name}',
};

class _Hub extends ConsumerWidget {
  const _Hub({required this.onOpen});

  final ValueChanged<SettingsArea> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final name =
        ref.watch(settingProvider(SettingKeys.displayName)).value ?? '';
    final address = ref.watch(identityInfoProvider).value?.address;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('settings'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('settings-profile'),
              onTap: () => onOpen(SettingsArea.profile),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.accent,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        name.trim().isEmpty
                            ? '?'
                            : name.trim().characters.first.toUpperCase(),
                        style: TextStyle(
                          color: c.onAccent,
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name.trim().isEmpty ? s.t('profile') : name,
                            style: TextStyle(
                              color: c.text,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            address == null
                                ? s.t('st_profile_hint')
                                : '${shortAddress(address)} · ${s.t('st_profile_qr')}',
                            style: monoStyle(context, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: c.muted),
                  ],
                ),
              ),
            ),
          ),
          for (final group in _hubGroups) ...[
            const SizedBox(height: 12),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, a) in group.indexed) ...[
                    if (i > 0) const Divider(indent: 64),
                    Builder(
                      builder: (context) {
                        final info = _areaInfo(context, ref, a);
                        return KestrelRow(
                          key: ValueKey(_areaKey(a)),
                          leading: IconTile(info.icon),
                          title: info.title,
                          subtitle: info.subtitle,
                          onTap: () => onOpen(a),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Desktop: the list of areas.
class _Nav extends ConsumerWidget {
  const _Nav({required this.selected, required this.onSelect});

  final SettingsArea selected;
  final ValueChanged<SettingsArea> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(right: BorderSide(color: c.line)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 18, 10, 18),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Text(
              s.t('settings'),
              style: TextStyle(
                color: c.text,
                fontSize: 22,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final a in SettingsArea.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: a == selected ? c.accentSoft : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  key: ValueKey('nav-${_areaKey(a)}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onSelect(a),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _areaInfo(context, ref, a).icon,
                          size: 20,
                          color: a == selected ? c.accentText : c.muted,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _areaInfo(context, ref, a).title,
                            style: TextStyle(
                              color: a == selected ? c.accentText : c.text,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String shortAddress(String a) =>
    a.length > 16 ? '${a.substring(0, 8)}…${a.substring(a.length - 8)}' : a;

/// A settings page (kept for the pages in this file).
typedef _Page = SettingsPage;

// ---------------------------------------------------------------- network

/// Server, LoRa and mail via a propagation node.
class NetworkSettingsScreen extends ConsumerStatefulWidget {
  const NetworkSettingsScreen({super.key});

  @override
  ConsumerState<NetworkSettingsScreen> createState() => _NetworkState();
}

class _NetworkState extends ConsumerState<NetworkSettingsScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController();
  bool _loaded = false;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final h = ref.watch(settingProvider(SettingKeys.serverHost));
    final p = ref.watch(settingProvider(SettingKeys.serverPort));
    if (!_loaded && !h.isLoading && !p.isLoading) {
      _loaded = true;
      _host.text = h.value ?? defaultServerHost;
      _port.text = p.value ?? '$defaultServerPort';
    }
    final c = KestrelColors.of(context);
    final desktop = SettingsPage.isDesktopPane(context);
    final conn = ref.watch(connectionProvider).value ?? NodeConnection.offline;
    final heard = ref.watch(peerCountProvider).value ?? 0;
    void apply() {
      final port = int.tryParse(_port.text.trim());
      if (port == null || _host.text.trim().isEmpty) return;
      ref.read(nodeProvider).setServer(_host.text, port);
    }

    final host = KField(
      label: s.t('host'),
      child: TextField(
        key: const ValueKey('server-host'),
        controller: _host,
        style: const TextStyle(fontSize: 15),
      ),
    );
    final port = KField(
      label: s.t('port'),
      child: TextField(
        key: const ValueKey('server-port'),
        controller: _port,
        keyboardType: TextInputType.number,
        style: const TextStyle(fontSize: 15),
      ),
    );
    final applyButton = OutlinedButton(
      key: const ValueKey('apply-server'),
      onPressed: apply,
      child: Text(s.t('apply')),
    );
    final status = Row(
      children: [
        StatusChip(
          key: const ValueKey('server-status'),
          switch (conn) {
            NodeConnection.online => s.t('net_connected'),
            NodeConnection.connecting => s.t('chip_connecting'),
            NodeConnection.offline => s.t('chip_offline'),
          },
          dot: true,
          tone: switch (conn) {
            NodeConnection.online => ChipTone.accent,
            NodeConnection.connecting => ChipTone.plain,
            NodeConnection.offline => ChipTone.danger,
          },
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            s.t('net_heard', {'n': '$heard'}),
            key: const ValueKey('server-heard'),
            style: TextStyle(color: c.muted, fontSize: 13),
          ),
        ),
      ],
    );
    return _Page(
      title: s.t('st_network'),
      children: [
        SectionTitle(s.t('net_server')),
        if (desktop) ...[
          SettingsCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(flex: 3, child: host),
                  const SizedBox(width: 10),
                  Expanded(child: port),
                  const SizedBox(width: 10),
                  applyButton,
                ],
              ),
            ],
          ),
          status,
        ] else
          SettingsCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            children: [
              status,
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(flex: 3, child: host),
                  const SizedBox(width: 8),
                  Expanded(child: port),
                ],
              ),
              const SizedBox(height: 10),
              applyButton,
            ],
          ),
        const PropagationSettingsSection(),
      ],
    );
  }
}

// ---------------------------------------------------------- notifications

class NotificationSettingsScreen extends StatelessWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => _Page(
    title: Strings.of(context).t('st_notifications'),
    children: const [NotificationSettingsSection()],
  );
}

// ------------------------------------------------------------------ about

/// The installed version (`0.17.0`), from the platform package info.
final appVersionProvider = FutureProvider<String>(
  (ref) async => (await PackageInfo.fromPlatform()).version,
);

/// About Kestrel: version, updates and, on desktop, the tray; licences.
class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final version = ref.watch(appVersionProvider).value;
    final desktop = SettingsPage.isDesktopPane(context);
    Widget logo(double size) => Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Text(
        'K',
        style: TextStyle(
          color: c.onAccent,
          fontSize: size * 0.48,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final rns = 'Reticulum $reticulumVersion';
    // About.dc.html: centred logo; DesktopAbout.dc.html: logo and name in a row
    final header = desktop
        ? Row(
            children: [
              logo(56),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    version == null ? 'Kestrel' : 'Kestrel $version',
                    key: const ValueKey('about-version'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '$rns · ${platformName()}',
                    style: TextStyle(color: c.muted, fontSize: 13),
                  ),
                ],
              ),
            ],
          )
        : Column(
            children: [
              const SizedBox(height: 8),
              logo(72),
              const SizedBox(height: 8),
              const Text(
                'Kestrel',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                [
                  if (version != null) s.t('version_n', {'v': version}),
                  rns,
                ].join(' · '),
                key: const ValueKey('about-version'),
                style: TextStyle(color: c.muted, fontSize: 13),
              ),
            ],
          );
    final licenses = KestrelRow(
      key: const ValueKey('about-licenses'),
      title: s.t('about_licenses'),
      subtitle: 'github.com/ostapyrih/Kestrel',
      onTap: () => showLicensePage(
        context: context,
        applicationName: 'Kestrel',
        applicationVersion: version,
      ),
    );
    return SettingsPage(
      title: s.t('st_about'),
      children: [
        header,
        if (isDesktop)
          KCardList(
            children: [
              ...updateSettingsRows(context, ref),
              const CloseToTrayRow(),
              if (desktop) licenses,
            ],
          )
        else
          KCardList(
            children: [
              KestrelRow(
                title: s.t('about_updates'),
                subtitle: s.t('about_updates_mobile'),
              ),
            ],
          ),
        if (!desktop) KCardList(children: [licenses]),
      ],
    );
  }
}

// ------------------------------------------------------------------ device

/// The name of this device, shown to the other devices of the group and to
/// the MeshChatX bridge.
class DeviceNameField extends ConsumerStatefulWidget {
  const DeviceNameField({super.key});

  @override
  ConsumerState<DeviceNameField> createState() => _DeviceNameState();
}

class _DeviceNameState extends ConsumerState<DeviceNameField> {
  final _c = TextEditingController();
  bool _loaded = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// The value last loaded or saved (focus loss after Enter saves once).
  String? _saved;

  Future<void> _save() async {
    final v = _c.text.trim();
    if (v == _saved) return;
    _saved = v;
    await ref.read(bridgeProvider).setDeviceName(v);
    if (v.isEmpty) return;
    try {
      final g = ref.read(nodeProvider).group;
      await g.renameDevice(g.ownId, v);
    } on Object {
      // no device group yet
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final d = ref.watch(settingProvider(SettingKeys.deviceName));
    if (!_loaded && !d.isLoading) {
      _loaded = true;
      _c.text = d.value ?? defaultDeviceName();
      _saved = _c.text.trim();
    }
    return KField(
      label: s.t('this_device_name'),
      child: Focus(
        // saved when the field loses focus or on Enter (no save button)
        onFocusChange: (has) {
          if (!has) unawaited(_save());
        },
        child: TextField(
          key: const ValueKey('device-name'),
          controller: _c,
          style: const TextStyle(fontSize: 15),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- bridge

/// The optional MeshChatX bridge: switch, setup, its devices and the vault.
class _BridgeActions extends StatelessWidget {
  const _BridgeActions({
    required this.configured,
    required this.onSetup,
    required this.onForget,
  });
  final bool configured;
  final VoidCallback onSetup;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final desktop = SettingsPage.isDesktopPane(context);
    final setup = OutlinedButton(
      key: const ValueKey('bridge-setup'),
      onPressed: onSetup,
      child: Text(configured ? s.t('bridge_change') : s.t('bridge_setup')),
    );
    final forget = OutlinedButton(
      key: const ValueKey('bridge-forget'),
      style: OutlinedButton.styleFrom(
        foregroundColor: c.danger,
        side: BorderSide(color: c.danger),
      ),
      onPressed: onForget,
      child: Text(s.t('bridge_forget')),
    );
    if (desktop) {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [setup, if (configured) forget],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        setup,
        if (configured) ...[const SizedBox(height: 8), forget],
      ],
    );
  }
}

class BridgeSettingsScreen extends ConsumerWidget {
  const BridgeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final bridge = ref.watch(bridgeModeProvider);
    final configured = ref.watch(bridgeConfiguredProvider).value ?? false;
    final status = ref.watch(bridgeStatusProvider).value;
    final fbSetting = ref
        .watch(settingProvider(SettingKeys.bridgeLxmfFallback))
        .value;
    final ownRoles =
        ref.watch(settingProvider(SettingKeys.bridgeOwnRoles)).value ?? '';
    // default on for field devices
    final fallback = fbSetting == null
        ? ownRoles.contains('field')
        : fbSetting == '1';

    void open(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));

    final c = KestrelColors.of(context);
    final help = configured && status != null
        ? bridgeStateHelp(s, status)
        : null;
    // BridgeSettings.dc.html / DesktopBridge.dc.html
    return _Page(
      title: s.t('bridge'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            s.t('bridge_note'),
            style: TextStyle(color: c.muted, fontSize: 13, height: 1.4),
          ),
        ),
        KCardList(
          children: [
            KestrelRow(
              title: s.t('bridge_enable'),
              subtitle: configured ? null : s.t('bridge_soon'),
              trailing: Switch(
                key: const ValueKey('bridge-switch'),
                value: bridge,
                onChanged: (v) async {
                  if (v && !configured) {
                    open(const BridgeSetupScreen());
                    return;
                  }
                  if (!v) {
                    final svc = ref.read(bridgeProvider);
                    final n = await svc.queuedSendCount();
                    if (!context.mounted) return;
                    final choice = await confirmTurnOffBridge(
                      context,
                      queued: n,
                    );
                    if (choice == null || choice == TurnOffChoice.cancel) {
                      return;
                    }
                    await svc.turnOff(
                      sendQueuedFromB: choice == TurnOffChoice.sendFromB,
                    );
                    return;
                  }
                  await ref.read(bridgeProvider).setEnabled(true);
                },
              ),
            ),
            if (configured && status != null)
              KestrelRow(
                title: s.t('bridge_state'),
                subtitle: [
                  if (status.hello case final h?) ...[
                    s.t('bridge_protocol_n', {'n': '${h.protocolVersion}'}),
                    if (h.server.isNotEmpty) h.server,
                  ],
                ].join(' · '),
                trailing: StatusChip(
                  bridgeStateText(s, status),
                  key: const ValueKey('bridge-state'),
                  dot: true,
                  tone: status.connected
                      ? ChipTone.accent
                      : help != null
                      ? ChipTone.danger
                      : ChipTone.plain,
                ),
              ),
            if (configured && bridge) ...[
              KestrelRow(
                key: const ValueKey('my-devices'),
                title: s.t('my_devices'),
                onTap: () => open(const DevicesScreen()),
              ),
              KestrelRow(
                key: const ValueKey('add-device-tile'),
                title: s.t('add_device'),
                onTap: () => open(const AddDeviceScreen()),
              ),
              KestrelRow(
                title: s.t('bridge_fallback'),
                subtitle: s.t('bridge_fallback_hint'),
                trailing: Switch(
                  key: const ValueKey('fallback-switch'),
                  value: fallback,
                  onChanged: (v) => ref.read(bridgeProvider).setFallback(v),
                ),
              ),
            ],
          ],
        ),
        if (help != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              help,
              key: const ValueKey('bridge-help'),
              style: TextStyle(color: c.danger, fontSize: 13, height: 1.4),
            ),
          ),
        if (configured && bridge) const VaultSettingsSection(),
        // BridgeSettings.dc.html: full-width "connect another" + "disconnect"
        // buttons at the bottom; the desktop pane keeps them compact.
        _BridgeActions(
          configured: configured,
          onSetup: () => open(const BridgeSetupScreen()),
          onForget: () async {
            final svc = ref.read(bridgeProvider);
            final n = await svc.queuedSendCount();
            if (!context.mounted) return;
            final choice = await confirmTurnOffBridge(
              context,
              queued: n,
              forget: true,
            );
            if (choice == null || choice == TurnOffChoice.cancel) return;
            await svc.forget(
              sendQueuedFromB: choice == TurnOffChoice.sendFromB,
            );
          },
        ),
      ],
    );
  }
}
