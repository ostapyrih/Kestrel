import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/bridge_connection.dart';
import 'bridge/bridge_service.dart';
import 'bridge/bridge_store.dart';
import 'bridge/codec.dart';
import 'bridge/vault_service.dart';
import 'node/node_service.dart';
import 'platform.dart';
import 'storage/chat_target.dart';
import 'storage/database.dart';
import 'storage/repo.dart';

/// Overridden in `main()` / tests with the real instances.
final repoProvider = Provider<Repo>((ref) => throw UnimplementedError());
final nodeProvider = Provider<NodeService>((ref) => throw UnimplementedError());

final connectionProvider = StreamProvider<NodeConnection>((ref) async* {
  final n = ref.watch(nodeProvider);
  yield n.connection;
  yield* n.connectionChanges;
});

/// A forward being picked, or staged in the selected destination chat.
typedef ForwardDraft = ({String text, int? chatId});
final forwardDraftProvider = NotifierProvider<ForwardSelection, ForwardDraft?>(
  ForwardSelection.new,
);

class ForwardSelection extends Notifier<ForwardDraft?> {
  @override
  ForwardDraft? build() => null;

  void set(ForwardDraft? draft) => state = draft;
}

/// Selected account chip: null = all, `A`, `B`, or `R` (histories of other devices).
class AccountFilter extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? v) => state = v;
}

final accountFilterProvider = NotifierProvider<AccountFilter, String?>(
  AccountFilter.new,
);

/// Chat open in the right-hand pane of the wide (desktop) layout.
class SelectedChat extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int? id) => state = id;
}

final selectedChatProvider = NotifierProvider<SelectedChat, int?>(
  SelectedChat.new,
);

/// A conversation not created yet, open in the right-hand pane of the wide
/// layout (shown when no chat is selected). Set from the chat list's "new
/// chat" dialog and from the Nodes tab's "Message".
class DraftChat extends Notifier<ChatTarget?> {
  @override
  ChatTarget? build() => null;

  void open(ChatTarget? draft) => state = draft;
}

final draftChatProvider = NotifierProvider<DraftChat, ChatTarget?>(
  DraftChat.new,
);

/// Composer text of draft conversations that was typed but not sent. Kept in
/// memory for the session only (key: `ChatTarget.draftKey`); never stored.
class DraftTexts extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => {};

  void set(String key, String text) {
    // nobody watches the texts, so the map is mutated in place
    if (text.isEmpty) {
      state.remove(key);
    } else {
      state[key] = text;
    }
  }
}

final draftTextsProvider = NotifierProvider<DraftTexts, Map<String, String>>(
  DraftTexts.new,
);

final chatsProvider = StreamProvider<List<ChatRow>>((ref) {
  final repo = ref.watch(repoProvider);
  final f = ref.watch(accountFilterProvider);
  final forward = ref.watch(forwardDraftProvider);
  final pickingForward = forward != null && forward.chatId == null;
  // bridge off: only this device's own chats are shown (no histories of
  // other devices either: they are not even stored then)
  final mode = ref.watch(bridgeModeProvider);
  return repo.watch(() async {
    if (!mode) return repo.chats(accountIdentity: 'B');
    if (pickingForward) return repo.chats();
    if (f == 'R') return repo.remoteChats();
    final own = await repo.chats(accountIdentity: f);
    if (f != null) return own;
    final all = [...own, ...await repo.remoteChats()]
      ..sort((a, b) => (b.lastTs ?? 0).compareTo(a.lastTs ?? 0));
    return all;
  });
});

/// True when histories of other devices exist (shows the "other devices" chip).
final hasRemoteChatsProvider = StreamProvider<bool>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() async => (await repo.remoteChats()).isNotEmpty);
});

/// State of the history sync, for Settings.
final vaultStatusProvider = StreamProvider<VaultStatus>((ref) {
  final b = ref.watch(bridgeProvider);
  return b.repo.watch(b.vault.snapshot);
});

final chatProvider = StreamProvider.family<ChatRow?, int>((ref, id) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() => repo.chat(id));
});

final messagesProvider = StreamProvider.family<List<MessageRow>, int>((
  ref,
  id,
) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() => repo.messages(id));
});

final deliveryLogProvider = StreamProvider.family<List<LogRow>, int>((ref, id) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() => repo.log(id));
});

final chatReactionsProvider = StreamProvider.autoDispose
    .family<Map<String, List<MessageReaction>>, (String, String)>((ref, key) {
      final repo = ref.watch(repoProvider);
      final (identity, peer) = key;
      return repo.watch(() => repo.chatReactions(peer, identity: identity));
    });

/// Peers heard most recently ("heard nearby" in a new chat).
final peersProvider = StreamProvider<List<PeerRow>>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(
    () => repo.peers(limit: recentPeersLimit),
    on: DbTopics.onlyPeers,
  );
});

const recentPeersLimit = 30;

/// How many peers have been heard (Settings -> Network).
final peerCountProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(repo.peerCount, on: DbTopics.onlyPeers);
});

/// One announced peer (contact sheet and pane).
final peerProvider = StreamProvider.family<PeerRow?, String>((ref, hash) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() => repo.peer(hash), on: DbTopics.onlyPeers);
});

final settingProvider = StreamProvider.family<String?, String>((ref, key) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() => repo.getSetting(key), on: DbTopics.onlySettings);
});

/// The name of this device (Settings -> device name, platform default
/// otherwise): used in labels such as `B · Windows PC`.
final ownDeviceNameProvider = Provider<String>((ref) {
  final v = ref.watch(settingProvider(SettingKeys.deviceName)).value?.trim();
  return (v == null || v.isEmpty) ? defaultDeviceName() : v;
});

final bridgeEnabledProvider = StreamProvider<bool>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(repo.bridgeEnabled, on: DbTopics.onlySettings);
});

/// The single source of truth for the UI: true when the bridge mode is on.
/// Off = a plain single-identity LXMF messenger: no account chips, no A/B
/// badges or labels, no devices, rooms or pairing screens. Widgets watch this
/// instead of reading the setting themselves.
final bridgeModeProvider = Provider<bool>(
  (ref) => ref.watch(bridgeEnabledProvider).value ?? false,
);

/// True while the bridge sync runs (a progress indicator in the chat list).
final bridgeSyncingProvider = StreamProvider<bool>((ref) async* {
  final b = ref.watch(bridgeProvider);
  yield b.syncing;
  yield* b.syncingChanges;
});

/// Identity B facts shown in settings (available once the node is up).
typedef IdentityInfo = ({String address, String publicKey});

/// Rebuilds when the group (device list, name, keys) changes.
/// This device left its group or was removed ([NodeService.groupLeft]).
final groupLeftProvider = StreamProvider<GroupLeft>(
  (ref) => ref.watch(nodeProvider).groupLeft,
);

final groupChangesProvider = StreamProvider<int>((ref) async* {
  final g = ref.watch(nodeProvider).group;
  var n = 0;
  yield n;
  await for (final _ in g.changes) {
    yield ++n;
  }
});

/// Completes once the node has started (its keys and group are loaded).
final nodeReadyProvider = FutureProvider<void>(
  (ref) => ref.watch(nodeProvider).ready,
);

final identityInfoProvider = FutureProvider<IdentityInfo>((ref) async {
  ref.watch(groupChangesProvider);
  final n = ref.watch(nodeProvider);
  await n.ready;
  return (address: n.addressHex, publicKey: n.publicKeyHex);
});

String serverLabel(String? host, String? port) =>
    '${host ?? defaultServerHost}:${port ?? defaultServerPort}';

// ------------------------------------------------------------------- bridge

final bridgeProvider = Provider<BridgeService>(
  (ref) => throw UnimplementedError(),
);

final bridgeStatusProvider = StreamProvider<BridgeStatus>((ref) async* {
  final b = ref.watch(bridgeProvider);
  yield b.status;
  yield* b.statusChanges;
});

/// Device registry cache (names for the origin-device label, devices screen).
final bridgeDevicesProvider = StreamProvider<List<DeviceRecord>>((ref) {
  final b = ref.watch(bridgeProvider);
  return b.repo.watch(b.store.devices);
});

final bridgeConfiguredProvider = StreamProvider<bool>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() async {
    final k = await repo.getSetting(SettingKeys.bridgePubkey);
    return k != null && k.length == 128;
  });
});

final bridgeRevokedProvider = StreamProvider<bool>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(
    () async => (await repo.getSetting(SettingKeys.bridgeRevoked)) == '1',
  );
});

final rrcRoomsProvider = StreamProvider<List<RrcRoomRow>>((ref) {
  final b = ref.watch(bridgeProvider);
  return b.repo.watch(b.store.rooms);
});

typedef RoomKey = ({String hub, String room});

final rrcMessagesProvider = StreamProvider.family<List<RrcMessageRow>, RoomKey>(
  (ref, k) {
    final b = ref.watch(bridgeProvider);
    return b.repo.watch(() => b.store.rrcMessages(k.hub, k.room));
  },
);
