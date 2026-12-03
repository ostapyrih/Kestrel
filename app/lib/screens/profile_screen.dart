import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:reticulum/reticulum.dart';

import '../l10n/strings.dart';
import '../node/node_service.dart';
import '../providers.dart';
import '../storage/database.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import '../storage/repo.dart' show shortHash;

/// Who you are on the network: name, address, public key and QR, and the
/// key itself (export, import, new address). Shared by all devices of the
/// group.
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileState();
}

class _ProfileState extends ConsumerState<ProfileScreen> {
  final _name = TextEditingController();
  bool _loaded = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _copy(String v) async {
    await Clipboard.setData(ClipboardData(text: v));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(Strings.of(context).t('copied'))));
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String ok,
    required Key okKey,
    bool warn = false,
  }) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: warn ? const Icon(Icons.warning_amber_rounded) : null,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            key: okKey,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ok),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _change() async {
    final s = Strings.of(context);
    if (!await _confirm(
      title: s.t('change_address'),
      body: s.t('change_address_body'),
      ok: s.t('change_address'),
      okKey: const ValueKey('change-address-confirm'),
    )) {
      return;
    }
    setState(() => _busy = true);
    try {
      final n = await ref.read(nodeProvider).changeAddress();
      _snack(s.t('change_address_done', {'n': '$n'}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportKey() async {
    final s = Strings.of(context);
    if (!await _confirm(
      title: s.t('export_identity_warn_title'),
      body: s.t('export_identity_warn_body'),
      ok: s.t('export_identity_warn_ok'),
      okKey: const ValueKey('export-identity-confirm'),
      warn: true,
    )) {
      return;
    }
    final node = ref.read(nodeProvider);
    final saved = await FilePicker.saveFile(
      fileName: 'kestrel-${shortHash(node.addressHex)}.rns',
      bytes: node.exportGroupKeyBytes(),
    );
    if (saved != null) _snack(s.t('export_identity_done'));
  }

  Future<void> _importKey() async {
    final s = Strings.of(context);
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return;
    final path = picked.first.path;
    if (path == null) return;
    final Identity imported;
    try {
      imported = await NodeService.parseImportedKey(
        await File(path).readAsBytes(),
      );
    } on Object {
      _snack(s.t('import_identity_invalid'));
      return;
    }
    if (!mounted) return;
    final newAddr = toHex(LXMessage.deliveryHash(imported));
    if (!await _confirm(
      title: s.t('import_identity_title'),
      body: s.t('import_identity_body', {'address': newAddr}),
      ok: s.t('import_identity'),
      okKey: const ValueKey('import-identity-confirm'),
    )) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(nodeProvider).importGroupIdentity(imported);
      _snack(s.t('import_identity_done', {'address': shortHash(newAddr)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final stored = ref.watch(settingProvider(SettingKeys.displayName));
    if (!_loaded && !stored.isLoading) {
      _loaded = true;
      _name.text = stored.value ?? '';
    }
    final info = ref.watch(identityInfoProvider);
    final desktop = SettingsPage.isDesktopPane(context);
    return SettingsPage(
      title: s.t('profile'),
      actions: [
        FilledButton(
          key: const ValueKey('save-name'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          onPressed: () => ref.read(nodeProvider).setDisplayName(_name.text),
          child: Text(s.t('save')),
        ),
      ],
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: desktop ? 420 : double.infinity,
            ),
            child: KField(
              label: s.t('profile_name'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('display-name'),
                    controller: _name,
                    style: const TextStyle(fontSize: 15),
                    onSubmitted: (v) =>
                        ref.read(nodeProvider).setDisplayName(v),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.t('display_name_hint'),
                    style: TextStyle(color: c.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
        info.when(
          data: (i) => _AddressCard(
            address: i.address,
            desktop: desktop,
            onCopyAddress: () => _copy(i.address),
            onCopyKey: () => _copy(i.publicKey),
          ),
          loading: () => Text(s.t('starting')),
          error: (e, _) => Text('$e'),
        ),
        SectionTitle(s.t('profile_key')),
        KCardList(
          children: [
            KestrelRow(
              key: const ValueKey('export-identity'),
              title: s.t('export_identity'),
              subtitle: s.t('export_key_sub'),
              trailing: const SizedBox.shrink(),
              onTap: _busy ? null : _exportKey,
            ),
            KestrelRow(
              key: const ValueKey('import-identity'),
              title: s.t('import_identity'),
              subtitle: s.t('import_key_sub'),
              trailing: const SizedBox.shrink(),
              onTap: _busy ? null : _importKey,
            ),
            KestrelRow(
              key: const ValueKey('change-address'),
              title: s.t('new_address'),
              subtitle: s.t('new_address_sub'),
              danger: true,
              trailing: const SizedBox.shrink(),
              onTap: _busy ? null : _change,
            ),
          ],
        ),
      ],
    );
  }
}

/// The address card of `Profile.dc.html` (QR on top, round copy button) and
/// `DesktopProfile.dc.html` (QR on the left, two copy buttons).
class _AddressCard extends StatelessWidget {
  const _AddressCard({
    required this.address,
    required this.desktop,
    required this.onCopyAddress,
    required this.onCopyKey,
  });

  final String address;
  final bool desktop;
  final VoidCallback onCopyAddress;
  final VoidCallback onCopyKey;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final qr = Container(
      // QR codes need a light background in every theme
      width: desktop ? 176 : 196,
      height: desktop ? 176 : 196,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Semantics(
        image: true,
        label: s.t('address_qr'),
        child: QrImageView(
          key: const ValueKey('address-qr'),
          data: 'lxmf://$address',
          padding: EdgeInsets.zero,
          eyeStyle: const QrEyeStyle(
            eyeShape: QrEyeShape.square,
            color: Color(0xFF1D1A17),
          ),
          dataModuleStyle: const QrDataModuleStyle(
            dataModuleShape: QrDataModuleShape.square,
            color: Color(0xFF1D1A17),
          ),
        ),
      ),
    );
    final label = Text(
      s.t('your_address'),
      style: TextStyle(color: c.muted, fontSize: 13),
    );
    final value = SelectableText(
      address,
      key: const ValueKey('lxmf-address'),
      style: monoStyle(context, fontSize: desktop ? 14 : 13, color: c.text),
    );
    final copyKey = OutlinedButton(
      key: const ValueKey('copy-public-key'),
      onPressed: onCopyKey,
      child: Text(s.t('copy_public_key')),
    );
    if (desktop) {
      return SettingsCard(
        padding: const EdgeInsets.all(18),
        children: [
          Row(
            children: [
              qr,
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label,
                    const SizedBox(height: 10),
                    value,
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          key: const ValueKey('copy-address'),
                          onPressed: onCopyAddress,
                          child: Text(s.t('copy_address')),
                        ),
                        copyKey,
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    }
    return SettingsCard(
      padding: const EdgeInsets.all(16),
      children: [
        Center(child: qr),
        const SizedBox(height: 12),
        label,
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: value),
            const SizedBox(width: 8),
            Material(
              color: c.surface2,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: RoundIconButton(
                key: const ValueKey('copy-address'),
                kicon: KIcons.copy,
                size: 34,
                iconSize: 16,
                outlined: false,
                tooltip: s.t('copy_address'),
                onPressed: onCopyAddress,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        copyKey,
      ],
    );
  }
}
