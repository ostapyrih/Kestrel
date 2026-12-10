import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../lora/lora_providers.dart';
import '../node/node_service.dart';
import '../platform.dart';
import '../providers.dart';
import '../storage/chat_target.dart';
import '../storage/repo.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'chat_screen.dart';
import 'bridge_widgets.dart';
import 'delete_chat.dart';
import 'group_screens.dart';
import 'home_shell.dart' show HomeSection, homeSectionProvider;
import 'new_chat_screen.dart';
import 'rooms_screen.dart';
import 'widgets.dart';

class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key});

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  /// Multi-select mode: ids of the selected chats (null = not selecting).
  Set<int>? _sel;
  ChatFilter _filter = ChatFilter.all;
  bool _searching = false;
  String _query = '';
  String _forwardQuery = '';

  /// Desktop search field, focused by Ctrl+K / ⌘K.
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggle(int id) {
    final sel = {...?_sel};
    if (!sel.remove(id)) sel.add(id);
    setState(() => _sel = sel.isEmpty ? null : sel);
  }

  Future<void> _deleteSelected(List<ChatRow> all) async {
    final chats = [
      for (final c in all)
        if (_sel?.contains(c.id) ?? false) c,
    ];
    final done = await deleteChatsFlow(context, ref, chats);
    if (done && mounted) setState(() => _sel = null);
  }

  /// Right click (desktop): a context menu with the delete action.
  Future<void> _contextMenu(ChatRow chat, Offset at) async {
    final s = Strings.of(context);
    final reason = await ref.read(nodeProvider).deleteBlockReason([chat.id]);
    if (!mounted) return;
    final pick = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(
          key: const ValueKey('menu-select'),
          value: 'select',
          child: Text(s.t('select')),
        ),
        PopupMenuItem(
          key: const ValueKey('menu-delete'),
          value: 'delete',
          enabled: reason == null,
          child: Text(
            reason == null
                ? s.t('delete_chat')
                : '${s.t('delete_chat')} · ${s.t(reason)}',
          ),
        ),
      ],
    );
    if (!mounted) return;
    if (pick == 'select') _toggle(chat.id);
    if (pick == 'delete') {
      final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
      final done = await deleteChatsFlow(context, ref, [chat]);
      if (done && wide && ref.read(selectedChatProvider) == chat.id) {
        ref.read(selectedChatProvider.notifier).select(null);
      }
    }
  }

  Future<void> _newChat() async {
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    if (!wide) {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const NewChatScreen()));
      return;
    }
    // desktop: a dialog over the chat list (DesktopNewChat.dc.html)
    final target = await showKDialog<ChatTarget>(
      context,
      (_) => const NewChatScreen(returnTarget: true, dialog: true),
    );
    if (!mounted || target == null) return;
    if (target.chatId != null) {
      ref.read(draftChatProvider.notifier).open(null);
      ref.read(selectedChatProvider.notifier).select(target.chatId);
    } else {
      ref.read(selectedChatProvider.notifier).select(null);
      ref.read(draftChatProvider.notifier).open(target);
    }
  }

  bool _matches(ChatRow c) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return c.displayTitle.toLowerCase().contains(q) ||
        (c.lastText?.toLowerCase().contains(q) ?? false) ||
        (c.peerHash?.contains(q) ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final chats = ref.watch(chatsProvider);
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final selected = ref.watch(selectedChatProvider);
    final forward = ref.watch(forwardDraftProvider);
    final pickingForward = forward != null && forward.chatId == null;
    ref.listen(forwardDraftProvider, (previous, next) {
      if (previous?.chatId == null && previous != null && next != previous) {
        setState(() => _forwardQuery = '');
      }
    });
    final draft = ref.watch(draftChatProvider);
    final bridgeMode = ref.watch(bridgeModeProvider);
    final roomsOn =
        bridgeMode && (ref.watch(bridgeConfiguredProvider).value ?? false);
    final sel = _sel;
    final chatList = chats.value ?? const <ChatRow>[];

    Widget tile(ChatRow chat) => ChatTile(
      chat: chat,
      compact: wide,
      selected: wide && selected == chat.id,
      selecting: !pickingForward && sel != null,
      checked: sel?.contains(chat.id) ?? false,
      onLongPress: !pickingForward && isDeletable(chat)
          ? () => _toggle(chat.id)
          : null,
      onSecondaryTap: !pickingForward && isDeletable(chat)
          ? (at) => _contextMenu(chat, at)
          : null,
      onTap: pickingForward
          ? () {
              if (chat.isRemote || chat.peerHash == null) return;
              ref.read(forwardDraftProvider.notifier).set((
                text: forward.text,
                chatId: chat.id,
              ));
              if (wide) {
                ref.read(draftChatProvider.notifier).open(null);
                ref.read(selectedChatProvider.notifier).select(chat.id);
              } else {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ChatScreen(chatId: chat.id),
                  ),
                );
              }
            }
          : sel != null
          ? () => isDeletable(chat) ? _toggle(chat.id) : null
          : wide
          ? () {
              ref.read(draftChatProvider.notifier).open(null);
              ref.read(selectedChatProvider.notifier).select(chat.id);
            }
          : null,
    );

    final Widget body;
    if (_filter == ChatFilter.rooms && !pickingForward) {
      body = ListView(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
        children: [
          Text(
            s.t('rooms_soon'),
            key: const ValueKey('rooms-soon'),
            style: TextStyle(color: c.muted, fontSize: 13, height: 1.45),
          ),
          if (roomsOn) ...[
            const SizedBox(height: 14),
            SettingsCard(
              padding: EdgeInsets.zero,
              children: [
                KestrelRow(
                  key: const ValueKey('rooms-bridge'),
                  title: s.t('rooms'),
                  subtitle: s.account('A'),
                  onTap: _openRooms,
                ),
              ],
            ),
          ],
        ],
      );
    } else {
      body = chats.when(
        data: (all) {
          final list = [
            for (final ch in all)
              if (pickingForward
                  ? !ch.isRemote &&
                        ch.peerHash != null &&
                        ch.kind == 'lxmf' &&
                        ch.displayTitle.toLowerCase().contains(
                          _forwardQuery.trim().toLowerCase(),
                        )
                  : _matches(ch))
                ch,
          ];
          if (all.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  s.t('chats_empty'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.muted),
                ),
              ),
            );
          }
          if (list.isEmpty) {
            return Center(
              child: Text(
                s.t('search_none'),
                key: const ValueKey('search-none'),
                style: TextStyle(color: c.muted),
              ),
            );
          }
          return ListView.builder(
            padding: EdgeInsets.only(
              top: wide ? 0 : 4,
              bottom: 12 + bottomInset,
            ),
            itemCount: list.length,
            itemBuilder: (_, i) => tile(list[i]),
          );
        },
        loading: () => const Center(
          child: RepaintBoundary(child: CircularProgressIndicator()),
        ),
        error: (e, _) => Center(child: Text('$e')),
      );
    }

    final header = pickingForward
        ? SafeArea(
            bottom: false,
            child: Column(
              children: [
                ListTile(
                  title: Text(s.t('msg_forward_to')),
                  trailing: IconButton(
                    tooltip: s.t('cancel'),
                    icon: const Icon(Icons.close),
                    onPressed: () =>
                        ref.read(forwardDraftProvider.notifier).set(null),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: SearchField(
                    hint: s.t('search_hint'),
                    onChanged: (value) => setState(() => _forwardQuery = value),
                  ),
                ),
              ],
            ),
          )
        : sel != null
        ? _SelectionBar(
            count: sel.length,
            onClose: () => setState(() => _sel = null),
            onDelete: () => _deleteSelected(chatList),
          )
        : wide
        ? _DesktopListHeader(
            searchFocus: _searchFocus,
            filter: _filter,
            onFilter: (f) => setState(() => _filter = f),
            onQuery: (q) => setState(() => _query = q),
            onNewChat: _newChat,
            onRooms: roomsOn ? _openRooms : null,
          )
        : _ChatsHeader(
            filter: _filter,
            onFilter: (f) => setState(() => _filter = f),
            searching: _searching,
            onSearch: () => setState(() {
              _searching = !_searching;
              if (!_searching) _query = '';
            }),
            onQuery: (q) => setState(() => _query = q),
            onNewChat: _newChat,
            onRooms: roomsOn ? _openRooms : null,
          );

    final list = Scaffold(
      backgroundColor: wide ? c.surface : null,
      body: Column(
        children: [
          header,
          // bridge off = a plain messenger: no account chips at all
          if (!pickingForward && bridgeMode && _filter != ChatFilter.rooms) ...[
            const AccountSwitcher(),
            if (ref.watch(bridgeSyncingProvider).value ?? false)
              RepaintBoundary(
                child: LinearProgressIndicator(
                  key: const ValueKey('bridge-syncing'),
                  semanticsLabel: s.t('bridge_syncing'),
                ),
              ),
          ],
          // history sync runs by itself (it resumes when a sibling device
          // comes online): only a thin bar while history is arriving, no
          // text; its state lives in Settings -> My devices
          if (ref.watch(historyBackfillProvider) case AsyncData(:final value?)
              when value.active && !value.done && value.issue == null)
            RepaintBoundary(
              child: LinearProgressIndicator(
                key: const ValueKey('history-syncing'),
                minHeight: 2,
                value: (value.fraction ?? 0) > 0 ? value.fraction : null,
                semanticsLabel: s.t('history_syncing'),
              ),
            ),
          Expanded(child: body),
        ],
      ),
    );
    if (!wide) return list;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _newChat,
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): _newChat,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _searchFocus.requestFocus,
      },
      child: Row(
        children: [
          DesktopSideCard(child: list),
          Expanded(
            child: DesktopMainCard(
              child: selected != null
                  ? ChatScreen(
                      key: ValueKey('chat-$selected'),
                      chatId: selected,
                    )
                  : draft != null
                  ? ChatScreen(
                      key: ValueKey('draft-${draft.draftKey}'),
                      draft: draft,
                      onCreated: (id) {
                        ref.read(draftChatProvider.notifier).open(null);
                        ref.read(selectedChatProvider.notifier).select(id);
                      },
                    )
                  : Scaffold(
                      body: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            KIcon(KIcons.chats, size: 40, color: c.muted),
                            const SizedBox(height: 12),
                            Text(
                              s.t('chat_select'),
                              style: TextStyle(color: c.muted),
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

  void _openRooms() =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const RoomsScreen()));
}

/// What the chat list shows.
enum ChatFilter { all, people, rooms }

/// Phone: glass top bar with the large title, search, new chat, the filter
/// and the connection chips (Main.dc.html).
class _ChatsHeader extends ConsumerWidget {
  const _ChatsHeader({
    required this.filter,
    required this.onFilter,
    required this.searching,
    required this.onSearch,
    required this.onQuery,
    required this.onNewChat,
    required this.onRooms,
  });

  final ChatFilter filter;
  final ValueChanged<ChatFilter> onFilter;
  final bool searching;
  final VoidCallback onSearch;
  final ValueChanged<String> onQuery;
  final VoidCallback onNewChat;
  final VoidCallback? onRooms;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    return GlassSurface(
      shareBackdrop: GlassSurface.plainBehindBar(context),
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('chats_title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                    if (onRooms != null) ...[
                      RoundIconButton(
                        key: const ValueKey('open-rooms'),
                        kicon: KIcons.chats,
                        tooltip: s.t('rooms'),
                        onPressed: onRooms,
                      ),
                      const SizedBox(width: 10),
                    ],
                    RoundIconButton(
                      key: const ValueKey('chat-search'),
                      frosted: true,
                      kicon: searching ? KIcons.close : KIcons.search,
                      tooltip: s.t('search_chats'),
                      onPressed: onSearch,
                    ),
                    const SizedBox(width: 10),
                    RoundIconButton(
                      key: const ValueKey('new-chat'),
                      kicon: KIcons.plus,
                      tooltip: s.t('new_chat'),
                      filled: true,
                      onPressed: onNewChat,
                    ),
                  ],
                ),
                if (searching) ...[
                  const SizedBox(height: 10),
                  SearchField(
                    key: const ValueKey('chat-search-field'),
                    autofocus: true,
                    hint: s.t('search_hint'),
                    onChanged: onQuery,
                  ),
                ],
                const SizedBox(height: 10),
                KestrelSegmented<ChatFilter>(
                  keyPrefix: 'chat-filter',
                  values: ChatFilter.values,
                  labels: [
                    s.t('filter_all'),
                    s.t('filter_people'),
                    s.t('filter_rooms'),
                  ],
                  selected: filter,
                  onChanged: onFilter,
                ),
                const SizedBox(height: 10),
                const StatusChips(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Desktop: title with the new chat button, a search field and the filter
/// (DesktopChatList.dc.html).
class _DesktopListHeader extends StatelessWidget {
  const _DesktopListHeader({
    required this.searchFocus,
    required this.filter,
    required this.onFilter,
    required this.onQuery,
    required this.onNewChat,
    required this.onRooms,
  });

  final FocusNode searchFocus;
  final ChatFilter filter;
  final ValueChanged<ChatFilter> onFilter;
  final ValueChanged<String> onQuery;
  final VoidCallback onNewChat;
  final VoidCallback? onRooms;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.t('chats_title'),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onRooms != null) ...[
                RoundIconButton(
                  key: const ValueKey('open-rooms'),
                  kicon: KIcons.chats,
                  tooltip: s.t('rooms'),
                  onPressed: onRooms,
                  size: 34,
                  iconSize: 18,
                ),
                const SizedBox(width: 8),
              ],
              RoundIconButton(
                key: const ValueKey('new-chat'),
                kicon: KIcons.plus,
                tooltip: '${s.t('new_chat')} (${shortcutLabel('N')})',
                filled: true,
                size: 34,
                iconSize: 18,
                onPressed: onNewChat,
              ),
            ],
          ),
          const SizedBox(height: 12),
          SearchField(
            key: const ValueKey('chat-search-field'),
            hint: '${s.t('search_chats')} (${shortcutLabel('K')})',
            focusNode: searchFocus,
            dense: true,
            onChanged: onQuery,
          ),
          const SizedBox(height: 12),
          KestrelSegmented<ChatFilter>(
            keyPrefix: 'chat-filter',
            values: ChatFilter.values,
            labels: [
              s.t('filter_all'),
              s.t('filter_people'),
              s.t('filter_rooms_rrc'),
            ],
            selected: filter,
            onChanged: onFilter,
          ),
          const SizedBox(height: 10),
          const StatusChips(),
        ],
      ),
    );
  }
}

/// `StatusChips.dc.html`: server, LoRa and the device group at a glance: `Сервер`,
/// `LoRa · 22 дБм`, `3 пристрої`.
class StatusChips extends ConsumerWidget {
  const StatusChips({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final conn = ref.watch(connectionProvider).value ?? NodeConnection.offline;
    final lora = switch (ref.watch(loraViewProvider)) {
      // what the board actually transmits (it caps the setting at its
      // own maximum), as on the LoRa tab
      AsyncData(:final value) when value.connected =>
        value.status?.reportedTxPower ?? value.settings.txPower,
      _ => null,
    };
    ref.watch(groupChangesProvider);
    var devices = 0;
    try {
      devices = ref.read(nodeProvider).group.devices.length;
    } on Object {
      // no group yet (tests, first start)
    }
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        StatusChip(
          key: const ValueKey('chip-server'),
          frosted: true,
          switch (conn) {
            NodeConnection.online => s.t('chip_server'),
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
        // always shown (StatusChips.dc.html): the power when a radio is
        // connected, "off" otherwise; opens the LoRa section
        StatusChip(
          key: const ValueKey('chip-lora'),
          frosted: true,
          lora != null
              ? s.t('chip_lora', {'p': '$lora'})
              : s.t('chip_lora_off'),
          dot: true,
          tone: lora != null ? ChipTone.lora : ChipTone.plain,
          onTap: () =>
              ref.read(homeSectionProvider.notifier).select(HomeSection.lora),
        ),
        if (devices > 1)
          StatusChip(
            key: const ValueKey('chip-devices'),
            frosted: true,
            devicesLabel(s, devices),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const MyDevicesScreen()),
            ),
          ),
      ],
    );
  }
}

/// `3 пристрої` / `5 пристроїв` (Ukrainian plural), `3 devices`.
String devicesLabel(Strings s, int n) {
  if (s.lang == 'en') return '$n devices';
  final d = n % 10, h = n % 100;
  final word = d == 1 && h != 11
      ? 'пристрій'
      : (d >= 2 && d <= 4 && (h < 12 || h > 14))
      ? 'пристрої'
      : 'пристроїв';
  return '$n $word';
}

/// Replaces the header while chats are being selected.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onClose,
    required this.onDelete,
  });

  final int count;
  final VoidCallback onClose;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    return GlassSurface(
      shareBackdrop: GlassSurface.plainBehindBar(context),
      border: false,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('select-close'),
                icon: KIcon(KIcons.close, color: c.text),
                onPressed: onClose,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  s.t('selected_n', {'n': '$count'}),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                key: const ValueKey('select-delete'),
                style: TextButton.styleFrom(foregroundColor: c.danger),
                onPressed: onDelete,
                child: Text(s.t('delete_chat')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `B · <device name>` / `A (міст)` (disabled until the bridge exists) / `Усі`.
class AccountSwitcher extends ConsumerWidget {
  const AccountSwitcher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final sel = ref.watch(accountFilterProvider);
    final notifier = ref.read(accountFilterProvider.notifier);
    final configured = ref.watch(bridgeConfiguredProvider).value ?? false;
    final bridgeStatus = ref.watch(bridgeStatusProvider).value;
    final help = (configured && bridgeStatus != null)
        ? bridgeStateHelp(s, bridgeStatus)
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('chip-B'),
                label: Text(s.account('B')),
                selected: sel == 'B',
                onSelected: (_) => notifier.select('B'),
              ),
              Tooltip(
                message: s.t('bridge_hint'),
                child: ChoiceChip(
                  key: const ValueKey('chip-A'),
                  label: Text(s.account('A')),
                  selected: sel == 'A',
                  // Enabled once the bridge is configured.
                  onSelected: configured ? (_) => notifier.select('A') : null,
                ),
              ),
              if (ref.watch(hasRemoteChatsProvider).value ?? false)
                ChoiceChip(
                  key: const ValueKey('chip-R'),
                  label: Text(s.t('account_other')),
                  selected: sel == 'R',
                  onSelected: (_) => notifier.select('R'),
                ),
              ChoiceChip(
                key: const ValueKey('chip-all'),
                label: Text(s.t('account_all')),
                selected: sel == null,
                onSelected: (_) => notifier.select(null),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (configured && bridgeStatus != null) ...[
            BridgeIndicator(bridgeStatus),
            if (help != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  help,
                  key: const ValueKey('bridge-help'),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ] else
            Text(
              '${s.account('A')}: ${s.t('bridge_hint')}',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.outline),
            ),
        ],
      ),
    );
  }
}

class ChatTile extends ConsumerWidget {
  const ChatTile({
    super.key,
    required this.chat,
    this.selected = false,
    this.onTap,
    this.selecting = false,
    this.checked = false,
    this.onLongPress,
    this.onSecondaryTap,
    this.compact = false,
  });
  final ChatRow chat;
  final bool selected;

  /// Desktop list: 40 px avatars, smaller type (DesktopChatList.dc.html).
  final bool compact;

  /// Multi-select mode: a check mark replaces the avatar.
  final bool selecting;
  final bool checked;
  final VoidCallback? onLongPress;

  /// Right click / secondary tap, with the global position.
  final void Function(Offset at)? onSecondaryTap;

  /// Overrides the default push navigation (two-pane layout).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final title = chat.displayTitle;
    final bridgeMode = ref.watch(bridgeModeProvider);
    final avatar = compact ? 40.0 : 48.0;
    final row = Material(
      color: selected || checked ? c.accentSoft : Colors.transparent,
      child: InkWell(
        onLongPress: onLongPress,
        onTap:
            onTap ??
            () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatScreen(chatId: chat.id),
              ),
            ),
        child: Container(
          // phone rows are separated by a line (`.row`), desktop rows not
          decoration: compact
              ? null
              : BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.line)),
                ),
          padding: compact
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 9)
              : const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              if (selecting && checked)
                Container(
                  key: const ValueKey('chat-checked'),
                  width: avatar,
                  height: avatar,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.accent,
                    shape: BoxShape.circle,
                  ),
                  child: KIcon(KIcons.check, size: 20, color: c.onAccent),
                )
              else
                KestrelAvatar(name: title, size: avatar),
              SizedBox(width: compact ? 10 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: compact ? 14 : 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (chat.lastTransport == 'lora') ...[
                                const SizedBox(width: 6),
                                const LoraTag(key: ValueKey('chat-lora')),
                              ],
                              if (bridgeMode) ...[
                                const SizedBox(width: 6),
                                if (chat.isRemote)
                                  Flexible(
                                    child: IdentityBadge(
                                      'B',
                                      key: const ValueKey('badge-remote'),
                                      label: s.account(
                                        'B',
                                        device: chat.remoteDeviceName,
                                      ),
                                    ),
                                  )
                                else if (chat.accountIdentity == 'A')
                                  Flexible(
                                    child: IdentityBadge(chat.accountIdentity),
                                  ),
                              ],
                            ],
                          ),
                        ),
                        if (chat.lastTs != null) ...[
                          const SizedBox(width: 6),
                          Text(
                            formatChatTime(s, chat.lastTs!),
                            style: TextStyle(
                              color: c.muted,
                              fontSize: compact ? 12 : 13,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _previewText(s, chat.lastText) ??
                                (chat.peerHash == null
                                    ? ''
                                    : shortAddress(chat.peerHash!)),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.muted,
                              fontSize: compact ? 13 : 14,
                            ),
                          ),
                        ),
                        if (chat.unread > 0 && !selected) ...[
                          const SizedBox(width: 8),
                          CountBadge(chat.unread),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return onSecondaryTap == null
        ? row
        : GestureDetector(
            key: ValueKey('chat-tile-${chat.id}'),
            onSecondaryTapUp: (d) => onSecondaryTap!(d.globalPosition),
            child: row,
          );
  }
}

/// `a3f2…9c1e`: the short form of an address in the new design.
String shortAddress(String h) =>
    h.length <= 9 ? h : '${h.substring(0, 4)}…${h.substring(h.length - 4)}';

/// Time in the chat list: `14:32` today, "Вчора", the weekday within a
/// week (`Пн`), else `dd.mm`.
String formatChatTime(Strings s, int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  final day = DateTime(d.year, d.month, d.day);
  final today = DateTime(now.year, now.month, now.day);
  String two(int n) => n.toString().padLeft(2, '0');
  final diff = today.difference(day).inDays;
  if (diff == 0) return '${two(d.hour)}:${two(d.minute)}';
  if (diff == 1) return s.t('day_yesterday');
  if (diff > 1 && diff < 7) return s.t('weekday_${d.weekday}');
  if (d.year == now.year) return '${two(d.day)}.${two(d.month)}';
  return '${two(d.day)}.${two(d.month)}.${d.year % 100}';
}

/// The chat list's last line: a voice message reads as one, not as its
/// file name.
String? _previewText(Strings s, String? text) => text == null
    ? null
    : RegExp(r'^📎 voice(-[3-9])?\.c2$').hasMatch(text.trim())
    ? '🎤 ${s.t('attach_voice_title')}'
    : text;
