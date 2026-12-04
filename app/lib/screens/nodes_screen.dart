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
import '../theme/kestrel_widgets.dart';
import 'chat_screen.dart';
import 'group_screens.dart' show agoText;
import 'home_shell.dart';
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
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final (bg, fg) = switch (row.kind) {
      HeardKind.person => (c.surface2, c.text),
      HeardKind.page => (c.accentSoft, c.accentText),
      HeardKind.prop => (c.loraSoft, c.lora),
      HeardKind.hub => (c.surface2, c.accentText),
    };
    final t = heardName(row).trim();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(
          row.kind == HeardKind.person ? size / 2 : size * 0.26,
        ),
      ),
      child: Text(
        t.isEmpty ? '?' : t.characters.first.toUpperCase(),
        style: TextStyle(
          color: fg,
          fontSize: size * 0.38,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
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

  Widget _searchField(Strings s) => TextField(
    key: const ValueKey('nodes-search'),
    controller: _search,
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(
      hintText: s.t('nodes_search'),
      isDense: true,
      prefixIcon: const Icon(Icons.search, size: 18),
    ),
  );

  Widget _empty(Strings s) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    child: Text(
      s.t(_query.search.isEmpty ? 'nodes_empty' : 'nodes_empty_search'),
      key: const ValueKey('nodes-empty'),
      textAlign: TextAlign.center,
      style: TextStyle(color: KestrelColors.of(context).muted),
    ),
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
      appBar: TabTopBar(title: s.t('tab_nodes_full')),
      body: HeaderListLayout(
        card: false,
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 24),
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
          Container(
            width: 360,
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(right: BorderSide(color: c.line)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.t('tab_nodes_full'),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            s.t('nodes_heard_short', {'n': '$total'}),
                            key: const ValueKey('nodes-count'),
                            style: TextStyle(color: c.muted, fontSize: 13),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _segments(s),
                      const SizedBox(height: 12),
                      _searchField(s),
                    ],
                  ),
                ),
                Expanded(
                  child: rows.isEmpty
                      ? _empty(s)
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, i) => _NodeRow(
                            row: rows[i],
                            address: repeated.contains(heardName(rows[i])),
                            desktop: true,
                            selected: rows[i].hash == _selected,
                            onTap: () =>
                                setState(() => _selected = rows[i].hash),
                          ),
                        ),
                ),
              ],
            ),
          ),
          Expanded(
            child: sel == null
                ? Center(
                    child: Text(
                      s.t('nodes_pick'),
                      style: TextStyle(color: c.muted),
                    ),
                  )
                : Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: _NodeDetail(row: sel),
                      ),
                    ),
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
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final s = Strings.of(context);
    final tag = row.viaLora
        ? LoraTag(key: ValueKey('nodes-lora-${row.hash}'))
        : null;
    return Material(
      color: selected ? c.accentSoft : Colors.transparent,
      child: InkWell(
        key: ValueKey('nodes-row-${row.hash}'),
        onTap: onTap,
        child: Padding(
          padding: desktop
              ? const EdgeInsets.fromLTRB(16, 9, 16, 9)
              : const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Row(
            children: [
              HeardAvatar(row: row, size: desktop ? 36 : 38),
              SizedBox(width: desktop ? 10 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            heardName(row),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: desktop ? 14 : 15,
                              fontWeight: FontWeight.w500,
                              color: c.text,
                            ),
                          ),
                        ),
                        if (tag != null && !desktop) ...[
                          const SizedBox(width: 6),
                          tag,
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _sub(s, row, address: address),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.muted,
                        fontSize: desktop ? 12 : 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (tag != null && desktop) ...[const SizedBox(width: 8), tag],
            ],
          ),
        ),
      ),
    );
  }
}

/// Desktop: the selected node (`DesktopNodes.dc.html`, the card on the
/// right): name, address, hops, when heard, the LoRa signal, actions.
class _NodeDetail extends ConsumerWidget {
  const _NodeDetail({required this.row});
  final HeardRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final s = Strings.of(context);
    final h = row.hash;
    final addr = h.length > 12
        ? '${h.substring(0, 4)}…${h.substring(h.length - 4)}'
        : h;
    final primary = switch (row.kind) {
      HeardKind.person => s.t('nodes_write'),
      HeardKind.page => s.t('nodes_open_page'),
      HeardKind.prop => s.t('nodes_mail_nodes'),
      HeardKind.hub => null,
    };
    return Container(
      key: ValueKey('nodes-detail-$h'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              HeardAvatar(row: row, size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heardName(row),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      [
                        addr,
                        s.t('nodes_kind_${row.kind.id}'),
                        if (row.hops != null)
                          _plural(s, 'nodes_hops', row.hops!),
                      ].join(' · '),
                      style: TextStyle(
                        color: c.muted,
                        fontSize: 13,
                        fontFamily: kestrelMonoFamily,
                      ),
                    ),
                  ],
                ),
              ),
              if (row.viaLora) const LoraTag(),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            s.t('nodes_heard_at', {'ago': _ago(s, row.lastSeen)}),
            style: TextStyle(color: c.muted, fontSize: 13),
          ),
          if (row.viaLora)
            Text(
              s
                  .t('nodes_lora_at', {
                    'signal': [
                      if (row.loraRssi != null) '${row.loraRssi} dBm',
                      if (row.loraSnr != null)
                        'SNR ${row.loraSnr!.toStringAsFixed(1)}',
                    ].join(' · '),
                    'ago': _ago(s, row.loraSeen!),
                  })
                  .replaceAll(': · ', ': '),
              key: const ValueKey('nodes-detail-lora'),
              style: TextStyle(color: c.lora, fontSize: 13),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (primary != null) ...[
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('nodes-open'),
                    onPressed: () => openHeard(context, ref, row),
                    child: Text(primary),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('nodes-copy'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: h));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(s.t('nodes_copied'))),
                    );
                  },
                  child: Text(s.t('nodes_copy')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
