import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/vault_service.dart';
import '../l10n/strings.dart';
import '../providers.dart';
import '../storage/repo.dart';
import '../platform.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'chat_screen.dart';
import 'widgets.dart';

String formatBytes(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KiB';
  return '${(b / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

String vaultStateText(Strings s, VaultState st) => switch (st) {
  VaultState.off => s.t('vault_state_off'),
  VaultState.needsKey => s.t('vault_state_needs_key'),
  VaultState.syncing => s.t('vault_state_syncing'),
  VaultState.idle => s.t('vault_state_idle'),
  VaultState.quotaFull => s.t('vault_state_quota_full'),
  VaultState.error => s.t('vault_state_error'),
};

/// Settings: state of the history sync (only shown while the bridge is on).
class VaultSettingsSection extends ConsumerWidget {
  const VaultSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final st = ref.watch(vaultStatusProvider).value;
    if (st == null) return const SizedBox.shrink();
    final names = {
      for (final d in ref.watch(bridgeDevicesProvider).value ?? const [])
        d.deviceId: d.name,
    };
    final bad =
        st.state == VaultState.error || st.state == VaultState.quotaFull;
    final syncing = st.state == VaultState.syncing;
    final small = TextStyle(color: c.muted, fontSize: 12.5, height: 1.4);
    Text line(String key, String v, {Color? color}) => Text(
      v,
      key: ValueKey(key),
      style: color == null ? small : small.copyWith(color: color),
    );
    // BridgeSettings.dc.html "Сховище чатів": state, last sync with "now",
    // then the diagnostics in small print
    return Column(
      key: const ValueKey('vault-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(s.t('vault_title')),
        const SizedBox(height: 12),
        KCardList(
          children: [
            KestrelRow(
              title: vaultStateText(s, st.state),
              subtitle: s.t('vault_usage', {
                'used': formatBytes(st.usedBytes),
                'quota': st.quotaBytes > 0 ? formatBytes(st.quotaBytes) : '?',
              }),
              leading: Icon(
                bad ? Icons.error_outline : Icons.cloud_done_outlined,
                size: 22,
                color: bad ? c.danger : c.muted,
              ),
            ),
            KestrelRow(
              title: s.t('vault_last_sync', {
                'time': st.lastSync == null
                    ? s.t('vault_never')
                    : formatTime(st.lastSync!.millisecondsSinceEpoch),
              }),
              subtitle: s.t('vault_remote_devices', {
                'n': '${st.remoteDevices}',
              }),
              trailing: OutlinedButton(
                key: const ValueKey('vault-sync-now'),
                onPressed: syncing
                    ? null
                    : () {
                        final b = ref.read(bridgeProvider);
                        unawaited(b.vault.syncNow());
                        unawaited(b.resync());
                      },
                child: Text(s.t('vault_sync_now')),
              ),
            ),
            KestrelRow(
              key: const ValueKey('vault-full-resync'),
              title: s.t('vault_full_resync'),
              onTap: syncing
                  ? null
                  : () => unawaited(ref.read(bridgeProvider).fullResync()),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              if (st.state == VaultState.needsKey) ...[
                Text(
                  s.t('vault_needs_key_help'),
                  key: const ValueKey('vault-needs-key-help'),
                  style: small.copyWith(color: c.text),
                ),
                const SizedBox(height: 6),
              ],
              line('vault-note', s.t('vault_note')),
              const SizedBox(height: 6),
              Text(
                s.t('vault_diag_title'),
                style: small.copyWith(fontWeight: FontWeight.w600),
              ),
              line(
                'vault-diag-uploaded',
                s.t('vault_diag_uploaded', {'n': '${st.uploadedBlobs}'}),
              ),
              line(
                'vault-diag-browser',
                s.t('vault_diag_browser', {
                  'sent': '${st.browserSent}',
                  'received': '${st.browserReceived}',
                }),
              ),
              if (st.downloaded.isEmpty)
                line('vault-diag-none', s.t('vault_diag_none')),
              for (final e in st.downloaded.entries)
                line(
                  'vault-diag-from-${e.key}',
                  s.t('vault_diag_downloaded', {
                    'device': names[e.key] ?? shortHash(e.key),
                    'n': '${e.value}',
                  }),
                ),
              if (st.lastError != null)
                line(
                  'vault-diag-error',
                  s.t('vault_diag_error', {'err': st.lastError!}),
                  color: c.danger,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The read-only banner of a remote history plus the reply button, shown instead
/// of the composer in a chat synced from another device.
class ReadOnlyBanner extends ConsumerWidget {
  const ReadOnlyBanner({super.key, required this.chat});
  final ChatRow chat;

  Future<void> _reply(
    BuildContext context,
    WidgetRef ref, {
    required bool bridgeOn,
  }) async {
    final peer = chat.peerHash;
    if (peer == null) return;
    final s = Strings.of(context);
    var identity = 'B';
    if (bridgeOn) {
      final picked = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(s.t('vault_reply_title'))),
              ListTile(
                key: const ValueKey('reply-as-B'),
                title: Text(
                  s.account('B', device: ref.read(ownDeviceNameProvider)),
                ),
                onTap: () => Navigator.of(ctx).pop('B'),
              ),
              ListTile(
                key: const ValueKey('reply-as-A'),
                title: Text(s.account('A')),
                onTap: () => Navigator.of(ctx).pop('A'),
              ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      identity = picked;
    }
    final target = identity == 'A'
        ? await ref.read(bridgeProvider).openAChat(peer, name: chat.title)
        : await ref.read(nodeProvider).openChat(peer, name: chat.title);
    if (!context.mounted) return;
    final id = target.chatId;
    if (id != null &&
        MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint) {
      ref.read(selectedChatProvider.notifier).select(id);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              id == null ? ChatScreen(draft: target) : ChatScreen(chatId: id),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final cs = Theme.of(context).colorScheme;
    final bridgeOn = ref.watch(bridgeConfiguredProvider).value ?? false;
    return Container(
      key: const ValueKey('readonly-banner'),
      width: double.infinity,
      color: cs.secondaryContainer,
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.t('vault_readonly', {'device': chat.remoteDeviceName ?? '?'}),
              key: const ValueKey('readonly-text'),
              style: TextStyle(color: cs.onSecondaryContainer),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                key: const ValueKey('vault-reply'),
                onPressed: () => _reply(context, ref, bridgeOn: bridgeOn),
                child: Text(s.t('vault_reply')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
