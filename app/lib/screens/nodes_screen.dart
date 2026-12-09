import 'package:flutter/services.dart';

import '../storage/database.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';

import '../l10n/strings.dart';
import '../node/heard.dart';
import '../node/heard_providers.dart';
import '../nomadnet/nomad_providers.dart';
import '../platform.dart';
import '../providers.dart';
import '../storage/repo.dart' show shortHash;
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_widgets.dart';
import 'chat_screen.dart';
import 'group_screens.dart' show agoText;
import 'home_shell.dart';
import 'nodes_map_screen.dart';
import 'propagation_nodes_screen.dart';

/// A filter of the Nodes tab: everything, or one [HeardKind].
typedef NodesQuery = ({HeardKind? kind, String search});

/// Heard destinations for a filter and a search, most recent first.
final heardListProvider = StreamProvider.family<List<HeardRow>, NodesQuery>((
  ref,
  q,
) {
  final s = ref.watch(heardStoreProvider);
  return s.watch(
    () => s.list(kind: q.kind, search: q.search),
    coalesce: AppDatabase.announceCoalesce,
  );
});

/// How many destinations are known for a filter (all kinds with null).
final heardCountProvider = StreamProvider.family<int, HeardKind?>((ref, k) {
  final s = ref.watch(heardStoreProvider);
  return s.watch(
    () => s.count(kind: k),
    coalesce: AppDatabase.announceCoalesce,
  );
});

String _plural(Strings s, String key, int n) {
  final form = n % 10 == 1 && n % 100 != 11
      ? 'one'
      : n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)
      ? 'few'
      : 'many';
  return s.t('${key}_$form', {'n': '$n'});
}

String _ago(Strings s, int ms) {
  final sec = ((DateTime.now().millisecondsSinceEpoch - ms) / 1000)
      .round()
      .clamp(0, 1 << 31);
  if (sec < 60) return s.t('nodes_ago_now');
  return s.t('nodes_ago', {'ago': agoText(s, sec)});
}

String heardName(HeardRow r) {
  final n = visibleName(r.name);
  return n.isEmpty ? shortHash(r.hash) : n;
}

/// Names shown by more than one row: those rows also show the address.
Set<String> _repeatedNames(List<HeardRow> rows) {
  final seen = <String>{};
  final twice = <String>{};
  for (final r in rows) {
    if (r.name.isEmpty) continue;
    final n = heardName(r);
    if (!seen.add(n)) twice.add(n);
  }
  return twice;
}

/// "людина · 2 стрибки · 1 хв тому".
String _sub(Strings s, HeardRow r, {bool address = false}) => [
  s.t('nodes_kind_${r.kind.id}'),
  if (address) shortHash(r.hash),
  if (r.hops != null) _plural(s, 'nodes_hops', r.hops!),
  _ago(s, r.lastSeen),
].join(' · ');

/// Opens what [r] is: a chat with a person, a page in the browser, the
/// mail node list. Room hubs wait for native RRC.
Future<void> openHeard(BuildContext context, WidgetRef ref, HeardRow r) async {
  final s = Strings.of(context);
  switch (r.kind) {
    case HeardKind.person:
      final node = ref.read(nodeProvider);
      try {
        final target = await node.openChat(r.hash);
        if (!context.mounted) return;
        if (MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint) {
          // desktop: the chat opens in the Chats pane, not over the shell
          ref.read(selectedChatProvider.notifier).select(target.chatId);
          ref
              .read(draftChatProvider.notifier)
              .open(target.isDraft ? target : null);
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
      } on Object {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.t('nodes_open_failed'))));
      }
    case HeardKind.page:
      ref
          .read(nomadServiceProvider)
          .browser
          .go(NomadUrl(fromHex(r.hash), nomadDefaultPath));
      ref.read(homeSectionProvider.notifier).select(HomeSection.browser);
    case HeardKind.prop:
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PropagationNodesScreen()),
      );
    case HeardKind.hub:
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('nodes_hub_soon'))));
  }
}

/// The square / round avatar of `Nodes.dc.html`, tinted by kind.
class HeardAvatar extends StatelessWidget {
  const HeardAvatar({super.key, required this.row, this.size = 38});
  final HeardRow row;
  final double size;

  @override
  Widget build(BuildContext context) => KestrelAvatar(
    name: heardName(row),
    size: size,
    square: row.kind != HeardKind.person,
    accent: row.kind == HeardKind.page,
    lora: row.kind == HeardKind.prop,
  );
}

/// The Nodes section (`Nodes.dc.html`, `DesktopNodes.dc.html`): people,
/// pages, room hubs and mail nodes heard from announces, with the LoRa tag
/// for those heard over a radio (this device's or a sibling's).
class NodesScreen extends ConsumerStatefulWidget {
  const NodesScreen({super.key});

  @override
  ConsumerState<NodesScreen> createState() => _NodesScreenState();
}

class _NodesScreenState extends ConsumerState<NodesScreen> {
  static const _filters = <HeardKind?>[
    null,
    HeardKind.person,
    HeardKind.page,
    HeardKind.hub,
    HeardKind.prop,
  ];

  final _search = TextEditingController();
  HeardKind? _kind;
  String? _selected;

  /// Desktop: the map in the right pane instead of a node.
  bool _map = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  NodesQuery get _query => (kind: _kind, search: _search.text.trim());

  Widget _segments(Strings s) => KestrelSegmented<HeardKind?>(
    keyPrefix: 'nodes-filter',
    values: _filters,
    labels: [for (final k in _filters) s.t('nodes_filter_${k?.id ?? 'all'}')],
    selected: _kind,
    onChanged: (k) => setState(() => _kind = k),
  );

  Widget _searchField(Strings s, {bool dense = false}) => SearchField(
    key: const ValueKey('nodes-search'),
    controller: _search,
    hint: s.t('nodes_search'),
    dense: dense,
    onChanged: (_) => setState(() {}),
  );

  Widget _empty(Strings s) => EmptyState(
    s.t(_query.search.isEmpty ? 'nodes_empty' : 'nodes_empty_search'),
    key: const ValueKey('nodes-empty'),
  );

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final rows = ref.watch(heardListProvider(_query)).value ?? const [];
    final total = ref.watch(heardCountProvider(null)).value ?? 0;
    if (MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint) {
      return _desktop(context, s, rows, total);
    }
    final c = KestrelColors.of(context);
    final newest = rows.isEmpty ? null : rows.first.lastSeen;
    final repeated = _repeatedNames(rows);
    return Scaffold(
      appBar: TabTopBar(
        title: s.t('tab_nodes_full'),
        actions: [
          RoundIconButton(
            key: const ValueKey('nodes-map-open'),
            kicon: KIcons.map,
            tooltip: s.t('nodes_map'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const NodesMapScreen()),
            ),
          ),
        ],
      ),
      body: HeaderListLayout(
        card: false,
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 24),
        bottomInset: MediaQuery.paddingOf(context).bottom,
        gap: 10,
        header: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _segments(s),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _searchField(s),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(
              [
                _plural(s, 'nodes_heard', total),
                if (newest != null)
                  s.t('nodes_updated', {'ago': _ago(s, newest)}),
              ].join(' · '),
              key: const ValueKey('nodes-count'),
              style: TextStyle(color: c.muted, fontSize: 12.5),
            ),
          ),
        ],
        empty: _empty(s),
        items: [
          for (final r in rows)
            _NodeRow(
              row: r,
              address: repeated.contains(heardName(r)),
              onTap: () => openHeard(context, ref, r),
            ),
        ],
      ),
    );
  }

  Widget _desktop(
    BuildContext context,
    Strings s,
    List<HeardRow> rows,
    int total,
  ) {
    final c = KestrelColors.of(context);
    final repeated = _repeatedNames(rows);
    HeardRow? sel;
    for (final r in rows) {
      if (r.hash == _selected) sel = r;
    }
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopListPane(
            title: s.t('tab_nodes_full'),
            note: Text(
              s.t('nodes_heard_short', {'n': '$total'}),
              key: const ValueKey('nodes-count'),
            ),
            actions: [
              RoundIconButton(
                key: const ValueKey('nodes-map-open'),
                kicon: KIcons.map,
                tooltip: s.t('nodes_map'),
                size: 32,
                iconSize: 17,
                filled: _map,
                onPressed: () => setState(() {
                  _map = !_map;
                  if (_map) _selected = null;
                }),
              ),
            ],
            segments: _segments(s),
            search: _searchField(s, dense: true),
            child: rows.isEmpty
                ? _empty(s)
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) => _NodeRow(
                      row: rows[i],
                      address: repeated.contains(heardName(rows[i])),
                      desktop: true,
                      selected: rows[i].hash == _selected,
                      onTap: () => setState(() {
                        _selected = rows[i].hash;
                        _map = false;
                      }),
                    ),
                  ),
          ),
          Expanded(
            child: DesktopMainCard(
              child: _map
                  ? const NodesMapView()
                  : sel == null
                  ? Center(
                      child: Text(
                        s.t('nodes_pick'),
                        style: TextStyle(color: c.muted),
                      ),
                    )
                  : _NodeDetail(row: sel),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row: avatar, name with the LoRa tag, "kind · hops · when".
class _NodeRow extends StatelessWidget {
  const _NodeRow({
    required this.row,
    required this.onTap,
    this.desktop = false,
    this.selected = false,
    this.address = false,
  });

  final HeardRow row;
  final VoidCallback onTap;
  final bool desktop;
  final bool selected;

  /// Another row has the same name: show the short address too.
  final bool address;

  @override
  Widget build(BuildContext context) => ListRow(
    key: ValueKey('nodes-row-${row.hash}'),
    leading: HeardAvatar(row: row, size: desktop ? 36 : 38),
    title: heardName(row),
    subtitle: _sub(Strings.of(context), row, address: address),
    tag: row.viaLora ? LoraTag(key: ValueKey('nodes-lora-${row.hash}')) : null,
    selected: selected,
    dense: desktop,
    onTap: onTap,
  );
}

/// Desktop: the selected node fills the right pane (`DesktopNodes.dc.html`):
/// a large header with the actions, then "Details" and "LoRa" cards.
class _NodeDetail extends ConsumerWidget {
  const _NodeDetail({required this.row});
  final HeardRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final s = Strings.of(context);
    final h = row.hash;
    final primary = switch (row.kind) {
      HeardKind.person => s.t('nodes_write'),
      HeardKind.page => s.t('nodes_open_page'),
      HeardKind.prop => s.t('nodes_mail_nodes'),
      HeardKind.hub => null,
    };
    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: h));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(s.t('nodes_copied'))));
    }

    return ListView(
      key: ValueKey('nodes-detail-$h'),
      padding: const EdgeInsets.fromLTRB(40, 48, 40, 40),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    HeardAvatar(row: row, size: 72),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  heardName(row),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 26,
                                    fontWeight: FontWeight.w700,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                              if (row.viaLora) ...[
                                const SizedBox(width: 10),
                                const LoraTag(size: 12),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              s.t('nodes_kind_${row.kind.id}'),
                              _ago(s, row.lastSeen),
                            ].join(' · '),
                            style: TextStyle(color: c.muted, fontSize: 15),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    if (primary != null) ...[
                      FilledButton(
                        key: const ValueKey('nodes-open'),
                        onPressed: () => openHeard(context, ref, row),
                        child: Text(primary),
                      ),
                      const SizedBox(width: 10),
                    ],
                    OutlinedButton(
                      key: const ValueKey('nodes-copy'),
                      onPressed: copy,
                      child: Text(s.t('nodes_copy')),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                SectionTitle(s.t('nodes_details')),
                const SizedBox(height: 8),
                KCardList(
                  children: [
                    InfoRow(label: s.t('nodes_address'), value: h, mono: true),
                    InfoRow(
                      label: s.t('nodes_type'),
                      value: s.t('nodes_kind_${row.kind.id}'),
                    ),
                    InfoRow(
                      label: s.t('nodes_distance'),
                      value: row.hops == null
                          ? '—'
                          : _plural(s, 'nodes_hops', row.hops!),
                    ),
                    InfoRow(
                      label: s.t('nodes_last_heard'),
                      value: _ago(s, row.lastSeen),
                    ),
                  ],
                ),
                if (row.viaLora) ...[
                  const SizedBox(height: 20),
                  const SectionTitle('LoRa'),
                  const SizedBox(height: 8),
                  KCardList(
                    key: const ValueKey('nodes-detail-lora'),
                    children: [
                      InfoRow(
                        label: s.t('nodes_signal'),
                        value: [
                          if (row.loraRssi != null) '${row.loraRssi} dBm',
                          if (row.loraSnr != null)
                            'SNR ${row.loraSnr!.toStringAsFixed(1)}',
                        ].join(' · '),
                        color: c.lora,
                      ),
                      InfoRow(
                        label: s.t('nodes_last_heard'),
                        value: _ago(s, row.loraSeen!),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
