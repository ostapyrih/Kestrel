import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../bridge/codec.dart';
import '../l10n/strings.dart';
import '../notifications/notification_providers.dart';
import '../platform.dart';
import '../providers.dart';
import '../storage/chat_target.dart';
import '../storage/repo.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'bridge_widgets.dart';
import 'chats_screen.dart' show formatChatTime, shortAddress;
import 'delete_chat.dart';
import 'propagation_widgets.dart';
import 'vault_widgets.dart';
import 'widgets.dart';

class ChatScreen extends ConsumerStatefulWidget {
  /// Opens an existing chat ([chatId]) or a draft conversation ([draft],
  /// no database row until the first message is sent).
  const ChatScreen({super.key, this.chatId, this.draft, this.onCreated})
    : assert(chatId != null || draft != null);
  final int? chatId;
  final ChatTarget? draft;
  final ValueChanged<int>? onCreated;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// The chat row; null while this is a draft (nothing stored yet).
  late int? _chatId = widget.chatId;
  late final DraftTexts _drafts;
  late final ChatFocus _focusTracker;
  int? _tracked;

  @override
  void initState() {
    super.initState();
    _focusTracker = ref.read(chatFocusProvider);
    _drafts = ref.read(draftTextsProvider.notifier);
    final d = widget.draft;
    if (_chatId == null && d != null) {
      _text.text = ref.read(draftTextsProvider)[d.draftKey] ?? '';
      _text.addListener(() {
        // unsent text lives in memory for the session only
        if (_chatId == null) _drafts.set(d.draftKey, _text.text);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final id = _chatId;
      if (id == null) return;
      _track(id);
      try {
        final repo = ref.read(repoProvider);
        // A chats: tell the bridge (it also clears the local flag first)
        unawaited(
          ref
              .read(bridgeProvider)
              .markRead(id)
              .catchError((Object _) {})
              .then((_) => repo.markRead(id)),
        );
        unawaited(ref.read(nodeProvider).publishRead(id));
      } on Object {
        // no repo (widget tests)
      }
    });
  }

  bool _loadingOlder = false;

  /// Desktop: the contact pane is open beside the conversation.
  bool _aside = false;

  Future<void> _loadOlder() async {
    final id = _chatId;
    if (id == null) return;
    setState(() => _loadingOlder = true);
    try {
      await ref.read(bridgeProvider).loadOlder(id);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(bridgeErrorText(Strings.of(context), e))),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  /// Tells the notification logic which chat is on screen (no notification
  /// for it, and its messages count as read).
  void _track(int id) {
    if (_tracked == id) return;
    if (_tracked != null) _focusTracker.closed(_tracked!);
    _tracked = id;
    _focusTracker.opened(id);
  }

  @override
  void dispose() {
    if (_tracked != null) _focusTracker.closed(_tracked!);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    final id = _chatId;
    if (id != null) {
      _text.clear();
      await ref.read(nodeProvider).sendMessage(id, t);
      return;
    }
    final d = widget.draft!;
    _text.clear();
    _drafts.set(d.draftKey, '');
    // first message: creates the chat row, message and outbox row at once
    final sent = await ref.read(nodeProvider).sendToPeer(d, t);
    if (mounted) {
      setState(() => _chatId = sent.chatId);
      _track(sent.chatId);
      widget.onCreated?.call(sent.chatId);
    }
  }

  /// Hardware keyboard: Enter / numpad Enter / Ctrl+Enter / Cmd+Enter send,
  /// Shift+Enter (and an active IME composition) fall through to the field.
  /// On-screen keyboards do not produce these key events, so their return
  /// key keeps inserting a newline.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final isEnter =
        e.logicalKey == LogicalKeyboardKey.enter ||
        e.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    if (kb.isShiftPressed && !kb.isControlPressed && !kb.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final composing = _text.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (e is KeyUpEvent) return KeyEventResult.handled;
    if (_text.text.trim().isNotEmpty) {
      unawaited(_send());
      _focus.requestFocus();
    }
    return KeyEventResult.handled;
  }

  String _draftTitle() {
    final d = widget.draft;
    if (d == null) return '';
    return (d.name != null && d.name!.isNotEmpty) ? d.name! : shortHash(d.peer);
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final id = _chatId;
    final chat = id == null ? null : ref.watch(chatProvider(id)).value;
    final msgs = id == null
        ? const AsyncValue<List<MessageRow>>.data(<MessageRow>[])
        : ref.watch(messagesProvider(id));
    final identity = chat?.accountIdentity ?? widget.draft?.identity ?? 'B';
    final isA = identity == 'A';
    final deviceNames = isA
        ? {
            for (final d
                in ref.watch(bridgeDevicesProvider).value ??
                    const <DeviceRecord>[])
              d.deviceId: d.name,
          }
        : const <String, String>{};
    // a history synced from another device: read only (vault)
    final remote = chat?.isRemote ?? (id != null && isRemoteId(id));
    final ownDevice = remote
        ? (chat?.remoteDeviceName ?? '')
        : ref.watch(ownDeviceNameProvider);
    final bridgeMode = ref.watch(bridgeModeProvider);
    final olderItem = isA && !(chat?.olderDone ?? true);
    final peer = chat?.peerHash ?? widget.draft?.peer;
    final title = chat?.displayTitle ?? _draftTitle();
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= wideLayoutBreakpoint;
    final asideFits = width >= contactPaneBreakpoint;
    final showAside = asideFits && _aside && chat?.peerHash != null;

    Future<void> afterDelete() async {
      if (ref.read(selectedChatProvider) == id) {
        ref.read(selectedChatProvider.notifier).select(null);
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }

    void openContact() {
      if (chat?.peerHash == null) return;
      if (asideFits) {
        setState(() => _aside = !_aside);
      } else {
        showContactSheet(context, chat!, onDeleted: afterDelete);
      }
    }

    final badge = !bridgeMode
        ? null
        : remote
        ? IdentityBadge(
            'B',
            key: const ValueKey('badge-remote'),
            label: s.account('B', device: chat?.remoteDeviceName),
          )
        : identity == 'A'
        ? IdentityBadge(identity)
        : null;

    final topBar = _ChatTopBar(
      title: title,
      peer: peer,
      badge: badge,
      desktop: desktop,
      onTitle: chat?.peerHash == null ? null : openContact,
      actions: [
        RoundIconButton(
          key: const ValueKey('chat-call'),
          kicon: KIcons.call,
          tooltip: s.t('call_soon'),
          onPressed: null,
          stub: true,
          iconSize: 18,
        ),
        if (desktop && chat?.peerHash != null) ...[
          const SizedBox(width: 8),
          RoundIconButton(
            key: const ValueKey('chat-info'),
            kicon: KIcons.info,
            tooltip: s.t('contact_info'),
            onPressed: openContact,
            iconSize: 18,
          ),
        ],
      ],
    );

    Widget messages(List<MessageRow> list) {
      // newest first (the list is reversed); a day chip above each day
      final items = <Widget>[];
      for (var i = list.length - 1; i >= 0; i--) {
        final m = list[i];
        items.add(
          MessageBubble(
            key: ValueKey('bubble-${m.id}'),
            message: m,
            deviceName: ownDevice,
            showAccount: bridgeMode,
            desktop: desktop,
            originLabel: originLabel(s, m, deviceNames),
          ),
        );
        final older = i > 0 ? list[i - 1] : null;
        if (older == null || !_sameDay(older.ts, m.ts)) {
          items.add(DayChip(formatDay(s, m.ts)));
        }
      }
      if (olderItem) {
        items.add(
          Center(
            child: TextButton(
              key: const ValueKey('load-older'),
              onPressed: _loadingOlder ? null : _loadOlder,
              child: Text(s.t('load_older')),
            ),
          ),
        );
      }
      return ListView.builder(
        reverse: true,
        padding: desktop
            ? const EdgeInsets.fromLTRB(28, 20, 28, 12)
            : const EdgeInsets.fromLTRB(14, 12, 14, 12),
        itemCount: items.length,
        itemBuilder: (_, i) => items[i],
      );
    }

    final input = Focus(
      onKeyEvent: _onKey,
      canRequestFocus: false,
      skipTraversal: true,
      child: TextField(
        key: const ValueKey('composer-input'),
        focusNode: _focus,
        controller: _text,
        minLines: 1,
        maxLines: 5,
        textCapitalization: TextCapitalization.sentences,
        style: TextStyle(fontSize: desktop ? 14.5 : 15),
        decoration: InputDecoration(
          hintText: desktop ? s.t('message_hint_desktop') : s.t('message_hint'),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
        onSubmitted: (_) => _send(),
      ),
    );
    final voice = RoundIconButton(
      key: const ValueKey('composer-voice'),
      kicon: KIcons.mic,
      tooltip: s.t('voice_soon'),
      onPressed: null,
      stub: true,
      color: c.muted,
      size: 36,
      iconSize: 18,
    );

    final Widget composer;
    if (desktop) {
      composer = Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        child: GlassSurface(
          borderRadius: BorderRadius.circular(16),
          padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
          child: Row(
            children: [
              RoundIconButton(
                key: const ValueKey('composer-attach'),
                kicon: KIcons.plus,
                tooltip: s.t('attach'),
                outlined: false,
                size: 36,
                onPressed: () => showAttachSheet(context),
              ),
              const SizedBox(width: 6),
              Expanded(child: input),
              voice,
              const SizedBox(width: 6),
              FilledButton(
                key: const ValueKey('composer-send'),
                onPressed: _send,
                child: Text(s.t('send')),
              ),
            ],
          ),
        ),
      );
    } else {
      composer = SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              GlassSurface(
                borderRadius: BorderRadius.circular(23),
                child: RoundIconButton(
                  key: const ValueKey('composer-attach'),
                  kicon: KIcons.plus,
                  tooltip: s.t('attach'),
                  size: 46,
                  outlined: false,
                  onPressed: () => showAttachSheet(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(23),
                  padding: const EdgeInsets.fromLTRB(16, 4, 5, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(child: input),
                      voice,
                      const SizedBox(width: 4),
                      RoundIconButton(
                        key: const ValueKey('composer-send'),
                        kicon: KIcons.send,
                        tooltip: s.t('send'),
                        filled: true,
                        size: 36,
                        iconSize: 18,
                        onPressed: _send,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final conversation = Column(
      children: [
        topBar,
        Expanded(
          child: msgs.when(
            data: messages,
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('$e')),
          ),
        ),
        if (remote && chat != null)
          ReadOnlyBanner(chat: chat)
        else ...[
          if (bridgeMode)
            Padding(
              padding: EdgeInsets.fromLTRB(desktop ? 26 : 16, 0, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  isA
                      ? s.t('from_a_bridge')
                      : s.t('from', {'account': s.account(identity)}),
                  key: const ValueKey('composer-from'),
                  style: TextStyle(
                    color: c.accentText,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          composer,
        ],
      ],
    );
    return Scaffold(
      body: !showAside
          ? conversation
          : Row(
              children: [
                Expanded(child: conversation),
                ContactPane(
                  key: ValueKey('contact-pane-${chat!.id}'),
                  chat: chat,
                  onDeleted: afterDelete,
                  onClose: () => setState(() => _aside = false),
                ),
              ],
            ),
    );
  }
}

/// From this width on (desktop) the contact opens as a pane beside the chat.
const contactPaneBreakpoint = 1240.0;

bool _sameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a);
  final y = DateTime.fromMillisecondsSinceEpoch(b);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// "Сьогодні", "Вчора" or the date, for the day chips.
String formatDay(Strings s, int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return s.t('day_today');
  if (diff == 1) return s.t('day_yesterday');
  String two(int n) => n.toString().padLeft(2, '0');
  return d.year == now.year
      ? '${two(d.day)}.${two(d.month)}'
      : '${two(d.day)}.${two(d.month)}.${d.year}';
}

String _hm(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}';
}

/// Top bar of a conversation. Phone (Chat.dc.html): glass, back, avatar,
/// name and short address, call. Desktop (DesktopChatPane.dc.html): no
/// back, accent avatar, call and contact info.
class _ChatTopBar extends StatelessWidget {
  const _ChatTopBar({
    required this.title,
    required this.peer,
    required this.badge,
    required this.onTitle,
    required this.actions,
    required this.desktop,
  });

  final String title;
  final String? peer;
  final Widget? badge;
  final VoidCallback? onTitle;
  final List<Widget> actions;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final canPop = Navigator.of(context).canPop();
    return GlassSurface(
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(20, 14, 20, 14)
                : EdgeInsets.fromLTRB(canPop ? 8 : 16, 8, 12, 10),
            child: Row(
              children: [
                if (canPop && !desktop) ...[
                  IconButton(
                    key: const ValueKey('chat-back'),
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    icon: KIcon(KIcons.back, color: c.text),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 0),
                ],
                KestrelAvatar(name: title, size: 38, accent: desktop),
                SizedBox(width: desktop ? 12 : 8),
                Expanded(
                  child: InkWell(
                    key: const ValueKey('chat-title'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: onTitle,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (badge != null) ...[
                                const SizedBox(width: 8),
                                Flexible(child: badge!),
                              ],
                            ],
                          ),
                          if (peer != null)
                            Text(
                              shortAddress(peer!),
                              maxLines: 1,
                              style: monoStyle(context)
                                  .copyWith(fontSize: 12, color: c.muted),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "+" in the composer (AttachSheet.dc.html). Nothing here works yet:
/// every tile is a planned feature (phase M, paper messages).
Future<void> showAttachSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final s = Strings.of(ctx);
        final c = KestrelColors.of(ctx);
        Widget tile(KIconData icon, String label, {bool main = false}) =>
            StubOutline(
              radius: 20,
              padding: EdgeInsets.zero,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border.all(color: c.line),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: main ? c.accent : c.surface2,
                        shape: BoxShape.circle,
                      ),
                      child: KIcon(
                        icon,
                        size: 22,
                        color: main ? c.onAccent : c.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const SoonChip(),
                  ],
                ),
              ),
            );
        final items = [
          tile(KIcons.place, s.t('attach_location'), main: true),
          tile(KIcons.photo, s.t('attach_photo')),
          tile(KIcons.file, s.t('attach_file')),
          tile(KIcons.voice, s.t('attach_voice')),
          tile(KIcons.paper, s.t('attach_paper')),
          tile(KIcons.contact, s.t('attach_contact')),
        ];
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              key: const ValueKey('attach-sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SheetHeader(s.t('attach_title')),
                for (var r = 0; r < items.length; r += 3) ...[
                  if (r > 0) const SizedBox(height: 10),
                  Row(
                    children: [
                      for (var i = r; i < r + 3; i++) ...[
                        if (i > r) const SizedBox(width: 10),
                        Expanded(child: items[i]),
                      ],
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  s.t('attach_hint'),
                  style: TextStyle(color: c.muted, fontSize: 12, height: 1.45),
                ),
              ],
            ),
          ),
        );
      },
    );

IconData statusIcon(String status) => switch (status) {
  MsgStatus.queued => Icons.schedule,
  MsgStatus.sending => Icons.upload,
  MsgStatus.sent => Icons.done,
  MsgStatus.delivered => Icons.done_all,
  MsgStatus.failed => Icons.error_outline,
  MsgStatus.cancelled => Icons.block,
  _ => Icons.south_west,
};

/// "from iPhone" / "from MeshChatX" for outgoing messages of account A
/// (spec 6.4); null for everything else.
String? originLabel(Strings s, MessageRow m, Map<String, String> names) {
  if (m.senderIdentity != 'A' || !m.outgoing) return null;
  final o = m.originDevice;
  if (o == null) return s.t('from_meshchatx');
  return s.t('from_device', {'device': names[o] ?? shortHash(o)});
}

/// A route worth showing under a bubble: LoRa, via the node, via the
/// bridge. Plain internet delivery shows nothing (Chat.dc.html).
String? bubbleRoute(BuildContext context, MessageRow m) {
  if (m.transport == 'lora') return 'LoRa';
  final r = m.route;
  if (r == 'propagated' || r == 'via_bridge') return routeLabel(context, r!);
  return null;
}

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.originLabel,
    this.deviceName,
    this.showAccount = true,
    this.desktop = false,
  });
  final MessageRow message;

  /// False when the bridge is off: no `B · name` / `A` label in the line.
  final bool showAccount;

  /// Name of this device, shown as `B · <name>` on messages sent from B.
  final String? deviceName;

  /// Label of the sending device (account A), see [originLabel].
  final String? originLabel;

  /// Desktop pane: narrower bubbles, LoRa as a tag (DesktopChatPane).
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final m = message;
    final out = m.outgoing;
    final failed = m.status == MsgStatus.failed;
    final route = bubbleRoute(context, m);
    final account = [
      // own address: no label; MeshChatX and other devices' histories keep one
      if (showAccount && (m.senderIdentity == 'A' || isRemoteId(m.id)))
        s.account(m.senderIdentity, device: deviceName),
      if (showAccount) ?originLabel,
    ].join(' · ');
    final waitingForBridge =
        out &&
        m.senderIdentity == 'A' &&
        m.status == MsgStatus.queued &&
        m.lxmfHash == null;
    const r = Radius.circular(18);
    const tail = Radius.circular(6);
    final textStyle = TextStyle(fontSize: desktop ? 14.5 : 15, height: 1.38);
    final bubble = Container(
      padding: const EdgeInsets.fromLTRB(13, 9, 13, 9),
      decoration: BoxDecoration(
        color: out ? c.bubbleOut : c.bubbleIn,
        border: out ? null : Border.all(color: c.line),
        borderRadius: BorderRadius.only(
          topLeft: r,
          topRight: r,
          bottomLeft: out ? r : tail,
          bottomRight: out ? tail : r,
        ),
      ),
      // copying: long press (phones), the right-click menu (desktop)
      child: Text(m.text, style: textStyle),
    );
    final metaStyle = TextStyle(color: c.muted, fontSize: 11);
    final state = out ? s.t('status_${m.status}') : null;
    return LayoutBuilder(
      builder: (context, box) => Padding(
        padding: EdgeInsets.symmetric(vertical: desktop ? 5 : 4),
        child: Column(
          crossAxisAlignment: out
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: box.maxWidth * (desktop ? 0.62 : 0.78),
              ),
              child: GestureDetector(
                onTap: () => showMessageDetails(context, m),
                onLongPress: () => copyWithSnack(context, m.text),
                onSecondaryTapUp: (d) =>
                    showMessageMenu(context, m, d.globalPosition),
                child: bubble,
              ),
            ),
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Wrap(
                key: ValueKey('meta-${m.id}'),
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (account.isNotEmpty) Text(account, style: metaStyle),
                  if (route != null)
                    desktop && route == 'LoRa'
                        ? const LoraTag(size: 10)
                        : Text(
                            route,
                            style: metaStyle.copyWith(
                              color: route == 'LoRa' ? c.lora : c.muted,
                              fontWeight: route == 'LoRa'
                                  ? FontWeight.w600
                                  : null,
                            ),
                          ),
                  Text(
                    desktop && state != null ? '${_hm(m.ts)} ·' : _hm(m.ts),
                    style: metaStyle,
                  ),
                  if (state != null)
                    Text(
                      state,
                      key: ValueKey('status-${m.id}'),
                      style: metaStyle.copyWith(
                        color: failed
                            ? c.danger
                            : desktop
                            ? c.muted
                            : c.accentText,
                      ),
                    ),
                ],
              ),
            ),
            if (waitingForBridge) QueuedBridgeActions(message: m),
          ],
        ),
      ),
    );
  }
}

/// Desktop right click on a message (DesktopMessageMenu.dc.html): the
/// reactions row and the actions; reply, forward, reactions and deleting
/// one message are planned.
Future<void> showMessageMenu(
  BuildContext context,
  MessageRow m,
  Offset at,
) async {
  final s = Strings.of(context);
  final pick = await showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, _) {
      final c = KestrelColors.of(ctx);
      final size = MediaQuery.sizeOf(ctx);
      final left = at.dx.clamp(8.0, size.width - 260);
      // the reactions row and the card are about 300 px tall: open
      // upwards when the click is too low for them
      const menuHeight = 300.0;
      final top =
          (at.dy + menuHeight > size.height - 8 ? at.dy - menuHeight : at.dy)
              .clamp(8.0, size.height - menuHeight - 8);
      Widget row(
        String label, {
        String? value,
        String? keys,
        bool stub = false,
        bool danger = false,
      }) => InkWell(
        key: value == null ? null : ValueKey('msg-menu-$value'),
        onTap: stub || value == null
            ? null
            : () => Navigator.of(ctx).pop(value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: danger ? c.danger : c.text,
                  ),
                ),
              ),
              if (stub) const SoonChip(),
              if (keys != null)
                Text(
                  keys,
                  style: monoStyle(ctx).copyWith(fontSize: 11, color: c.muted),
                ),
            ],
          ),
        ),
      );
      final rows = [
        row(s.t('msg_reply'), stub: true),
        row(s.t('copy_text'), value: 'copy', keys: 'Ctrl+C'),
        row(s.t('msg_forward'), stub: true),
        row(s.t('msg_details'), value: 'details'),
        row(s.t('msg_delete_mine'), stub: true, danger: true),
      ];
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Tooltip(
                    message: s.t('reactions_soon'),
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(24),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 2,
                        children: [
                          for (final e in const [
                            '👍',
                            '❤️',
                            '😂',
                            '😮',
                            '😢',
                            '🙏',
                          ])
                            SizedBox(
                              width: 38,
                              height: 38,
                              child: Center(
                                child: Text(
                                  e,
                                  style: const TextStyle(fontSize: 20),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    key: const ValueKey('message-menu'),
                    width: 240,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: c.surface,
                      border: Border.all(color: c.line),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: c.shadow,
                          blurRadius: 40,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        for (final (i, r) in rows.indexed) ...[
                          if (i > 0) Divider(height: 1, color: c.line),
                          r,
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
  if (!context.mounted) return;
  if (pick == 'copy') {
    await copyWithSnack(context, m.text);
  } else if (pick == 'details') {
    await showMessageDetails(context, m);
  }
}

Future<void> showMessageDetails(BuildContext context, MessageRow m) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => MessageDetails(message: m),
    );

/// Readable route names for the message sheet.
String routeName(BuildContext context, String route) => switch (route) {
  'direct' => Strings.of(context).t('route_direct'),
  'opportunistic' => Strings.of(context).t('route_opportunistic'),
  _ => routeLabel(context, route),
};

/// The message sheet (MessageSheet.dc.html): the text, copy buttons, the
/// delivery facts and the delivery log.
class MessageDetails extends ConsumerWidget {
  const MessageDetails({super.key, required this.message});
  final MessageRow message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final m = message;
    final log = ref.watch(deliveryLogProvider(m.id)).value ?? const <LogRow>[];
    final bridgeMode = ref.watch(bridgeModeProvider);
    final devices =
        ref.watch(bridgeDevicesProvider).value ?? const <DeviceRecord>[];
    String deviceName(String id) =>
        devices.where((d) => d.deviceId == id).firstOrNull?.name ??
        shortHash(id);
    int? at(String stage) => log.where((l) => l.stage == stage).firstOrNull?.ts;
    final sentAt = at('sent');
    final deliveredAt = at('delivered');
    String cap(String v) =>
        v.isEmpty ? v : '${v[0].toUpperCase()}${v.substring(1)}';
    Widget row(String k, String v, {Key? key, bool mono = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(k, style: TextStyle(color: c.muted, fontSize: 13)),
          ),
          Expanded(
            child: SelectableText(
              v,
              key: key,
              textAlign: TextAlign.right,
              style: mono
                  ? monoStyle(context).copyWith(fontSize: 13)
                  : const TextStyle(fontSize: 14),
            ),
          ),
        ],
      ),
    );
    final origin = m.originDevice;
    final rows = <Widget>[
      row(s.t('status'), cap(s.t('status_${m.status}'))),
      row(
        s.t('route'),
        m.route == null ? '-' : cap(routeName(context, m.route!)),
      ),
      row(s.t('transport'), s.t('transport_${m.transport}')),
      if (sentAt != null) row(s.t('sent_at'), formatTimeSeconds(sentAt)),
      if (deliveredAt != null)
        row(s.t('delivered_at'), formatTimeSeconds(deliveredAt)),
      row(
        s.t('hash_short'),
        m.lxmfHash == null ? '-' : shortAddress(m.lxmfHash!),
        key: const ValueKey('detail-hash'),
        mono: true,
      ),
      if (bridgeMode)
        row(
          s.t('sender'),
          isRemoteId(m.id)
              ? s.account(
                  'B',
                  device: origin == null ? null : deviceName(origin),
                )
              : s.account(m.senderIdentity),
        ),
      if (bridgeMode && m.senderIdentity == 'A' && m.outgoing)
        row(
          s.t('origin_device'),
          origin == null ? s.t('from_meshchatx') : deviceName(origin),
          key: const ValueKey('detail-origin'),
        ),
      if (m.error != null) row(s.t('error'), m.error!),
      if (m.signatureValid == false) row('', s.t('signature_unverified')),
    ];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                s.t('msg_sheet_title'),
                key: const ValueKey('msg-sheet'),
              ),
              Align(
                alignment: m.outgoing
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(13, 9, 13, 9),
                  decoration: BoxDecoration(
                    color: m.outgoing ? c.bubbleOut : c.bubbleIn,
                    border: m.outgoing ? null : Border.all(color: c.line),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: SelectableText(
                    m.text,
                    key: const ValueKey('detail-text'),
                    style: const TextStyle(fontSize: 15, height: 1.38),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('detail-copy-text'),
                      onPressed: () => copyWithSnack(context, m.text),
                      child: Text(s.t('copy_text')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('detail-copy-hash'),
                      onPressed: m.lxmfHash == null
                          ? null
                          : () => copyWithSnack(context, m.lxmfHash!),
                      child: Text(s.t('copy_hash')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              KCardList(children: rows),
              const SizedBox(height: 14),
              SectionTitle(s.t('delivery_log')),
              const SizedBox(height: 10),
              for (final l in log)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 0, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        formatTimeSeconds(l.ts),
                        style: monoStyle(context)
                            .copyWith(fontSize: 13, color: c.muted),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          cap(stageLabel(s, l)),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String stageLabel(Strings s, LogRow l) {
  final base = s.t('stage_${l.stage}');
  final d = l.detail;
  if (d == null || d.isEmpty) return base;
  return '$base: $d';
}

String formatTimeSeconds(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

/// Copies [text] and confirms with a snack bar.
Future<void> copyWithSnack(BuildContext context, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(Strings.of(context).t('copied'))));
}

/// Facts under the contact's name: `a3f2…9c1e · стрибків: 2 · 14:20`.
String _contactFacts(Strings s, String address, PeerRow? peer) => [
  shortAddress(address),
  if (peer?.hops != null) s.t('hops_n', {'n': '${peer!.hops}'}),
  if (peer != null) formatChatTime(s, peer.lastSeen),
].join(' · ');

/// The contact sheet (ContactSheet.dc.html). [onDeleted] runs after a
/// delete.
Future<void> showContactSheet(
  BuildContext context,
  ChatRow chat, {
  Future<void> Function()? onDeleted,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => ContactSheet(chat: chat, onDeleted: onDeleted),
);

mixin _ContactActions<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  ChatRow get chat;

  bool get editable => !chat.isRemote && chat.id > 0;

  Future<void> rename(String t) async {
    if (!editable || t == (chat.title ?? '')) return;
    try {
      await ref.read(repoProvider).renameChat(chat.id, t);
    } on Object {
      // no repo (widget tests)
    }
  }

  void showQr(String address) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(chat.displayTitle),
      // a fixed width: the QR painter cannot report an intrinsic size
      content: SizedBox(
        width: 260,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              // QR codes need a light background in every theme
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              padding: const EdgeInsets.all(14),
              child: QrImageView(
                key: const ValueKey('contact-qr'),
                data: address,
                size: 210,
              ),
            ),
            const SizedBox(height: 10),
            SelectableText(
              address,
              textAlign: TextAlign.center,
              style: monoStyle(ctx).copyWith(fontSize: 12.5),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(Strings.of(ctx).t('contact_close')),
        ),
      ],
    ),
  );

  Future<bool> delete() => deleteChatsFlow(context, ref, [chat]);

  Widget muteSwitch(String address) {
    final muted =
        ref
            .watch(notificationPrefsProvider)
            .value
            ?.isMuted(chat.accountIdentity, address) ??
        false;
    return Switch(
      key: const ValueKey('contact-mute'),
      value: muted,
      onChanged: (v) => ref
          .read(notificationPrefsStoreProvider)
          .setMuted(chat.accountIdentity, address, v),
    );
  }
}

class ContactSheet extends ConsumerStatefulWidget {
  const ContactSheet({super.key, required this.chat, this.onDeleted});
  final ChatRow chat;
  final Future<void> Function()? onDeleted;

  @override
  ConsumerState<ContactSheet> createState() => _ContactSheetState();
}

class _ContactSheetState extends ConsumerState<ContactSheet>
    with _ContactActions {
  late final _name = TextEditingController(text: widget.chat.title ?? '');

  @override
  ChatRow get chat => widget.chat;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _done() async {
    await rename(_name.text.trim());
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final address = chat.peerHash!;
    final peer = (ref.watch(peersProvider).value ?? const <PeerRow>[])
        .where((p) => p.hash == address)
        .firstOrNull;
    final deleteBlock = ref.watch(deleteBlockProvider(chat.id)).value;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              KestrelAvatar(name: chat.displayTitle, size: 56),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chat.displayTitle,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _contactFacts(s, address, peer),
                      style: TextStyle(color: c.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              OutlinedButton(
                key: const ValueKey('contact-done'),
                onPressed: _done,
                child: Text(s.t('done')),
              ),
            ],
          ),
          const SizedBox(height: 14),
          KField(
            label: s.t('contact_address'),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
              decoration: BoxDecoration(
                color: c.field,
                border: Border.all(color: c.line),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      address,
                      key: const ValueKey('contact-address'),
                      style: monoStyle(context).copyWith(fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: c.surface2,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('contact-copy'),
                      onTap: () => copyWithSnack(context, address),
                      child: Tooltip(
                        message: s.t('copy_address'),
                        child: SizedBox(
                          width: 34,
                          height: 34,
                          child: Center(
                            child: KIcon(KIcons.copy, size: 16, color: c.text),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (editable) ...[
            const SizedBox(height: 14),
            KField(
              label: s.t('contact_name'),
              child: TextField(
                key: const ValueKey('contact-rename'),
                controller: _name,
                style: const TextStyle(fontSize: 15),
                onSubmitted: (_) => _done(),
              ),
            ),
          ],
          const SizedBox(height: 14),
          KCardList(
            children: [
              KestrelRow(
                key: const ValueKey('contact-show-qr'),
                title: s.t('contact_qr'),
                onTap: () => showQr(address),
                trailing: const SizedBox.shrink(),
              ),
              KestrelRow(
                title: s.t('contact_paper'),
                subtitle: s.t('contact_paper_hint'),
                trailing: const SoonChip(),
              ),
              if (!chat.isRemote)
                KestrelRow(
                  title: s.t('contact_mute'),
                  trailing: muteSwitch(address),
                ),
              if (isDeletable(chat))
                KestrelRow(
                  key: const ValueKey('contact-delete'),
                  title: s.t('delete_chat'),
                  subtitle: deleteBlock == null ? null : s.t(deleteBlock),
                  danger: true,
                  trailing: const SizedBox.shrink(),
                  onTap: deleteBlock != null
                      ? null
                      : () async {
                          final nav = Navigator.of(context);
                          if (!await delete()) return;
                          nav.pop();
                          await widget.onDeleted?.call();
                        },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Desktop: the contact beside the conversation (DesktopContact.dc.html).
class ContactPane extends ConsumerStatefulWidget {
  const ContactPane({
    super.key,
    required this.chat,
    required this.onClose,
    this.onDeleted,
  });
  final ChatRow chat;
  final VoidCallback onClose;
  final Future<void> Function()? onDeleted;

  @override
  ConsumerState<ContactPane> createState() => _ContactPaneState();
}

class _ContactPaneState extends ConsumerState<ContactPane>
    with _ContactActions {
  @override
  ChatRow get chat => widget.chat;

  Future<void> _renameDialog() async {
    final s = Strings.of(context);
    final ctl = TextEditingController(text: chat.title ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('contact_rename')),
        content: TextField(
          key: const ValueKey('contact-rename'),
          controller: ctl,
          autofocus: true,
          decoration: InputDecoration(hintText: s.t('contact_name')),
          onSubmitted: (t) => Navigator.of(ctx).pop(t),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(s.t('cancel')),
          ),
          FilledButton(
            key: const ValueKey('contact-rename-ok'),
            onPressed: () => Navigator.of(ctx).pop(ctl.text),
            child: Text(s.t('save')),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (v != null) await rename(v.trim());
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final address = chat.peerHash!;
    final peer = (ref.watch(peersProvider).value ?? const <PeerRow>[])
        .where((p) => p.hash == address)
        .firstOrNull;
    final deleteBlock = ref.watch(deleteBlockProvider(chat.id)).value;
    return Container(
      key: const ValueKey('contact-pane'),
      width: 340,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(left: BorderSide(color: c.line)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.t('contact_info'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              RoundIconButton(
                key: const ValueKey('contact-close'),
                kicon: KIcons.close,
                tooltip: s.t('contact_close'),
                outlined: false,
                onPressed: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Center(
            child: KestrelAvatar(
              name: chat.displayTitle,
              size: 72,
              accent: true,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            chat.displayTitle,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            _contactFacts(s, address, peer),
            textAlign: TextAlign.center,
            style: TextStyle(color: c.muted, fontSize: 13),
          ),
          const SizedBox(height: 14),
          KField(
            label: s.t('contact_address'),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    address,
                    key: const ValueKey('contact-address'),
                    style: monoStyle(context).copyWith(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey('contact-copy'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    textStyle: const TextStyle(
                      fontFamily: kestrelFontFamily,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: () => copyWithSnack(context, address),
                  child: Text(s.t('copy')),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          KCardList(
            color: c.surface2,
            children: [
              if (editable)
                KestrelRow(
                  key: const ValueKey('contact-rename-row'),
                  title: s.t('contact_rename'),
                  trailing: const SizedBox.shrink(),
                  onTap: _renameDialog,
                ),
              KestrelRow(
                key: const ValueKey('contact-show-qr'),
                title: s.t('contact_qr'),
                trailing: const SizedBox.shrink(),
                onTap: () => showQr(address),
              ),
              KestrelRow(
                title: s.t('contact_paper_short'),
                subtitle: s.t('contact_paper_sub'),
                trailing: const SoonChip(),
              ),
              if (!chat.isRemote)
                KestrelRow(
                  title: s.t('contact_mute_short'),
                  trailing: muteSwitch(address),
                ),
            ],
          ),
          const Spacer(),
          if (isDeletable(chat))
            OutlinedButton(
              key: const ValueKey('contact-delete'),
              style: OutlinedButton.styleFrom(
                foregroundColor: c.danger,
                backgroundColor: Colors.transparent,
                side: BorderSide(color: c.danger),
              ),
              onPressed: deleteBlock != null
                  ? null
                  : () async {
                      if (!await delete()) return;
                      widget.onClose();
                      await widget.onDeleted?.call();
                    },
              child: Text(
                deleteBlock == null
                    ? s.t('delete_chat')
                    : '${s.t('delete_chat')} · ${s.t(deleteBlock)}',
              ),
            ),
        ],
      ),
    );
  }
}
