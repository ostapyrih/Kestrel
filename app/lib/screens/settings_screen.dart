import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop/desktop_settings.dart';
import '../l10n/strings.dart';
import '../lora/lora_screen.dart';
import '../notifications/notification_settings.dart';
import '../platform.dart';
import '../providers.dart';
import '../storage/database.dart';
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

/// Settings: one entry per area, each on its own page.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final name =
        ref.watch(settingProvider(SettingKeys.displayName)).value ?? '';
    final address = ref.watch(identityInfoProvider).value?.address;
    final bridge = ref.watch(bridgeModeProvider);
    final host = ref.watch(settingProvider(SettingKeys.serverHost)).value;
    final port = ref.watch(settingProvider(SettingKeys.serverPort)).value;

    void open(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));

    return Scaffold(
      appBar: AppBar(title: Text(s.t('settings'))),
      body: ListView(
        children: [
          ListTile(
            key: const ValueKey('settings-profile'),
            leading: CircleAvatar(
              child: Text(name.isEmpty ? '?' : name.characters.first),
            ),
            title: Text(name.isEmpty ? s.t('profile') : name),
            subtitle: Text(
              address == null ? s.t('st_profile_hint') : shortAddress(address),
              style: const TextStyle(fontFamily: 'JetBrainsMono'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(const ProfileScreen()),
          ),
          const Divider(height: 1),
          _Entry(
            key: const ValueKey('group-devices'),
            icon: Icons.devices_other,
            title: s.t('group_devices'),
            subtitle: s.t('group_devices_hint'),
            onTap: () => open(const MyDevicesScreen()),
          ),
          _Entry(
            key: const ValueKey('settings-network'),
            icon: Icons.lan_outlined,
            title: s.t('st_network'),
            subtitle: serverLabel(host, port),
            onTap: () => open(const NetworkSettingsScreen()),
          ),
          _Entry(
            key: const ValueKey('settings-notifications'),
            icon: Icons.notifications_outlined,
            title: s.t('st_notifications'),
            subtitle: s.t('st_notifications_hint'),
            onTap: () => open(const NotificationSettingsScreen()),
          ),
          _Entry(
            key: const ValueKey('settings-appearance'),
            icon: Icons.palette_outlined,
            title: s.t('st_appearance'),
            subtitle: s.t('st_appearance_hint'),
            onTap: () => open(const AppearanceScreen()),
          ),
          if (isDesktop)
            _Entry(
              key: const ValueKey('settings-app'),
              icon: Icons.tune,
              title: s.t('st_app'),
              subtitle: s.t('st_app_hint'),
              onTap: () => open(const AppSettingsScreen()),
            ),
          const Divider(height: 1),
          _Entry(
            key: const ValueKey('settings-bridge'),
            icon: Icons.hub_outlined,
            title: s.t('bridge'),
            subtitle: bridge ? s.t('st_bridge_on') : s.t('st_bridge_hint'),
            onTap: () => open(const BridgeSettingsScreen()),
          ),
        ],
      ),
    );
  }
}

String shortAddress(String a) =>
    a.length > 16 ? '${a.substring(0, 8)}…${a.substring(a.length - 8)}' : a;

class _Entry extends StatelessWidget {
  const _Entry({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      );
}

/// A settings page: title and padded list.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: children,
        ),
      );
}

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
    return _Page(
      title: s.t('st_network'),
      children: [
        Text(s.t('server'), style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                key: const ValueKey('server-host'),
                controller: _host,
                decoration: InputDecoration(
                  labelText: s.t('host'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('server-port'),
                controller: _port,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: s.t('port'),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const ValueKey('apply-server'),
            onPressed: () {
              final port = int.tryParse(_port.text.trim());
              if (port == null || _host.text.trim().isEmpty) return;
              ref.read(nodeProvider).setServer(_host.text, port);
            },
            child: Text(s.t('apply')),
          ),
        ),
        const Divider(height: 32),
        const LoraSettingsTile(),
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

// -------------------------------------------------------------------- app

/// Desktop: updates and the tray.
class AppSettingsScreen extends StatelessWidget {
  const AppSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => _Page(
        title: Strings.of(context).t('st_app'),
        children: const [UpdateSettingsSection(), DesktopSettingsSection()],
      );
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

  Future<void> _save() async {
    final v = _c.text.trim();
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
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('device-name'),
          controller: _c,
          decoration: InputDecoration(
            labelText: s.t('device_name'),
            helperText: s.t('device_name_hint'),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) => _save(),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            key: const ValueKey('save-device'),
            onPressed: _save,
            child: Text(s.t('save')),
          ),
        ),
      ],
    );
  }
}

// ----------------------------------------------------------------- bridge

/// The optional MeshChatX bridge: switch, setup, its devices and the vault.
class BridgeSettingsScreen extends ConsumerWidget {
  const BridgeSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final bridge = ref.watch(bridgeModeProvider);
    final configured = ref.watch(bridgeConfiguredProvider).value ?? false;
    final status = ref.watch(bridgeStatusProvider).value;
    final fbSetting =
        ref.watch(settingProvider(SettingKeys.bridgeLxmfFallback)).value;
    final ownRoles =
        ref.watch(settingProvider(SettingKeys.bridgeOwnRoles)).value ?? '';
    // default on for field devices
    final fallback =
        fbSetting == null ? ownRoles.contains('field') : fbSetting == '1';
    final text = Theme.of(context).textTheme;

    void open(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));

    return _Page(
      title: s.t('bridge'),
      children: [
        Text(s.t('bridge_note'), style: text.bodySmall),
        SwitchListTile(
          key: const ValueKey('bridge-switch'),
          contentPadding: EdgeInsets.zero,
          title: Text(s.t('bridge_enable')),
          subtitle: Text(
            configured && status != null
                ? bridgeStateText(s, status)
                : s.t('bridge_soon'),
          ),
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
              final choice = await confirmTurnOffBridge(context, queued: n);
              if (choice == null || choice == TurnOffChoice.cancel) return;
              await svc.turnOff(
                sendQueuedFromB: choice == TurnOffChoice.sendFromB,
              );
              return;
            }
            await ref.read(bridgeProvider).setEnabled(true);
          },
        ),
        if (configured && status != null)
          if (bridgeStateHelp(s, status) case final help?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                help,
                key: const ValueKey('bridge-help'),
                style: text.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ListTile(
          key: const ValueKey('bridge-setup'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.hub_outlined),
          title: Text(configured ? s.t('bridge_change') : s.t('bridge_setup')),
          onTap: () => open(const BridgeSetupScreen()),
        ),
        if (configured && bridge) ...[
          ListTile(
            key: const ValueKey('my-devices'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.devices),
            title: Text(s.t('my_devices')),
            onTap: () => open(const DevicesScreen()),
          ),
          ListTile(
            key: const ValueKey('add-device-tile'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.qr_code_2),
            title: Text(s.t('add_device')),
            onTap: () => open(const AddDeviceScreen()),
          ),
          SwitchListTile(
            key: const ValueKey('fallback-switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(s.t('bridge_fallback')),
            subtitle: Text(s.t('bridge_fallback_hint')),
            value: fallback,
            onChanged: (v) => ref.read(bridgeProvider).setFallback(v),
          ),
          const VaultSettingsSection(),
        ],
      ],
    );
  }
}
