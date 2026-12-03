import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/bridge_connection.dart';
import '../l10n/strings.dart';
import '../node/node_service.dart';
import '../providers.dart';
import '../storage/database.dart';
import '../storage/repo.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'bridge_setup_screen.dart' show canScanQr, scanQr;
import 'chat_screen.dart';
import 'chats_screen.dart' show formatChatTime, shortAddress;

/// Start a chat by pasting an LXMF address (or picking an announced peer).
class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({
    super.key,
    this.returnTarget = false,
    this.dialog = false,
  });
  final bool returnTarget;

  /// Desktop (`DesktopNewChat.dc.html`): a [KDialog] over the chat list.
  final bool dialog;

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  final _address = TextEditingController();
  final _name = TextEditingController();
  String? _error;

  /// Identity the chat starts under (only offered in bridge mode).
  String? _identity;

  @override
  void dispose() {
    _address.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<String> _lastIdentity() async {
    try {
      final v = await ref
          .read(repoProvider)
          .getSetting(SettingKeys.newChatIdentity);
      return v == 'A' ? 'A' : 'B';
    } on Object {
      return 'B';
    }
  }

  @override
  void initState() {
    super.initState();
    _lastIdentity().then((v) {
      if (mounted && _identity == null) setState(() => _identity = v);
    });
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim();
    if (t != null) setState(() => _address.text = t);
  }

  Future<void> _open() async {
    final s = Strings.of(context);
    final a = _address.text.trim();
    if (!NodeService.isValidAddress(a)) {
      setState(() => _error = s.t('invalid_address'));
      return;
    }
    final nav = Navigator.of(context);
    final bridgeMode = ref.read(bridgeModeProvider);
    final identity = bridgeMode ? (_identity ?? await _lastIdentity()) : 'B';
    if (bridgeMode) {
      try {
        await ref
            .read(repoProvider)
            .setSetting(SettingKeys.newChatIdentity, identity);
      } on Object {
        // remembering the choice is a convenience
      }
    }
    final target = await ref
        .read(nodeProvider)
        .openChat(
          a,
          name: _name.text.trim().isEmpty ? null : _name.text.trim(),
          identity: identity,
        );
    if (widget.returnTarget) {
      nav.pop(target);
      return;
    }
    nav.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => target.isDraft
            ? ChatScreen(draft: target)
            : ChatScreen(chatId: target.chatId),
      ),
    );
  }

  Future<void> _scan() async {
    final v = await scanQr(context);
    if (v == null || !mounted) return;
    // lxmf://<hash>, a bare hash or any text that carries one
    final m = RegExp(r'[0-9a-fA-F]{32}').firstMatch(v);
    setState(() {
      _address.text = (m?.group(0) ?? v.trim()).toLowerCase();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final peers = ref.watch(peersProvider).value ?? const <PeerRow>[];
    final bridgeMode = ref.watch(bridgeModeProvider);
    final identity = _identity ?? 'B';
    final upstreamDown =
        bridgeMode &&
        identity == 'A' &&
        (ref.watch(bridgeStatusProvider).value?.state !=
                BridgeState.connected ||
            ref.watch(bridgeStatusProvider).value?.detail ==
                'upstream_unavailable');
    String peerName(PeerRow p) => p.displayName?.isNotEmpty == true
        ? p.displayName!
        : shortAddress(p.hash);
    Widget peerTile(PeerRow p) => InkWell(
      key: ValueKey('peer-${p.hash}'),
      onTap: () => setState(() {
        _address.text = p.hash;
        _name.text = p.displayName ?? '';
        _error = null;
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            KestrelAvatar(name: peerName(p), size: 38),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    peerName(p),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    shortAddress(p.hash),
                    style: monoStyle(context)
                        .copyWith(fontSize: 12, color: c.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              p.hops == null
                  ? formatChatTime(s, p.lastSeen)
                  : s.t('hops_n', {'n': '${p.hops}'}),
              style: TextStyle(color: c.muted, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
    final identityField = !bridgeMode
        ? null
        : KField(
            label: s.t('new_chat_as'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KestrelSegmented<String>(
                  key: const ValueKey('new-chat-identity'),
                  keyPrefix: 'new-chat-identity',
                  values: const ['A', 'B'],
                  labels: [
                    s.account('A'),
                    s.account('B', device: ref.watch(ownDeviceNameProvider)),
                  ],
                  selected: identity,
                  onChanged: (v) => setState(() => _identity = v),
                ),
                if (upstreamDown)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      s.t('new_chat_a_queued'),
                      key: const ValueKey('new-chat-a-queued'),
                      style: TextStyle(color: c.muted, fontSize: 13),
                    ),
                  ),
              ],
            ),
          );
    final addressField = KField(
      label: s.t('address'),
      child: TextField(
        key: const ValueKey('address-field'),
        controller: _address,
        autofocus: widget.dialog,
        style: monoStyle(context).copyWith(fontSize: widget.dialog ? 14 : 15),
        decoration: InputDecoration(
          hintText: s.t('address_hint'),
          errorText: _error,
        ),
        onChanged: (_) => setState(() => _error = null),
        onSubmitted: (_) => _open(),
      ),
    );
    final nameField = KField(
      label: s.t('name_optional'),
      child: TextField(
        key: const ValueKey('name-field'),
        controller: _name,
        style: const TextStyle(fontSize: 15),
        decoration: InputDecoration(hintText: s.t('name_hint')),
        onSubmitted: (_) => _open(),
      ),
    );
    if (widget.dialog) {
      return KDialog(
        key: const ValueKey('new-chat-dialog'),
        title: s.t('new_chat'),
        actions: [
          OutlinedButton(
            key: const ValueKey('new-chat-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            key: const ValueKey('open-chat'),
            onPressed: _open,
            child: Text(s.t('open_chat')),
          ),
        ],
        children: [
          addressField,
          nameField,
          ?identityField,
          if (peers.isNotEmpty) ...[
            SectionTitle(s.t('recently_heard')),
            KCardList(
              color: c.surface2,
              children: [for (final p in peers.take(5)) peerTile(p)],
            ),
          ],
        ],
      );
    }
    final children = <Widget>[
      addressField,
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('address-paste'),
              onPressed: _paste,
              child: Text(s.t('paste')),
            ),
          ),
          if (canScanQr) ...[
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('address-scan'),
                onPressed: _scan,
                child: Text(s.t('scan_qr')),
              ),
            ),
          ],
        ],
      ),
      nameField,
      ?identityField,
      FilledButton(
        key: const ValueKey('open-chat'),
        onPressed: _open,
        child: Text(s.t('open_chat')),
      ),
      SectionTitle(s.t('heard_nearby')),
      if (peers.isEmpty)
        Text(
          s.t('known_peers_empty'),
          style: TextStyle(color: c.muted, fontSize: 13, height: 1.45),
        )
      else
        KCardList(children: [for (final p in peers) peerTile(p)]),
    ];
    return Scaffold(
      body: Column(
        children: [
          TopBarNav(title: s.t('new_chat')),
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  children: [
                    for (final (i, w) in children.indexed) ...[
                      if (i > 0) const SizedBox(height: 14),
                      w,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
