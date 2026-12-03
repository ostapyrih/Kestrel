import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform.dart';
import '../providers.dart';
import '../storage/repo.dart' show ChatRow;
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'notification_prefs_store.dart';
import 'notification_providers.dart';
import 'notification_models.dart' show muteKey;
import 'notification_strings.dart';

/// Settings -> Notifications (`Notifications.dc.html`,
/// `DesktopNotifications.dc.html`): enable, text, sound; on Android the
/// background connection and the battery optimisation; the muted chats;
/// the honest note about iOS.
class NotificationSettingsSection extends ConsumerWidget {
  const NotificationSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final prefs = ref.watch(notificationPrefsProvider).value;
    NotificationPrefsStore store() => ref.read(notificationPrefsStoreProvider);
    final on = prefs?.enabled ?? true;
    final muted = prefs?.mutedChats ?? const <String>{};
    final chats = ref.watch(_allChatsProvider).value ?? const <ChatRow>[];
    final mutedChats = [
      for (final ch in chats)
        if (muted.contains(muteKey(ch.accountIdentity, ch.peerHash))) ch,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KCardList(
          children: [
            KestrelRow(
              title: nf(context, isDesktop ? 'n_enable_desktop' : 'n_enable'),
              subtitle: nf(
                context,
                isDesktop ? 'n_enable_hint_desktop' : 'n_enable_hint',
              ),
              trailing: Switch(
                key: const ValueKey('notif-enabled'),
                value: on,
                onChanged: (v) async {
                  await store().setFlag(NotifKeys.enabled, v);
                  if (v) {
                    await ref
                        .read(notificationSinkProvider)
                        ?.requestPermission();
                  }
                },
              ),
            ),
            KestrelRow(
              title: nf(context, 'n_content'),
              subtitle: nf(context, 'n_content_hint'),
              trailing: Switch(
                key: const ValueKey('notif-content'),
                value: prefs?.showContent ?? true,
                onChanged: on
                    ? (v) => store().setFlag(NotifKeys.content, v)
                    : null,
              ),
            ),
            KestrelRow(
              title: nf(context, isDesktop ? 'n_sound' : 'n_sound_mobile'),
              trailing: Switch(
                key: const ValueKey('notif-sound'),
                value: prefs?.sound ?? true,
                onChanged: on
                    ? (v) => store().setFlag(NotifKeys.sound, v)
                    : null,
              ),
            ),
          ],
        ),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 12),
          SectionTitle(nf(context, 'n_bg_section')),
          const SizedBox(height: 12),
          const _AndroidBackground(),
        ],
        if (mutedChats.isNotEmpty) ...[
          const SizedBox(height: 12),
          SectionTitle(nf(context, 'n_muted_section')),
          const SizedBox(height: 12),
          KCardList(
            children: [
              for (final ch in mutedChats)
                KestrelRow(
                  key: ValueKey('muted-${ch.id}'),
                  leading: KestrelAvatar(name: ch.displayTitle, size: 34),
                  title: ch.displayTitle,
                  trailing: TextButton(
                    key: ValueKey('unmute-${ch.id}'),
                    onPressed: () => store().setMuted(
                      ch.accountIdentity,
                      ch.peerHash,
                      false,
                    ),
                    child: Text(nf(context, 'n_unmute')),
                  ),
                ),
            ],
          ),
        ],
        if (Platform.isIOS) ...[
          const SizedBox(height: 12),
          Text(
            nf(context, 'n_ios_info'),
            key: const ValueKey('notif-ios-info'),
            style: TextStyle(color: c.muted, fontSize: 13, height: 1.45),
          ),
        ],
      ],
    );
  }
}

/// Every chat (the muted ones are listed by their mute key).
final _allChatsProvider = StreamProvider<List<ChatRow>>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(repo.chats);
});

class _AndroidBackground extends ConsumerStatefulWidget {
  const _AndroidBackground();

  @override
  ConsumerState<_AndroidBackground> createState() => _AndroidBackgroundState();
}

class _AndroidBackgroundState extends ConsumerState<_AndroidBackground> {
  Future<bool>? _exempt;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _exempt = ref.read(backgroundServiceProvider)?.batteryExempt();
  }

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final bg = ref.watch(runInBackgroundProvider).value ?? true;
    return KCardList(
      children: [
        KestrelRow(
          title: nf(context, 'n_background'),
          subtitle: nf(context, 'n_background_hint'),
          trailing: Switch(
            key: const ValueKey('notif-background'),
            value: bg,
            onChanged: (v) async {
              await ref
                  .read(notificationPrefsStoreProvider)
                  .setFlag(NotifKeys.background, v);
              await ref.read(backgroundModeProvider)?.apply();
            },
          ),
        ),
        FutureBuilder<bool>(
          future: _exempt,
          builder: (context, snap) {
            final ok = snap.data ?? false;
            return KestrelRow(
              key: const ValueKey('notif-battery'),
              title: nf(context, 'n_battery_row'),
              leading: null,
              subtitle: nf(context, ok ? 'n_battery_off' : 'n_battery_on'),
              subtitleColor: ok ? null : c.accentText,
              onTap: ok
                  ? null
                  : () async {
                      await ref
                          .read(backgroundServiceProvider)
                          ?.requestBatteryExemption();
                      if (mounted) setState(_refresh);
                    },
            );
          },
        ),
      ],
    );
  }
}
