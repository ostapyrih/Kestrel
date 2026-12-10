import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../call/call_providers.dart';
import '../call/call_service.dart';
import '../call/call_strings.dart';
import '../bridge/codec.dart';
import '../l10n/strings.dart';
import '../node/node_service.dart' show NodeConnection;
import '../node/reply_fields.dart';
import '../node/voice_attachment.dart'
    show codec2VoiceFastMode, codec2VoiceSendMode;
import '../node/attachment_fields.dart' show AttachmentFastLinkRequired;
import '../node/contact_attachment.dart';
import '../notifications/notification_providers.dart';
import '../notifications/notification_settings.dart' show pickMuteDuration;
import '../platform.dart';
import '../providers.dart';
import '../storage/chat_target.dart';
import '../storage/message_attachment.dart';
import '../storage/repo.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'bridge_widgets.dart';
import 'chat_attachments.dart';
import 'chats_screen.dart' show formatChatTime, shortAddress;
import 'delete_chat.dart';
import 'home_shell.dart' show HomeSection, homeSectionProvider;
import 'location_share.dart';
import 'paper_message.dart';
import 'propagation_widgets.dart';
import 'vault_widgets.dart';
import 'voice_record_widgets.dart';
import 'voice_recorder.dart';
import 'widgets.dart';
import '../theme/notices.dart';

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
  MessageRow? _reply;
  MessageAttachment? _attachment;
  bool _choosingAttachment = false;

  Future<void> _chooseAttachment(AttachChoice choice) async {
    if (_choosingAttachment) return;
    _choosingAttachment = true;
    try {
      final Future<MessageAttachment?> Function() pick = switch (choice) {
        AttachChoice.camera => () => pickChatPhoto(camera: true),
        AttachChoice.gallery => () => pickChatPhoto(camera: false),
        AttachChoice.file => pickChatFile,
        AttachChoice.contact => _pickContact,
        AttachChoice.location || AttachChoice.paper => () async => null,
      };
      final file = await pick();
      if (mounted && file != null) setState(() => _attachment = file);
    } on Object {
      if (mounted) {
        showNotice(
          context,
          Strings.of(context).t('attachment_failed'),
          error: true,
        );
      }
    } finally {
      _choosingAttachment = false;
    }
  }

  Future<MessageAttachment?> _pickContact() async {
    final chat = _chatId == null
        ? null
        : ref.read(chatProvider(_chatId!)).value;
    final contact = await pickChatContact(
      context,
      ref,
      exclude: chat?.peerHash,
      desktop: MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint,
    );
    return contact == null ? null : encodeContactAttachment(contact);
  }

  Future<void> _openSharedContact(SharedContact contact) async {
    final target = await ref
        .read(nodeProvider)
        .openChat(contact.address, name: contact.name);
    if (!mounted) return;
    await openChatTarget(context, ref, target);
  }

  bool _sending = false;

  ForwardDraft? _forward(ForwardDraft? draft) =>
      draft != null && _chatId != null && draft.chatId == _chatId
      ? draft
      : null;

  void _startForward(MessageRow message, bool desktop) {
    setState(() {
      _reply = null;
      _attachment = null;
    });
    ref.read(homeSectionProvider.notifier).select(HomeSection.chats);
    ref.read(forwardDraftProvider.notifier).set((
      text: message.text,
      chatId: null,
    ));
    if (desktop && ref.read(selectedChatProvider) == _chatId) {
      ref.read(selectedChatProvider.notifier).select(null);
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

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
        showNotice(
          context,
          bridgeErrorText(Strings.of(context), e),
          error: true,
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
    unawaited(_voice.cancel());
    _voice.dispose();
    super.dispose();
  }

  late final _voice = ref.read(voiceRecorderProvider)();

  /// Calls [peer] over LXST; [chatId] is null while the chat is a draft.
  Future<void> _call(String peer, String title, int? chatId) async {
    final err = await ref
        .read(callServiceProvider)
        .call(peer, name: title, chatId: chatId);
    if (!mounted || err == null) return;
    showNotice(
      context,
      ct(context, switch (err) {
        CallStartError.busy => 'call_busy',
        CallStartError.unknownKey => 'call_unknown_key',
      }),
      error: true,
    );
  }

  /// A voice message from the mic: sent on its own, the typed text stays.
  Future<void> _sendVoice(Future<MessageAttachment?> recording) async {
    final MessageAttachment? voice;
    try {
      voice = await recording;
    } on Object catch (e) {
      if (mounted) {
        final s = Strings.of(context);
        showNotice(context, switch (e) {
          VoicePermissionDenied() => s.t('voice_mic_denied'),
          VoiceNoMicrophone() => s.t('voice_no_mic'),
          VoiceMicrophoneFailed() => s.t('voice_mic_failed'),
          _ => s.t('attachment_failed'),
        }, error: true);
      }
      return;
    }
    if (voice == null || !mounted) return;
    try {
      await _sendFiles([voice]);
    } on Object catch (e) {
      if (mounted) _showSendError(e);
    }
  }

  /// Sends [files] to this chat; a draft becomes a stored chat with them.
  Future<void> _sendFiles(
    List<MessageAttachment> files, {
    String caption = '',
  }) async {
    final node = ref.read(nodeProvider);
    final id = _chatId;
    if (id != null) {
      await node.sendAttachments(id, files, caption: caption);
      return;
    }
    final sent = await node.sendAttachmentsToPeer(
      widget.draft!,
      files,
      caption: caption,
    );
    if (mounted) _adopt(sent.chatId);
  }

  ChatTarget _target(String peer, String title) =>
      ChatTarget(chatId: _chatId, identity: 'B', peer: peer, name: title);

  /// The paper message screen, starting from the composer's text.
  Future<void> _openPaper(String peer, String title) => openPaperMessage(
    context,
    target: _target(peer, title),
    name: title,
    text: _text.text.trim(),
    onCreated: _adopt,
  );

  /// The location screen (sheet on phones, dialog on desktop).
  Future<void> _openLocation(String peer, String title) => openLocationShare(
    context,
    target: _target(peer, title),
    name: title,
    onCreated: _adopt,
  );

  /// A draft got its chat row with the first message: from now on this
  /// screen shows that chat.
  void _adopt(int chatId) {
    if (_chatId != null) return;
    setState(() => _chatId = chatId);
    final d = widget.draft;
    if (d != null) _drafts.set(d.draftKey, '');
    _track(chatId);
    widget.onCreated?.call(chatId);
  }

  void _showSendError(Object e) {
    final s = Strings.of(context);
    final error = switch (e) {
      AttachmentFastLinkRequired() => s.t('attachment_fast_link'),
      _ => bridgeErrorText(s, e),
    };
    showNotice(context, error, error: true);
  }

  Future<void> _send() async {
    if (_sending) return;
    final original = _text.text;
    final text = original.trim();
    final forward = _forward(ref.read(forwardDraftProvider));
    final attachment = _attachment;
    if (text.isEmpty && forward == null && attachment == null) return;
    final s = Strings.of(context);
    final reply = _reply;
    final body = switch ((forward, reply)) {
      (final draft?, _) => [
        if (text.isNotEmpty) text,
        '${s.t('msg_forwarded')}\n${draft.text}',
      ].join('\n\n'),
      _ => text,
    };
    setState(() => _sending = true);
    try {
      final node = ref.read(nodeProvider);
      final id = _chatId;
      if (attachment != null) {
        final contact = readContactAttachment(attachment);
        await _sendFiles(
          [attachment],
          caption: contact == null
              ? text
              : [
                  if (text.isNotEmpty) text,
                  contact.name,
                  contact.address,
                ].join('\n'),
        );
      } else if (id != null) {
        await node.sendMessage(
          id,
          body,
          replyTo: forward == null ? reply : null,
        );
      } else {
        final d = widget.draft!;
        final sent = await node.sendToPeer(d, body);
        if (!mounted) return;
        _adopt(sent.chatId);
      }
      if (!mounted) return;
      if (_text.text == original) _text.clear();
      if (forward != null && ref.read(forwardDraftProvider) == forward) {
        ref.read(forwardDraftProvider.notifier).set(null);
      }
      if (_reply == reply) _reply = null;
      if (_attachment == attachment) _attachment = null;
    } on Object catch (e) {
      if (mounted) _showSendError(e);
    } finally {
      if (mounted) setState(() => _sending = false);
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
    if (_attachment != null ||
        _text.text.trim().isNotEmpty ||
        _forward(ref.read(forwardDraftProvider)) != null) {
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
    final peerForReactions = chat?.peerHash;
    final bridgeReactions =
        identity == 'A' &&
        (ref.watch(bridgeStatusProvider).value?.hello?.canReact ?? false);
    final reactions = chat?.isRemote == false && peerForReactions != null
        ? ref
                  .watch(chatReactionsProvider((identity, peerForReactions)))
                  .value ??
              const {}
        : const <String, List<MessageReaction>>{};
    final isA = identity == 'A';
    final bridgeAttachments =
        isA &&
        (ref.watch(bridgeStatusProvider).value?.hello?.canAttach ?? false);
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

    // a draft to a peer of our own address becomes a direct LXMF chat with
    // its first message, so it gets the same composer and call button
    final ownDraft =
        id == null && widget.draft != null && widget.draft!.identity == 'B';
    final direct = ownDraft || (chat?.kind == 'lxmf' && chat?.peerHash != null);
    // LXST calls go to the peer of a direct LXMF chat of our own address
    final canCall = !remote && identity == 'B' && direct;
    final topBar = ChatTopBar(
      title: title,
      subtitle: peer == null ? null : shortAddress(peer),
      badge: badge,
      desktop: desktop,
      onTitle: chat?.peerHash == null ? null : openContact,
      actions: [
        RoundIconButton(
          key: const ValueKey('chat-call'),
          frosted: true,
          kicon: KIcons.call,
          tooltip: ct(context, 'call'),
          onPressed: canCall ? () => _call(peer!, title, chat?.id) : null,
          iconSize: 18,
        ),
        if (desktop && chat?.peerHash != null)
          RoundIconButton(
            key: const ValueKey('chat-info'),
            frosted: true,
            kicon: KIcons.info,
            tooltip: s.t('contact_info'),
            onPressed: openContact,
            iconSize: 18,
          ),
      ],
    );

    final forward = _forward(ref.watch(forwardDraftProvider));
    Widget messages(List<MessageRow> list) {
      // newest first (the list is reversed); a day chip above each day
      final items = <Widget>[];
      for (var i = list.length - 1; i >= 0; i--) {
        final m = list[i];
        final canReact =
            (identity == 'B' || bridgeReactions) &&
            chat?.isRemote == false &&
            chat?.kind == 'lxmf' &&
            m.lxmfHash?.length == 64;
        items.add(
          MessageBubble(
            key: ValueKey('bubble-${m.id}'),
            message: m,
            openContact: (contact) =>
                _runMessageAction(context, () => _openSharedContact(contact)),
            deviceName: ownDevice,
            showAccount: bridgeMode,
            desktop: desktop,
            originLabel: originLabel(s, m, deviceNames),
            reactions: reactions[m.lxmfHash] ?? const [],
            canRemoveReaction: identity == 'B',
            onReaction: canReact
                ? (emoji) => ref.read(nodeProvider).toggleReaction(m, emoji)
                : null,
            onReply: chat?.isRemote == false && m.text.trim().isNotEmpty
                ? () {
                    if (forward != null) {
                      ref.read(forwardDraftProvider.notifier).set(null);
                    }
                    setState(() {
                      _reply = m;
                      _attachment = null;
                    });
                    _focus.requestFocus();
                  }
                : null,
            onForward: chat?.isRemote == false && m.text.trim().isNotEmpty
                ? () => _startForward(m, desktop)
                : null,
            onDelete: chat?.isRemote == false
                ? () => ref.read(nodeProvider).deleteMessage(m)
                : null,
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

    final canAttach =
        !remote &&
        (identity == 'B' || (isA && bridgeAttachments && id != null)) &&
        direct &&
        _reply == null &&
        forward == null;
    // location and paper go from our own address to a direct chat
    final canShare = !remote && identity == 'B' && direct;
    final attachment = _attachment;
    final attached = attachment == null
        ? null
        : composerAttachmentLabel(s, attachment);
    // Over the internet voice goes out clearer; LoRa keeps the small mode.
    _voice.sendMode =
        ref.watch(connectionProvider).value == NodeConnection.online
        ? codec2VoiceFastMode
        : codec2VoiceSendMode;
    final voiceButton = canAttach
        ? VoiceRecordButton(
            key: const ValueKey('composer-voice'),
            controller: _voice,
            onRecorded: _sendVoice,
          )
        : null;
    Widget composer(BuildContext context, Widget? _) => Composer(
      controller: _text,
      focusNode: _focus,
      voiceButton: _voice.locked ? const SizedBox.shrink() : voiceButton,
      recording: _voice.active ? VoiceRecordingBar(controller: _voice) : null,
      onSend: _voice.active
          ? (_voice.locked ? () => _sendVoice(_voice.finish()) : null)
          : _sending
          ? null
          : _send,
      quote: forward?.text ?? _reply?.text ?? attached?.text,
      quoteLeading: attachment == null || forward != null || _reply != null
          ? null
          : ComposerAttachmentThumb(file: attachment),
      quoteLabel: attached != null
          ? attached.label
          : forward != null
          ? s.t('msg_forward')
          : s.t('msg_reply_to', {
              'name': _reply?.outgoing == true ? s.t('msg_you') : title,
            }),
      hint: forward != null ? s.t('msg_forward_comment') : null,
      onCancelQuote: () {
        if (forward != null) ref.read(forwardDraftProvider.notifier).set(null);
        setState(() {
          _reply = null;
          _attachment = null;
        });
      },
      onKey: _onKey,
      desktop: desktop,
      onAttach: () async {
        if (_voice.active) return;
        final picked = desktop
            ? await showAttachMenu(
                context,
                enabled: canAttach,
                location: canShare,
                paper: canShare,
              )
            : await showAttachSheet(
                context,
                enabled: canAttach,
                location: canShare,
                paper: canShare,
              );
        if (!mounted || picked == null) return;
        switch (picked) {
          case AttachChoice.paper:
            await _openPaper(peer!, title);
          case AttachChoice.location:
            await _openLocation(peer!, title);
          default:
            await _chooseAttachment(picked);
        }
      },
    );

    final conversation = Column(
      children: [
        topBar,
        Expanded(
          child: msgs.when(
            data: messages,
            loading: () => const Center(
              child: RepaintBoundary(child: CircularProgressIndicator()),
            ),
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
          ListenableBuilder(listenable: _voice, builder: composer),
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

/// Opens [target] the way the layout shows chats: on desktop in the Chats
/// pane (a route pushed over the shell would have no way back), on phones as
/// a page over the current screen.
Future<void> openChatTarget(
  BuildContext context,
  WidgetRef ref,
  ChatTarget target,
) async {
  if (MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint) {
    ref.read(selectedChatProvider.notifier).select(target.chatId);
    ref.read(draftChatProvider.notifier).open(target.isDraft ? target : null);
    ref.read(homeSectionProvider.notifier).select(HomeSection.chats);
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => target.isDraft
          ? ChatScreen(draft: target)
          : ChatScreen(chatId: target.chatId),
    ),
  );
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

/// "+" in the composer (AttachSheet.dc.html): camera and gallery (phones;
/// one "photo" tile where there is no camera), file, contact, location and
/// paper message. Tiles that do not apply to this chat show "Скоро".
Future<AttachChoice?> showAttachSheet(
  BuildContext context, {
  bool enabled = false,
  bool camera = true,
  bool location = false,
  bool paper = false,
}) => showModalBottomSheet<AttachChoice>(
  context: context,
  showDragHandle: true,
  builder: (ctx) {
    final s = Strings.of(ctx);
    final c = KestrelColors.of(ctx);
    AttachTile tile(
      String key,
      KIconData icon,
      String label,
      AttachChoice choice, {
      bool main = false,
      bool? on,
    }) => AttachTile(
      key: ValueKey('attach-$key'),
      icon: icon,
      label: label,
      main: main,
      soon: !(on ?? enabled),
      onTap: () => Navigator.pop(ctx, choice),
    );
    final items = [
      if (camera && canTakePhoto) ...[
        tile('camera', KIcons.photo, s.t('attach_camera'), AttachChoice.camera),
        tile(
          'gallery',
          KIcons.gallery,
          s.t('attach_gallery'),
          AttachChoice.gallery,
          main: true,
        ),
      ] else
        tile(
          'gallery',
          KIcons.gallery,
          s.t('attach_photo'),
          AttachChoice.gallery,
          main: true,
        ),
      tile('file', KIcons.file, s.t('attach_file'), AttachChoice.file),
      tile(
        'contact',
        KIcons.contact,
        s.t('attach_contact'),
        AttachChoice.contact,
      ),
      tile(
        'location',
        KIcons.place,
        s.t('attach_location'),
        AttachChoice.location,
        on: location,
      ),
      tile(
        'paper',
        KIcons.paper,
        s.t('attach_paper'),
        AttachChoice.paper,
        on: paper,
      ),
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
              // tiles of a row share one height, "Скоро" chip or not
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = r; i < r + 3; i++) ...[
                      if (i > r) const SizedBox(width: 10),
                      Expanded(
                        child: i < items.length ? items[i] : const SizedBox(),
                      ),
                    ],
                  ],
                ),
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

/// "+" in the desktop composer (DesktopAttach.dc.html): a [MenuCard]
/// above the composer, at the left of the conversation pane.
Future<AttachChoice?> showAttachMenu(
  BuildContext context, {
  bool enabled = false,
  bool location = false,
  bool paper = false,
}) {
  final s = Strings.of(context);
  final box = context.findRenderObject() as RenderBox?;
  final origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
  final paneBottom = origin.dy + (box?.size.height ?? 0);
  return showGeneralDialog<AttachChoice>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, _) {
      final height = MediaQuery.sizeOf(ctx).height;
      return Stack(
        children: [
          Positioned(
            left: origin.dx + 20,
            bottom: height - paneBottom + 82,
            child: Material(
              type: MaterialType.transparency,
              child: MenuCard(
                key: const ValueKey('attach-menu'),
                width: 250,
                items: [
                  MenuCardItem(
                    s.t('attach_photo'),
                    icon: KIcons.gallery,
                    soon: !enabled,
                    onTap: () => Navigator.pop(ctx, AttachChoice.gallery),
                  ),
                  MenuCardItem(
                    s.t('attach_file'),
                    icon: KIcons.file,
                    soon: !enabled,
                    onTap: () => Navigator.pop(ctx, AttachChoice.file),
                  ),
                  MenuCardItem(
                    s.t('attach_contact'),
                    icon: KIcons.contact,
                    soon: !enabled,
                    onTap: () => Navigator.pop(ctx, AttachChoice.contact),
                  ),
                  MenuCardItem(
                    s.t('attach_location'),
                    key: const ValueKey('attach-location'),
                    icon: KIcons.place,
                    soon: !location,
                    onTap: () => Navigator.pop(ctx, AttachChoice.location),
                  ),
                  MenuCardItem(
                    s.t('attach_paper'),
                    key: const ValueKey('attach-paper'),
                    icon: KIcons.paper,
                    soon: !paper,
                    onTap: () => Navigator.pop(ctx, AttachChoice.paper),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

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
    this.openContact,
    required this.message,
    this.originLabel,
    this.deviceName,
    this.showAccount = true,
    this.desktop = false,
    this.reactions = const [],
    this.onReaction,
    this.canRemoveReaction = true,
    this.onDelete,
    this.onReply,
    this.onForward,
  });
  final MessageRow message;
  final ValueChanged<SharedContact>? openContact;
  final List<MessageReaction> reactions;
  final Future<void> Function(String emoji)? onReaction;
  final bool canRemoveReaction;
  final Future<void> Function()? onDelete;
  final VoidCallback? onReply;
  final VoidCallback? onForward;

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
    final textStyle = TextStyle(fontSize: desktop ? 14.5 : 15, height: 1.38);
    Widget textOf(String text) {
      final reply = splitQuotedReply(text);
      if (reply == null) return Text(text, style: textStyle);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: c.accent, width: 2)),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                reply.quote,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textStyle.copyWith(color: c.muted, fontSize: 13),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(reply.body, style: textStyle),
        ],
      );
    }

    // copying: long press (phones), the right-click menu (desktop)
    final bubble = MessageBubbleFrame(
      messageId: isRemoteId(m.id) ? null : m.id,
      text: m.text,
      textBuilder: textOf,
      out: out,
      desktop: desktop,
      openContact: openContact,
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
              child: desktop
                  // desktop: a left click selects text, the right click opens
                  // the menu at the pointer (a raw pointer event, so the
                  // selection gestures do not compete with it)
                  ? Listener(
                      onPointerDown: (e) {
                        if (e.kind == PointerDeviceKind.mouse &&
                            e.buttons & kSecondaryMouseButton != 0) {
                          showMessageMenu(
                            context,
                            m,
                            e.position,
                            reactions: reactions,
                            onReaction: onReaction,
                            canRemoveReaction: canRemoveReaction,
                            onDelete: onDelete,
                            onReply: onReply,
                            onForward: onForward,
                          );
                        }
                      },
                      child: SelectionArea(
                        contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                        child: bubble,
                      ),
                    )
                  // phone: press and hold, as in Telegram: the bubble sinks
                  // while held, then lifts in place with the menu around it
                  : _PressToLift(
                      key: ValueKey('bubble-${m.id}'),
                      onLift: (rect) => showMessageMenu(
                        context,
                        m,
                        null,
                        from: rect,
                        bubble: bubble,
                        reactions: reactions,
                        onReaction: onReaction,
                        canRemoveReaction: canRemoveReaction,
                        onDelete: onDelete,
                        onReply: onReply,
                        onForward: onForward,
                      ),
                      child: bubble,
                    ),
            ),
            if (reactions.isNotEmpty)
              _MessageReactions(
                reactions: reactions,
                canRemoveReaction: canRemoveReaction,
                onReaction: onReaction == null
                    ? null
                    : (emoji) =>
                          _runMessageAction(context, () => onReaction!(emoji)),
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

/// The message menu: a [ReactionBar] over a [MenuCard]. Desktop
/// (DesktopMessageMenu.dc.html, [at] is the click): floats at the click.
/// Phone (ReactSheet.dc.html, [at] is null): the held [bubble] lifts from
/// its place ([from], global) over a blurred chat, the bar above it and the
/// card below, moved only as far as needed to fit.
Future<void> showMessageMenu(
  BuildContext context,
  MessageRow m,
  Offset? at, {
  Rect? from,
  Widget? bubble,
  List<MessageReaction> reactions = const [],
  Future<void> Function(String emoji)? onReaction,
  bool canRemoveReaction = true,
  Future<void> Function()? onDelete,
  VoidCallback? onReply,
  VoidCallback? onForward,
}) async {
  final s = Strings.of(context);
  final desktop = at != null;
  final pick = await showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    // phone: the lifted message draws its own blur and dim
    barrierColor: Colors.transparent,
    // desktop: there at once, like a native context menu (a fade of the
    // glass card and bar redrew both blurs every frame and stuttered)
    transitionDuration: desktop
        ? Duration.zero
        : const Duration(milliseconds: 260),
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (ctx, anim, _) {
      void pop(String v) => Navigator.of(ctx).pop(v);
      final card = MenuCard(
        key: const ValueKey('message-menu'),
        frosted: true,
        items: [
          MenuCardItem(
            s.t('msg_reply'),
            onTap: onReply == null ? null : () => pop('reply'),
          ),
          MenuCardItem(
            s.t('copy_text'),
            key: const ValueKey('msg-menu-copy'),
            keys: desktop ? shortcutLabel('C') : null,
            onTap: () => pop('copy'),
          ),
          MenuCardItem(
            s.t('msg_forward'),
            onTap: onForward == null ? null : () => pop('forward'),
          ),
          MenuCardItem(
            s.t('msg_details'),
            key: const ValueKey('msg-menu-details'),
            onTap: () => pop('details'),
          ),
          MenuCardItem(
            s.t('msg_delete_mine'),
            key: const ValueKey('msg-menu-delete-mine'),
            soon: onDelete == null,
            danger: true,
            onTap: onDelete == null ? null : () => pop('delete'),
          ),
        ],
      );
      final bar = ReactionBar(
        canRemove: canRemoveReaction,
        picked: {
          for (final r in reactions)
            if (r.mine) r.emoji,
        },
        onPick: onReaction == null ? null : (emoji) => pop('reaction:$emoji'),
        onMore: onReaction == null ? null : () => pop('more-reactions'),
      );
      if (desktop) {
        // the menu's first item at the pointer, the reactions above it
        return Material(
          type: MaterialType.transparency,
          child: CustomMultiChildLayout(
            delegate: _MenuAtPointer(at),
            children: [
              LayoutId(id: _MenuPart.bar, child: bar),
              LayoutId(id: _MenuPart.card, child: card),
            ],
          ),
        );
      }
      return _LiftedMessage(
        animation: anim,
        from: from,
        out: m.outgoing,
        bubble:
            bubble ??
            Text(m.text, style: const TextStyle(fontSize: 15, height: 1.38)),
        bar: bar,
        card: card,
      );
    },
  );
  if (!context.mounted) return;
  if (pick == 'reply') {
    onReply?.call();
  } else if (pick == 'forward') {
    onForward?.call();
  } else if (pick == 'copy') {
    await copyWithSnack(context, m.text);
  } else if (pick == 'details') {
    await showMessageDetails(context, m);
  } else if (pick == 'delete' && onDelete != null) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.t('msg_delete_mine')),
        content: Text(s.t('msg_delete_mine_body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(s.t('cancel')),
          ),
          TextButton(
            key: const ValueKey('msg-delete-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: KestrelColors.of(ctx).danger,
            ),
            child: Text(s.t('delete_confirm')),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _runMessageAction(context, onDelete);
    }
  } else if (onReaction != null && pick != null) {
    final emoji = pick == 'more-reactions'
        ? await _pickReaction(
            context,
            desktop: desktop,
            picked: {
              for (final reaction in reactions)
                if (reaction.mine) reaction.emoji,
            },
            canRemove: canRemoveReaction,
          )
        : pick.startsWith('reaction:')
        ? pick.substring(9)
        : null;
    if (emoji != null && context.mounted) {
      if (!canRemoveReaction &&
          reactions.any((r) => r.mine && r.emoji == emoji)) {
        return;
      }
      await _runMessageAction(context, () => onReaction(emoji));
    }
  }
}

Future<void> _runMessageAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } on Object {
    if (!context.mounted) return;
    showNotice(
      context,
      Strings.of(context).t('msg_action_failed'),
      error: true,
    );
  }
}

Future<String?> _pickReaction(
  BuildContext context, {
  required bool desktop,
  required Set<String> picked,
  required bool canRemove,
}) {
  Widget picker(BuildContext ctx) {
    final s = Strings.of(ctx);
    final c = KestrelColors.of(ctx);
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        key: const ValueKey('reaction-picker'),
        frosted: true,
        borderRadius: BorderRadius.circular(26),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 340,
            maxHeight: MediaQuery.sizeOf(ctx).height * .65,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('reactions_more'),
                        style: TextStyle(
                          color: c.text,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(ctx).closeButtonTooltip,
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    for (final emoji in [
                      ...ReactionBar.emoji,
                      '🔥',
                      '🎉',
                      '👏',
                      '😊',
                      '😍',
                      '🤔',
                      '🙌',
                      '💯',
                      '👀',
                      '🤝',
                      '👍🏻',
                      '👎',
                      '💔',
                      '😡',
                    ])
                      Semantics(
                        selected: picked.contains(emoji),
                        child: IconButton(
                          key: ValueKey('reaction-picker-$emoji'),
                          style: IconButton.styleFrom(
                            fixedSize: const Size.square(44),
                            backgroundColor: picked.contains(emoji)
                                ? c.accentSoft
                                : null,
                          ),
                          onPressed: !canRemove && picked.contains(emoji)
                              ? null
                              : () => Navigator.pop(ctx, emoji),
                          icon: Text(
                            emoji,
                            style: const TextStyle(fontSize: 24),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  if (desktop) {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black26,
      builder: (ctx) => Center(child: picker(ctx)),
    );
  }
  return showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black26,
    builder: (ctx) => SafeArea(
      minimum: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: picker(ctx),
    ),
  );
}

class _MessageReactions extends StatelessWidget {
  const _MessageReactions({
    required this.reactions,
    required this.canRemoveReaction,
    this.onReaction,
  });

  final List<MessageReaction> reactions;
  final bool canRemoveReaction;
  final ValueChanged<String>? onReaction;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final grouped = <String, List<MessageReaction>>{};
    for (final r in reactions) {
      (grouped[r.emoji] ??= []).add(r);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final entry in grouped.entries)
            ActionChip(
              key: ValueKey('reaction-chip-${entry.key}'),
              onPressed:
                  onReaction == null ||
                      (!canRemoveReaction && entry.value.any((r) => r.mine))
                  ? null
                  : () => onReaction!(entry.key),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              shape: const StadiumBorder(),
              side: BorderSide(
                color: entry.value.any((r) => r.mine) ? c.accent : c.line,
              ),
              backgroundColor: entry.value.any((r) => r.mine)
                  ? c.accentSoft
                  : c.surface,
              label: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 3,
                children: [
                  Text(entry.key, style: const TextStyle(fontSize: 16)),
                  Text(
                    '${entry.value.length}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (entry.value.any((r) => r.pending))
                    Icon(Icons.schedule, size: 12, color: c.muted),
                ],
              ),
            ),
        ],
      ),
    );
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
  showNotice(context, Strings.of(context).t('copied'));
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
    return Builder(
      // the duration menu opens next to the switch
      builder: (anchor) => Switch(
        key: const ValueKey('contact-mute'),
        value: muted,
        onChanged: (v) async {
          final store = ref.read(notificationPrefsStoreProvider);
          if (!v) {
            await store.setMuted(chat.accountIdentity, address, false);
            return;
          }
          final choice = await pickMuteDuration(anchor);
          if (choice == null) return;
          await store.setMuted(
            chat.accountIdentity,
            address,
            true,
            until: choice.until,
          );
        },
      ),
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
    final peer = ref.watch(peerProvider(address)).value;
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
          AddressField(
            address: address,
            onCopy: () => copyWithSnack(context, address),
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
                key: const ValueKey('contact-paper'),
                title: s.t('contact_paper'),
                subtitle: s.t('contact_paper_hint'),
                trailing: paperable(chat)
                    ? const SizedBox.shrink()
                    : const SoonChip(),
                onTap: paperable(chat)
                    ? () => openPaperForChat(context, chat)
                    : null,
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
    final peer = ref.watch(peerProvider(address)).value;
    final deleteBlock = ref.watch(deleteBlockProvider(chat.id)).value;
    return Container(
      key: const ValueKey('contact-pane'),
      width: DesktopListPane.width,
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
          AddressField(
            address: address,
            desktop: true,
            onCopy: () => copyWithSnack(context, address),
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
                key: const ValueKey('contact-paper'),
                title: s.t('contact_paper_short'),
                subtitle: s.t('contact_paper_sub'),
                trailing: paperable(chat)
                    ? const SizedBox.shrink()
                    : const SoonChip(),
                onTap: paperable(chat)
                    ? () => openPaperForChat(context, chat)
                    : null,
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

/// Places a popup with its corner at the pointer, flipped up / left when it
/// does not fit, and kept inside the window.
enum _MenuPart { bar, card }

/// Desktop message menu at the click [at]: the card's top-left corner at
/// the pointer, like a native context menu (it opens left or up when there
/// is no room), and the reaction bar just above the card, or below it when
/// there is no room above.
class _MenuAtPointer extends MultiChildLayoutDelegate {
  _MenuAtPointer(this.at);
  final Offset at;

  static const margin = 8.0;
  static const gap = 8.0;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(size);
    final card = layoutChild(_MenuPart.card, loose);
    final bar = layoutChild(_MenuPart.bar, loose);
    double clampX(double x, double w) =>
        x.clamp(margin, math.max(margin, size.width - w - margin));
    double clampY(double y, double h) =>
        y.clamp(margin, math.max(margin, size.height - h - margin));

    var cx = at.dx;
    if (cx + card.width > size.width - margin) cx = at.dx - card.width;
    var cy = at.dy;
    if (cy + card.height > size.height - margin) cy = at.dy - card.height;
    cx = clampX(cx, card.width);
    cy = clampY(cy, card.height);

    var by = cy - gap - bar.height;
    if (by < margin) by = cy + card.height + gap;
    // keep the bar over the card's side the pointer is on
    final bx = cx < at.dx - 1 ? cx + card.width - bar.width : cx;
    positionChild(_MenuPart.card, Offset(cx, cy));
    positionChild(
      _MenuPart.bar,
      Offset(clampX(bx, bar.width), clampY(by, bar.height)),
    );
  }

  @override
  bool shouldRelayout(_MenuAtPointer old) => old.at != at;
}

/// Press and hold on a phone: the child sinks a little while the finger is
/// down, then [onLift] gets its place on screen (with a haptic tick).
class _PressToLift extends StatefulWidget {
  const _PressToLift({super.key, required this.onLift, required this.child});

  final ValueChanged<Rect> onLift;
  final Widget child;

  @override
  State<_PressToLift> createState() => _PressToLiftState();
}

class _PressToLiftState extends State<_PressToLift> {
  bool _down = false;

  void _set(bool v) {
    if (mounted && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressDown: (_) => _set(true),
    onLongPressCancel: () => _set(false),
    onLongPressStart: (_) {
      _set(false);
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      HapticFeedback.mediumImpact();
      widget.onLift(box.localToGlobal(Offset.zero) & box.size);
    },
    child: AnimatedScale(
      scale: _down ? 0.95 : 1,
      duration: Duration(milliseconds: _down ? 400 : 160),
      curve: Curves.easeOut,
      child: widget.child,
    ),
  );
}

/// The phone message menu: a blurred, dimmed chat; the bubble at its own
/// place, lifted, with the reaction bar above and the menu below. When they
/// do not fit, the three move together just far enough; a bubble too tall
/// for the screen is cut at the bottom.
class _LiftedMessage extends StatelessWidget {
  const _LiftedMessage({
    required this.animation,
    required this.from,
    required this.out,
    required this.bubble,
    required this.bar,
    required this.card,
  });

  final Animation<double> animation;
  final Rect? from;
  final bool out;
  final Widget bubble;
  final Widget bar;
  final Widget card;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final mq = MediaQuery.of(context);
    final size = mq.size;
    // no place known (opened from code): centred, as wide as a bubble
    final place =
        from ??
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: size.width * 0.78,
          height: 48,
        );
    final curve = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return AnimatedBuilder(
      animation: curve,
      builder: (context, _) {
        final t = curve.value;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                key: const ValueKey('message-menu-scrim'),
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14 * t, sigmaY: 14 * t),
                  child: ColoredBox(
                    color: Color.lerp(Colors.transparent, c.scrim, t)!,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: CustomMultiChildLayout(
                  delegate: _LiftLayout(
                    from: place,
                    out: out,
                    t: t,
                    top: mq.padding.top + 8,
                    bottom: size.height - mq.padding.bottom - 8,
                  ),
                  children: [
                    LayoutId(
                      id: _Lift.bubble,
                      child: SizedBox(
                        width: place.width,
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.topCenter,
                            maxHeight: double.infinity,
                            child: bubble,
                          ),
                        ),
                      ),
                    ),
                    LayoutId(id: _Lift.bar, child: _popIn(t, bar, top: true)),
                    LayoutId(
                      id: _Lift.card,
                      child: _popIn(t, card, top: false),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// The bar and the card grow out of the bubble's side.
  Widget _popIn(double t, Widget child, {required bool top}) => Opacity(
    opacity: t.clamp(0.0, 1.0),
    child: Transform.scale(
      scale: 0.6 + 0.4 * t,
      alignment: top
          ? (out ? Alignment.bottomRight : Alignment.bottomLeft)
          : (out ? Alignment.topRight : Alignment.topLeft),
      child: child,
    ),
  );
}

enum _Lift { bubble, bar, card }

class _LiftLayout extends MultiChildLayoutDelegate {
  _LiftLayout({
    required this.from,
    required this.out,
    required this.t,
    required this.top,
    required this.bottom,
  });

  final Rect from;
  final bool out;
  final double t;
  final double top;
  final double bottom;

  static const gap = 8.0;
  static const side = 8.0;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(
      Size(size.width - 2 * side, size.height),
    );
    final bar = layoutChild(_Lift.bar, loose);
    final card = layoutChild(_Lift.card, loose);
    // the bubble keeps its size, cut when the three cannot fit
    final room = bottom - top - bar.height - card.height - 2 * gap;
    final bubbleH = from.height.clamp(40.0, room < 40 ? 40.0 : room);
    layoutChild(
      _Lift.bubble,
      BoxConstraints.tightFor(width: from.width, height: bubbleH),
    );
    final total = bar.height + gap + bubbleH + gap + card.height;
    final wanted = from.top - gap - bar.height;
    final settled = wanted.clamp(
      top,
      (bottom - total) < top ? top : bottom - total,
    );
    // from where the finger held it to where it fits
    final y = wanted + (settled - wanted) * t;
    double x(double w) {
      final left = out ? from.right - w : from.left;
      return left.clamp(side, size.width - side - w);
    }

    positionChild(_Lift.bar, Offset(x(bar.width), y));
    positionChild(_Lift.bubble, Offset(from.left, y + bar.height + gap));
    positionChild(
      _Lift.card,
      Offset(x(card.width), y + bar.height + gap + bubbleH + gap),
    );
  }

  @override
  bool shouldRelayout(_LiftLayout old) =>
      old.from != from || old.t != t || old.top != top || old.bottom != bottom;
}
