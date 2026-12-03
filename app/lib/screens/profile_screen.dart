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
    final stored = ref.watch(settingProvider(SettingKeys.displayName));
    if (!_loaded && !stored.isLoading) {
      _loaded = true;
      _name.text = stored.value ?? '';
    }
    final info = ref.watch(identityInfoProvider);
    final text = Theme.of(context).textTheme;
    return SettingsPage(
      title: s.t('profile'),
      children: [
        SettingsCard(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          children: [
            TextField(
              key: const ValueKey('display-name'),
              controller: _name,
              decoration: InputDecoration(
                labelText: s.t('display_name'),
                helperText: s.t('display_name_hint'),
              ),
              onSubmitted: (v) => ref.read(nodeProvider).setDisplayName(v),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey('save-name'),
                onPressed: () =>
                    ref.read(nodeProvider).setDisplayName(_name.text),
                child: Text(s.t('save')),
              ),
            ),
          ],
        ),
        SettingsCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          children: [
            Text(s.t('my_address_hint'), style: text.bodySmall),
            const SizedBox(height: 12),
            info.when(
              data: (i) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ValueRow(
                    label: s.t('your_address'),
                    value: i.address,
                    valueKey: const ValueKey('lxmf-address'),
                    onCopy: () => _copy(i.address),
                  ),
                  const SizedBox(height: 12),
                  _ValueRow(
                    label: s.t('your_public_key'),
                    value: i.publicKey,
                    valueKey: const ValueKey('public-key'),
                    onCopy: () => _copy(i.publicKey),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      // QR codes need a light background in every theme
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.all(10),
                      child: QrImageView(
                        key: const ValueKey('public-key-qr'),
                        data: i.publicKey,
                        size: 180,
                      ),
                    ),
                  ),
                ],
              ),
              loading: () => Text(s.t('starting')),
              error: (e, _) => Text('$e'),
            ),
          ],
        ),
        SettingsCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          children: [
            Text(s.t('profile_key'), style: text.titleSmall),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const ValueKey('export-identity'),
              onPressed: _busy ? null : _exportKey,
              icon: const Icon(Icons.upload_file),
              label: Text(s.t('export_identity')),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('import-identity'),
              onPressed: _busy ? null : _importKey,
              icon: const Icon(Icons.download),
              label: Text(s.t('import_identity')),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              key: const ValueKey('change-address'),
              onPressed: _busy ? null : _change,
              child: Text(s.t('change_address')),
            ),
          ],
        ),
      ],
    );
  }
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.label,
    required this.value,
    required this.onCopy,
    required this.valueKey,
  });

  final String label;
  final String value;
  final VoidCallback onCopy;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        Row(
          children: [
            Expanded(
              child: SelectableText(
                value,
                key: valueKey,
                style: monoStyle(
                  context,
                  fontSize: 12,
                  color: KestrelColors.of(context).text,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy, size: 18),
              onPressed: onCopy,
            ),
          ],
        ),
      ],
    );
  }
}
