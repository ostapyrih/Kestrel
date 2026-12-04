import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reticulum/reticulum.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../platform.dart';
import '../providers.dart';
import '../screens/chat_screen.dart';
import '../screens/group_screens.dart' show agoText;
import '../storage/repo.dart' show shortHash;
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'browser_sync.dart' show browserHistoryLimit;
import 'browser_controller.dart';
import 'micron/micron_view.dart';
import 'nomad_providers.dart';
import 'nomad_store.dart';
import 'nomad_strings.dart';

/// Human readable size (`12 B`, `3.4 KB`, `1.2 MB`).
String formatBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// One-line loading/loaded status: phase, hops and transport.
String nomadStatusText(BuildContext context, BrowserController c) {
  String hopsText(int? h) {
    if (h == null) return '';
    if (h <= 1) return nt(context, 'nn_hops_1');
    return nt(context, 'nn_hops', {'n': '$h'});
  }

  final parts = <String>[];
  final p = c.progress;
  if (c.loading && p != null) {
    parts.add(switch (p.phase) {
      NomadPhase.findingPath => nt(context, 'nn_phase_path'),
      NomadPhase.connecting => nt(context, 'nn_phase_connect'),
      NomadPhase.requesting => nt(context, 'nn_phase_request'),
      NomadPhase.receiving => nt(context, 'nn_phase_receive', {
        'pct': '${(p.progress * 100).round()}',
      }),
    });
    if (p.hops != null) parts.add(hopsText(p.hops));
    parts.add(nt(context, 'nn_via', {'transport': 'TCP'}));
    if (p.reusedLink) parts.add(nt(context, 'nn_phase_reused'));
  } else if (c.loading) {
    parts.add(nt(context, 'nn_phase_path'));
  } else if (c.phase == BrowserPhase.loaded && c.current != null) {
    if (c.fromCache) {
      parts.add(nt(context, 'nn_from_cache'));
    } else if (c.lastElapsed != null) {
      parts.add(
        nt(context, 'nn_loaded_in', {
          'secs': (c.lastElapsed!.inMilliseconds / 1000).toStringAsFixed(1),
          'size': formatBytes(c.lastTransferSize ?? c.markup?.length ?? 0),
        }),
      );
      if (c.lastHops != null) parts.add(hopsText(c.lastHops));
      parts.add(nt(context, 'nn_via', {'transport': 'TCP'}));
    }
  }
  return parts.join(' · ');
}

String nomadFailureText(BuildContext context, BrowserController c) {
  final f = c.failure;
  if (f == null) {
    final t = c.failureText ?? '';
    if (t == 'malformed') return nt(context, 'nn_malformed');
    if (t.startsWith('unsupported:')) {
      return nt(context, 'nn_unsupported', {'link': t.substring(12)});
    }
    return nt(context, 'nn_err_generic');
  }
  return switch (f) {
    NomadFailure.noPath => nt(context, 'nn_err_nopath'),
    NomadFailure.linkFailed => nt(context, 'nn_err_link'),
    NomadFailure.timeout => nt(context, 'nn_err_timeout'),
    NomadFailure.requestFailed => nt(context, 'nn_err_request'),
    NomadFailure.tooLarge => nt(context, 'nn_err_toolarge', {
      'limit': formatBytes(16 * 1024 * 1024),
    }),
    NomadFailure.badResponse => nt(context, 'nn_err_badresponse'),
    NomadFailure.cancelled => '',
  };
}

String _two(int n) => n.toString().padLeft(2, '0');

String _hm(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// "оголошено 4 хв тому · 2 стрибки".
String _nodeSub(BuildContext context, NomadNodeRow n) {
  final sec = ((DateTime.now().millisecondsSinceEpoch - n.lastSeen) / 1000)
      .round()
      .clamp(0, 1 << 31);
  final hops = n.hops;
  return [
    nt(context, 'nn_announced', {'ago': agoText(Strings.of(context), sec)}),
    if (hops != null)
      hops <= 1
          ? nt(context, 'nn_hops_1')
          : nt(context, 'nn_hops', {'n': '$hops'}),
  ].join(' · ');
}

/// Name of the node at [hashHex] from the node list (short hash if unknown).
String _nameOf(WidgetRef ref, String hashHex) {
  final nodes = ref.watch(nomadNodesProvider).value ?? const [];
  for (final n in nodes) {
    if (n.hash == hashHex && n.name.isNotEmpty) return n.name;
  }
  return shortHash(hashHex);
}

NomadNodeRow? _rowOf(WidgetRef ref, String? hashHex) {
  if (hashHex == null) return null;
  final nodes = ref.watch(nomadNodesProvider).value ?? const [];
  for (final n in nodes) {
    if (n.hash == hashHex) return n;
  }
  return null;
}

/// The browser tab. Phone (`Browser.dc.html`): the page under a glass bar
/// with the address and "Page / Nodes / Bookmarks"; nodes and bookmarks open
/// as pages of their own. Desktop (`DesktopBrowser.dc.html`): a list pane
/// (nodes, bookmarks, history) next to the page.
class NomadScreen extends ConsumerStatefulWidget {
  const NomadScreen({super.key});

  @override
  ConsumerState<NomadScreen> createState() => _NomadScreenState();
}

class _NomadScreenState extends ConsumerState<NomadScreen> {
  late final BrowserController _browser;
  BrowserListTab _tab = BrowserListTab.nodes;

  @override
  void initState() {
    super.initState();
    _browser = ref.read(nomadServiceProvider).browser;
    _browser.onOpenChat = _openChat;
  }

  Future<void> _openChat(String hash) async {
    final node = ref.read(nodeProvider);
    try {
      final target = await node.openChat(hash);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => target.isDraft
              ? ChatScreen(draft: target)
              : ChatScreen(chatId: target.chatId),
        ),
      );
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(nt(context, 'nn_open_chat_failed'))),
      );
    }
  }

  @override
  void dispose() {
    if (_browser.onOpenChat == _openChat) _browser.onOpenChat = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    final c = ref.watch(nomadServiceProvider).browser;
    final kc = KestrelColors.of(context);
    if (wide) {
      return Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              // one width for every tab: history needs 360, the pane must not jump
              width: 360,
              decoration: BoxDecoration(
                color: kc.surface,
                border: Border(right: BorderSide(color: kc.line)),
              ),
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => NodeListPane(
                  tab: _tab,
                  onTab: (t) => setState(() => _tab = t),
                  onOpen: c.go,
                  current: c.current ?? c.target,
                ),
              ),
            ),
            Expanded(child: BrowserPane(controller: c, desktop: true)),
          ],
        ),
      );
    }
    return Scaffold(body: BrowserPane(controller: c));
  }
}

// ------------------------------------------------------------------ rows

/// A node: square accent avatar, name, "announced … · hops", star.
class _NodeRow extends ConsumerWidget {
  const _NodeRow({
    required this.node,
    required this.onOpen,
    this.selected = false,
    this.desktop = false,
  });

  final NomadNodeRow node;
  final VoidCallback onOpen;
  final bool selected;
  final bool desktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final store = ref.read(nomadServiceProvider).store;
    final name = node.name.isEmpty ? nt(context, 'nn_never_named') : node.name;
    Future<void> menu(BuildContext anchor) => showMenuCard(
      anchor,
      items: [
        MenuCardItem(
          node.favourite
              ? nt(context, 'nn_unfavourite')
              : nt(context, 'nn_favourite'),
          onTap: () => store.setFavourite(node.hash, !node.favourite),
        ),
        MenuCardItem(
          nt(context, 'nn_forget'),
          danger: true,
          onTap: () => store.forgetNode(node.hash),
        ),
      ],
    );
    return Builder(
      builder: (anchor) => Material(
        color: selected ? c.accentSoft : Colors.transparent,
        child: InkWell(
          key: ValueKey('nn-node-${node.hash}'),
          onTap: onOpen,
          onLongPress: () => menu(anchor),
          onSecondaryTap: () => menu(anchor),
          child: Padding(
            padding: desktop
                ? const EdgeInsets.fromLTRB(16, 9, 8, 9)
                : const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Row(
              children: [
                KestrelAvatar(
                  name: name,
                  size: desktop ? 34 : 38,
                  square: true,
                  accent: true,
                ),
                SizedBox(width: desktop ? 10 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: desktop ? 14 : 15,
                                fontWeight: FontWeight.w500,
                                color: c.text,
                              ),
                            ),
                          ),
                          if (node.viaLora) ...[
                            const SizedBox(width: 6),
                            LoraTag(key: ValueKey('nn-lora-${node.hash}')),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _nodeSub(context, node),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: desktop ? 12 : 13,
                          color: c.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey('nn-star-${node.hash}'),
                  tooltip: node.favourite
                      ? nt(context, 'nn_unfavourite')
                      : nt(context, 'nn_favourite'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    node.favourite ? Icons.star : Icons.star_border,
                    size: 20,
                    color: node.favourite ? c.accent : c.muted,
                  ),
                  onPressed: () =>
                      store.setFavourite(node.hash, !node.favourite),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A bookmark: accent bookmark icon, title, mono "node : path".
class _BookmarkRow extends ConsumerWidget {
  const _BookmarkRow({required this.bookmark, required this.onOpen});

  final NomadBookmark bookmark;
  final void Function(NomadUrl) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final store = ref.read(nomadServiceProvider).store;
    final u = NomadUrl.tryParse(bookmark.url);
    final title = bookmark.title.isEmpty ? bookmark.url : bookmark.title;
    final sub = u == null
        ? bookmark.url
        : '${_nameOf(ref, u.hashHex)} : ${u.path}';
    Future<void> menu(BuildContext anchor) => showMenuCard(
      anchor,
      items: [
        MenuCardItem(
          nt(context, 'nn_bookmark_remove'),
          danger: true,
          onTap: () => store.removeBookmark(bookmark.url),
        ),
      ],
    );
    // own Material: the desktop list pane paints a coloured box that would
    // hide the ink (hover, splash) of an InkWell without one
    return Builder(
      builder: (anchor) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('nn-bookmark-${bookmark.url}'),
          onTap: u == null ? null : () => onOpen(u),
          onLongPress: () => menu(anchor),
          onSecondaryTap: () => menu(anchor),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              children: [
                KIcon(KIcons.bookmark, size: 20, color: c.accentText),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: c.muted,
                          fontFamily: kestrelMonoFamily,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------- phone list pages

enum _Sort { seen, name }

List<NomadNodeRow> _filterNodes(
  List<NomadNodeRow> all,
  String query,
  _Sort sort,
) {
  final q = query.trim().toLowerCase();
  final list = all
      .where((n) => n.announced || n.favourite)
      .where(
        (n) =>
            q.isEmpty || n.name.toLowerCase().contains(q) || n.hash.contains(q),
      )
      .toList();
  list.sort((a, b) {
    if (a.favourite != b.favourite) return a.favourite ? -1 : 1;
    return switch (sort) {
      _Sort.seen => b.lastSeen.compareTo(a.lastSeen),
      _Sort.name => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    };
  });
  return list;
}

/// Number of nodes the node list shows (the "Вузли · N" segment).
int _nodeCount(WidgetRef ref) =>
    (ref.watch(nomadNodesProvider).value ?? const [])
        .where((n) => n.announced || n.favourite)
        .length;

/// `BrowserNodes.dc.html` without its top bar: search, "Recent / By name"
/// and the nodes. Shown in place of the page by the phone browser's
/// "Nodes" segment.
class BrowserNodesList extends ConsumerStatefulWidget {
  const BrowserNodesList({super.key, required this.onOpen});

  final void Function(NomadUrl url) onOpen;

  @override
  ConsumerState<BrowserNodesList> createState() => _BrowserNodesState();
}

class _BrowserNodesState extends ConsumerState<BrowserNodesList> {
  final _search = TextEditingController();
  _Sort _sort = _Sort.seen;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(nomadNodesProvider).value ?? const [];
    final list = _filterNodes(all, _search.text, _sort);
    return HeaderListLayout(
      header: [
        _SearchField(
          fieldKey: const ValueKey('nn-search'),
          controller: _search,
          hint: nt(context, 'nn_search_nodes'),
          onChanged: (_) => setState(() {}),
        ),
        KestrelSegmented<_Sort>(
          keyPrefix: 'nn-sort',
          values: _Sort.values,
          labels: [nt(context, 'nn_sort_recent'), nt(context, 'nn_sort_name')],
          selected: _sort,
          onChanged: (v) => setState(() => _sort = v),
        ),
      ],
      empty: _Empty(nt(context, 'nn_nodes_empty')),
      items: [
        for (final n in list)
          _NodeRow(
            node: n,
            onOpen: () =>
                widget.onOpen(NomadUrl(fromHex(n.hash), nomadDefaultPath)),
          ),
      ],
    );
  }
}

/// `Bookmarks.dc.html` without its top bar: bookmarks, then history, then
/// "Clear history". Shown in place of the page by the "Bookmarks" segment.
class BrowserBookmarksList extends ConsumerWidget {
  const BrowserBookmarksList({super.key, required this.onOpen});

  final void Function(NomadUrl url) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final marks = ref.watch(nomadBookmarksProvider).value ?? const [];
    final history = ref.watch(nomadHistoryProvider).value ?? const [];
    final store = ref.read(nomadServiceProvider).store;
    final s = Strings.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        SectionTitle(nt(context, 'nn_tab_bookmarks')),
        const SizedBox(height: 8),
        if (marks.isEmpty)
          _Empty(nt(context, 'nn_bookmarks_empty'))
        else
          KCardList(
            children: [
              for (final b in marks) _BookmarkRow(bookmark: b, onOpen: onOpen),
            ],
          ),
        const SizedBox(height: 16),
        SectionTitle(nt(context, 'nn_tab_history')),
        const SizedBox(height: 8),
        if (history.isEmpty)
          _Empty(nt(context, 'nn_history_empty'))
        else ...[
          KCardList(
            children: [
              for (final h in history)
                KestrelRow(
                  key: ValueKey('nn-history-${h.id}'),
                  title: h.title.isEmpty ? h.url : h.title,
                  subtitle: '${formatDay(s, h.ts)}, ${_hm(h.ts)}',
                  trailing: const SizedBox.shrink(),
                  onTap: () {
                    final u = NomadUrl.tryParse(h.url);
                    if (u != null) onOpen(u);
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextButton(
            key: const ValueKey('nn-clear-history'),
            onPressed: store.clearHistory,
            child: Text(nt(context, 'nn_clear_history')),
          ),
        ],
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 20),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: KestrelColors.of(context).muted),
    ),
  );
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.fieldKey,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.dense = false,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return TextField(
      key: fieldKey,
      controller: controller,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: dense ? 8 : 11,
        ),
        prefixIcon: dense
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 12, right: 8),
                child: KIcon(KIcons.search, size: 18, color: c.muted),
              ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
      ),
      onChanged: onChanged,
    );
  }
}

// ------------------------------------------------------- desktop list pane

/// What the desktop list pane shows.
enum BrowserListTab { nodes, bookmarks, history }

/// The desktop list pane: "Браузер", Nodes / Bookmarks / History, a search
/// field and the list; history is grouped by day with a footer.
class NodeListPane extends ConsumerStatefulWidget {
  const NodeListPane({
    super.key,
    required this.onOpen,
    required this.tab,
    required this.onTab,
    this.current,
  });

  final void Function(NomadUrl url) onOpen;
  final BrowserListTab tab;
  final ValueChanged<BrowserListTab> onTab;

  /// The page shown (its node and history entry are highlighted).
  final NomadUrl? current;

  @override
  ConsumerState<NodeListPane> createState() => _NodeListPaneState();
}

class _NodeListPaneState extends ConsumerState<NodeListPane> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hint = switch (widget.tab) {
      BrowserListTab.nodes => nt(context, 'nn_search_nodes'),
      BrowserListTab.bookmarks => nt(context, 'nn_search_bookmarks'),
      BrowserListTab.history => nt(context, 'nn_search_history'),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                nt(context, 'nn_browser'),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              KestrelSegmented<BrowserListTab>(
                keyPrefix: 'nn-tab',
                values: BrowserListTab.values,
                labels: [
                  nt(context, 'nn_tab_nodes'),
                  nt(context, 'nn_tab_bookmarks'),
                  nt(context, 'nn_tab_history'),
                ],
                selected: widget.tab,
                onChanged: (t) {
                  _search.clear();
                  widget.onTab(t);
                },
              ),
              const SizedBox(height: 12),
              _SearchField(
                fieldKey: const ValueKey('nn-search'),
                controller: _search,
                hint: hint,
                dense: true,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (widget.tab) {
            BrowserListTab.nodes => _nodes(context),
            BrowserListTab.bookmarks => _bookmarks(context),
            BrowserListTab.history => _history(context),
          },
        ),
        if (widget.tab == BrowserListTab.history) _historyFooter(context),
      ],
    );
  }

  Widget _nodes(BuildContext context) {
    final all = ref.watch(nomadNodesProvider).value ?? const [];
    final list = _filterNodes(all, _search.text, _Sort.seen);
    if (list.isEmpty) return _Empty(nt(context, 'nn_nodes_empty'));
    final cur = widget.current?.hashHex;
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (_, i) => _NodeRow(
        node: list[i],
        desktop: true,
        selected: list[i].hash == cur,
        onOpen: () =>
            widget.onOpen(NomadUrl(fromHex(list[i].hash), nomadDefaultPath)),
      ),
    );
  }

  Widget _bookmarks(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final list = (ref.watch(nomadBookmarksProvider).value ?? const [])
        .where(
          (b) =>
              q.isEmpty ||
              b.title.toLowerCase().contains(q) ||
              b.url.toLowerCase().contains(q),
        )
        .toList();
    if (list.isEmpty) return _Empty(nt(context, 'nn_bookmarks_empty'));
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (_, i) =>
          _BookmarkRow(bookmark: list[i], onOpen: widget.onOpen),
    );
  }

  Widget _history(BuildContext context) {
    final c = KestrelColors.of(context);
    final s = Strings.of(context);
    final q = _search.text.trim().toLowerCase();
    final list = (ref.watch(nomadHistoryProvider).value ?? const [])
        .where(
          (h) =>
              q.isEmpty ||
              h.title.toLowerCase().contains(q) ||
              h.url.toLowerCase().contains(q),
        )
        .toList();
    if (list.isEmpty) return _Empty(nt(context, 'nn_history_empty'));
    final cur = widget.current?.text;
    final children = <Widget>[];
    String? day;
    for (final h in list) {
      final d = formatDay(s, h.ts);
      if (d != day) {
        day = d;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
            child: SectionTitle(d),
          ),
        );
      }
      final u = NomadUrl.tryParse(h.url);
      children.add(
        Material(
          color: h.url == cur ? c.accentSoft : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            key: ValueKey('nn-history-${h.id}'),
            borderRadius: BorderRadius.circular(10),
            onTap: u == null ? null : () => widget.onOpen(u),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    child: Text(
                      _hm(h.ts),
                      style: TextStyle(
                        fontSize: 12,
                        color: c.muted,
                        fontFamily: kestrelMonoFamily,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          h.title.isEmpty ? h.url : h.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          u == null
                              ? h.url
                              : '${_nameOf(ref, u.hashHex)} : ${u.path}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: c.muted,
                            fontFamily: kestrelMonoFamily,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      children: children,
    );
  }

  Widget _historyFooter(BuildContext context) {
    final c = KestrelColors.of(context);
    final store = ref.read(nomadServiceProvider).store;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              nt(context, 'nn_history_footer', {'n': '$browserHistoryLimit'}),
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
          ),
          TextButton(
            key: const ValueKey('nn-clear-history'),
            onPressed: store.clearHistory,
            child: Text(nt(context, 'nn_clear')),
          ),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------- identify

/// `BrowserIdentify.dc.html`: asks before this device's address is shown to
/// the node [name]. True when the user agreed.
Future<bool> confirmIdentify(BuildContext context, {String? name}) async {
  final c = KestrelColors.of(context);
  String? address;
  try {
    address = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(identityInfoProvider).value?.address;
  } on Object {
    address = null;
  }
  final r = await showKDialog<bool>(
    context,
    (ctx) => KDialog(
      key: const ValueKey('nn-identify-dialog'),
      width: 440,
      title: nt(ctx, 'nn_identify_q', {'name': name ?? '?'}),
      children: [
        Text(
          nt(ctx, 'nn_identify_hint1'),
          style: const TextStyle(fontSize: 14),
        ),
        Text(
          nt(ctx, 'nn_identify_hint2'),
          style: TextStyle(fontSize: 13, color: c.muted),
        ),
        if (address != null && address.isNotEmpty)
          KCardList(
            color: c.surface2,
            children: [
              KestrelRow(
                title: nt(ctx, 'nn_your_address'),
                subtitle: shortHash(address),
                monoSubtitle: true,
              ),
            ],
          ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('nn-identify-cancel'),
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(Strings.of(ctx).t('cancel')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                key: const ValueKey('nn-identify-ok'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(nt(ctx, 'nn_identify_ok')),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  return r ?? false;
}

// ------------------------------------------------------------------ browser

/// The page with its bar: the glass top bar of `Browser.dc.html` on a phone
/// (its "Page / Nodes / Bookmarks" segments switch the content below in
/// place), the header of `DesktopBrowser.dc.html` on desktop.
class BrowserPane extends ConsumerStatefulWidget {
  const BrowserPane({
    super.key,
    required this.controller,
    this.desktop = false,
  });
  final BrowserController controller;
  final bool desktop;

  @override
  ConsumerState<BrowserPane> createState() => _BrowserPaneState();
}

class _BrowserPaneState extends ConsumerState<BrowserPane> {
  final _address = TextEditingController();
  final _focus = FocusNode();
  final _viewKey = GlobalKey<MicronViewState>();
  bool _editing = false;
  bool _bookmarked = false;
  String? _lastSavedPrompt;
  String? _prefsHash;
  double _zoom = 1;
  bool _wrapAll = false;

  /// Phone segment: 0 the page, 1 the nodes, 2 bookmarks and history.
  int _seg = 0;

  BrowserController get c => widget.controller;

  void _showSeg(int i) {
    if (i != _seg) setState(() => _seg = i);
  }

  /// Opens [url] from the nodes or bookmarks list and goes back to the page.
  void _openFromList(NomadUrl url) {
    c.go(url);
    _showSeg(0);
  }

  @override
  void initState() {
    super.initState();
    c.addListener(_sync);
    _focus.addListener(_onFocus);
    _sync();
  }

  @override
  void didUpdateWidget(BrowserPane old) {
    super.didUpdateWidget(old);
    if (old.controller != c) {
      old.controller.removeListener(_sync);
      c.addListener(_sync);
    }
  }

  @override
  void dispose() {
    c.removeListener(_sync);
    _address.dispose();
    _focus.dispose();
    super.dispose();
  }

  NomadUrl? get _url => c.loading ? c.target : (c.current ?? c.target);

  void _onFocus() {
    if (_focus.hasFocus) {
      // edit the real address, not the "Name : /path" shown at rest
      _address.text = _url?.text ?? '';
      _address.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _address.text.length,
      );
    } else if (_editing) {
      setState(() => _editing = false);
    }
  }

  void _sync() {
    c.isBookmarked().then((b) {
      if (mounted && b != _bookmarked) setState(() => _bookmarked = b);
    });
    _loadPrefs();
    final a = c.pendingAnchor;
    if (a != null && c.phase == BrowserPhase.loaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _viewKey.currentState?.scrollToAnchor(a);
      });
      c.pendingAnchor = null;
    }
  }

  /// Loads the zoom / wrap preferences of the node being browsed.
  Future<void> _loadPrefs() async {
    final h = (c.current ?? c.target)?.hashHex;
    if (h == null || h == _prefsHash) return;
    _prefsHash = h;
    final row = await ref.read(nomadServiceProvider).store.node(h);
    if (!mounted || _prefsHash != h) return;
    setState(() {
      _zoom = row?.fontScale ?? 1;
      _wrapAll = row?.wrapAll ?? false;
    });
  }

  void _savePrefs({double? zoom, bool? wrapAll}) {
    if (zoom != null) _zoom = zoom;
    if (wrapAll != null) _wrapAll = wrapAll;
    setState(() {});
    final h = _prefsHash;
    if (h == null) return;
    ref
        .read(nomadServiceProvider)
        .store
        .setViewPrefs(h, fontScale: zoom, wrapAll: wrapAll);
  }

  void _stepZoom(double factor) =>
      _savePrefs(zoom: (_zoom * factor).clamp(micronMinZoom, micronMaxZoom));

  void _submit(String v) {
    c.open(v);
    _focus.unfocus();
    setState(() => _editing = false);
  }

  Future<void> _toggleIdentify() async {
    final u = c.current ?? c.target;
    if (u == null) return;
    final store = ref.read(nomadServiceProvider).store;
    final row = await store.node(u.hashHex);
    final now = row?.identify ?? false;
    if (!now) {
      if (!mounted) return;
      final ok = await confirmIdentify(context, name: _nameOf(ref, u.hashHex));
      if (!ok) return;
    }
    await store.setIdentify(u.hashHex, !now);
  }

  Future<void> _menu(BuildContext anchor) {
    final u = c.current ?? c.target;
    return showMenuCard(
      anchor,
      key: const ValueKey('nn-menu-card'),
      width: 260,
      items: [
        if (u != null)
          MenuCardItem(
            nt(context, 'nn_copy_address'),
            icon: KIcons.copy,
            onTap: () => Clipboard.setData(ClipboardData(text: u.text)),
          ),
        MenuCardItem(
          nt(context, 'nn_wrap_lines'),
          key: const ValueKey('nn-menu-wrap'),
          selected: _wrapAll,
          onTap: () => _savePrefs(wrapAll: !_wrapAll),
        ),
        MenuCardItem(
          nt(context, 'nn_zoom_in'),
          key: const ValueKey('nn-menu-zoom-in'),
          onTap: () => _stepZoom(1.15),
        ),
        MenuCardItem(
          nt(context, 'nn_zoom_out'),
          key: const ValueKey('nn-menu-zoom-out'),
          onTap: () => _stepZoom(1 / 1.15),
        ),
        MenuCardItem(
          nt(context, 'nn_zoom_reset'),
          key: const ValueKey('nn-menu-zoom-reset'),
          onTap: () => _savePrefs(zoom: 1),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    c.dark = dark;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final kc = KestrelColors.of(context);
        // progress ticks rebuild only the bar and the status line
        final progress = ListenableBuilder(
          listenable: c.progressChanges,
          builder: (context, _) {
            final status = nomadStatusText(context, c);
            final p = c.progress;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (c.loading)
                  // its own layer: the running bar repaints every frame,
                  // without it the whole window (page, lists) repaints too
                  RepaintBoundary(
                    child: LinearProgressIndicator(
                      key: const ValueKey('nn-progress'),
                      minHeight: 2,
                      value: (p != null && p.phase == NomadPhase.receiving)
                          ? p.progress
                          : null,
                    ),
                  ),
                if (status.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      widget.desktop ? 18 : 16,
                      6,
                      16,
                      0,
                    ),
                    child: Text(
                      status,
                      key: const ValueKey('nn-status'),
                      style: TextStyle(fontSize: 12, color: kc.muted),
                    ),
                  ),
              ],
            );
          },
        );
        final page = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            progress,
            if (c.phase == BrowserPhase.failed) _failureBanner(context),
            if (c.download != null) _downloadBanner(context),
            Expanded(child: _body(context)),
          ],
        );
        if (widget.desktop) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _desktopBar(context),
              Expanded(child: page),
            ],
          );
        }
        // The lists replace the page below the bar; the page stays alive
        // (scroll position, form fields) while they are shown.
        return PopScope(
          canPop: _seg == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _showSeg(0);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _phoneBar(context),
              Expanded(
                child: IndexedStack(
                  index: _seg,
                  sizing: StackFit.expand,
                  children: [
                    page,
                    // built only while shown: a hidden list would still
                    // follow every announce
                    if (_seg == 1)
                      BrowserNodesList(
                        key: const ValueKey('nn-nodes-list'),
                        onOpen: _openFromList,
                      )
                    else
                      const SizedBox.shrink(),
                    if (_seg == 2)
                      BrowserBookmarksList(
                        key: const ValueKey('nn-bookmarks-list'),
                        onOpen: _openFromList,
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _barButton({
    required Key key,
    required KIconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool filled = true,
    Color? color,
  }) {
    final kc = KestrelColors.of(context);
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled && enabled ? kc.field : Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: onPressed,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Center(
              child: Opacity(
                opacity: enabled ? 1 : 0.6,
                child: KIcon(
                  icon,
                  size: 18,
                  color: enabled ? (color ?? kc.text) : kc.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _reloadButton({bool filled = true}) => c.loading
      ? _barButton(
          key: const ValueKey('nn-stop'),
          icon: KIcons.close,
          tooltip: nt(context, 'nn_stop'),
          onPressed: c.cancel,
          filled: filled,
        )
      : _barButton(
          key: const ValueKey('nn-reload'),
          icon: KIcons.reload,
          tooltip: nt(context, 'nn_reload'),
          onPressed: (c.current ?? c.target) == null ? null : c.reload,
          filled: filled,
        );

  Widget _pill(BuildContext context, NomadUrl? u) {
    final kc = KestrelColors.of(context);
    if (_editing) {
      return TextField(
        key: const ValueKey('nn-address'),
        controller: _address,
        focusNode: _focus,
        autofocus: true,
        style: TextStyle(fontFamily: kestrelMonoFamily, fontSize: 13),
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        decoration: InputDecoration(
          isDense: true,
          hintText: nt(context, 'nn_address_hint'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 10,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(19)),
        ),
        onSubmitted: _submit,
      );
    }
    return Builder(
      builder: (anchor) => Material(
        color: kc.field,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(19),
          side: BorderSide(color: kc.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('nn-address-pill'),
          onTap: () => setState(() => _editing = true),
          onLongPress: () => _menu(anchor),
          child: SizedBox(
            height: 38,
            child: Row(
              children: [
                const SizedBox(width: 12),
                KIcon(KIcons.lock, size: 14, color: kc.accentText),
                const SizedBox(width: 8),
                Expanded(
                  child: u == null
                      ? Text(
                          nt(context, 'nn_address'),
                          maxLines: 1,
                          style: TextStyle(fontSize: 13, color: kc.muted),
                        )
                      : Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: _nameOf(ref, u.hashHex),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              TextSpan(
                                text: ' ${u.path}',
                                style: TextStyle(color: kc.muted),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                ),
                if (c.current != null)
                  InkResponse(
                    key: const ValueKey('nn-bookmark'),
                    onTap: c.toggleBookmark,
                    radius: 18,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
                      child: KIcon(
                        KIcons.bookmark,
                        size: 16,
                        color: _bookmarked ? kc.accent : kc.muted,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _phoneBar(BuildContext context) {
    final kc = KestrelColors.of(context);
    final u = _url;
    final identified = _rowOf(ref, u?.hashHex)?.identify ?? false;
    return GlassSurface(
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: kc.glassLine)),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _barButton(
                      key: const ValueKey('nn-back'),
                      icon: KIcons.back,
                      tooltip: nt(context, 'nn_back'),
                      onPressed: c.canGoBack ? c.back : null,
                    ),
                    const SizedBox(width: 6),
                    _barButton(
                      key: const ValueKey('nn-forward'),
                      icon: KIcons.chevron,
                      tooltip: nt(context, 'nn_forward'),
                      onPressed: c.canGoForward ? c.forward : null,
                    ),
                    const SizedBox(width: 6),
                    Expanded(child: _pill(context, u)),
                    const SizedBox(width: 6),
                    _barButton(
                      key: const ValueKey('nn-identify'),
                      icon: KIcons.identify,
                      tooltip: identified
                          ? nt(context, 'nn_identified_hint')
                          : nt(context, 'nn_identify_btn'),
                      color: identified ? kc.accentText : null,
                      onPressed: u == null ? null : _toggleIdentify,
                    ),
                    const SizedBox(width: 6),
                    _reloadButton(),
                  ],
                ),
                const SizedBox(height: 10),
                KestrelSegmented<int>(
                  keyPrefix: 'nn-seg',
                  values: const [0, 1, 2],
                  labels: [
                    nt(context, 'nn_seg_page'),
                    nt(context, 'nn_seg_nodes', {'n': '${_nodeCount(ref)}'}),
                    nt(context, 'nn_tab_bookmarks'),
                  ],
                  selected: _seg,
                  onChanged: _showSeg,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _desktopBar(BuildContext context) {
    final kc = KestrelColors.of(context);
    final u = _url;
    final identified = _rowOf(ref, u?.hashHex)?.identify ?? false;
    if (!_focus.hasFocus) {
      final shown = u == null ? '' : '${_nameOf(ref, u.hashHex)} : ${u.path}';
      if (_address.text != shown) _address.text = shown;
    }
    return GlassSurface(
      border: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: kc.glassLine)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            _barButton(
              key: const ValueKey('nn-back'),
              icon: KIcons.back,
              tooltip: nt(context, 'nn_back'),
              onPressed: c.canGoBack ? c.back : null,
              filled: false,
            ),
            if (c.canGoForward) ...[
              const SizedBox(width: 4),
              _barButton(
                key: const ValueKey('nn-forward'),
                icon: KIcons.chevron,
                tooltip: nt(context, 'nn_forward'),
                onPressed: c.forward,
                filled: false,
              ),
            ],
            const SizedBox(width: 4),
            _reloadButton(filled: false),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const ValueKey('nn-address'),
                controller: _address,
                focusNode: _focus,
                style: TextStyle(fontFamily: kestrelMonoFamily, fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: nt(context, 'nn_address_hint'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                ),
                onSubmitted: _submit,
              ),
            ),
            const SizedBox(width: 8),
            if (identified)
              Tooltip(
                message: nt(context, 'nn_identified_hint'),
                child: TextButton.icon(
                  key: const ValueKey('nn-identify'),
                  style: TextButton.styleFrom(
                    backgroundColor: kc.accentSoft,
                    foregroundColor: kc.accentText,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    textStyle: const TextStyle(fontSize: 13),
                  ),
                  onPressed: _toggleIdentify,
                  icon: KIcon(KIcons.identify, size: 16, color: kc.accentText),
                  label: Text(nt(context, 'nn_identified')),
                ),
              )
            else
              _barButton(
                key: const ValueKey('nn-identify'),
                icon: KIcons.identify,
                tooltip: nt(context, 'nn_identify_btn'),
                onPressed: u == null ? null : _toggleIdentify,
                filled: false,
              ),
            const SizedBox(width: 4),
            _barButton(
              key: const ValueKey('nn-bookmark'),
              icon: KIcons.bookmark,
              tooltip: _bookmarked
                  ? nt(context, 'nn_bookmark_remove')
                  : nt(context, 'nn_bookmark_add'),
              color: _bookmarked ? kc.accent : null,
              onPressed: c.current == null ? null : c.toggleBookmark,
              filled: false,
            ),
            const SizedBox(width: 4),
            Builder(
              builder: (anchor) => _barButton(
                key: const ValueKey('nn-menu'),
                icon: KIcons.more,
                tooltip: nt(context, 'nn_page_menu'),
                onPressed: (c.current ?? c.target) == null
                    ? null
                    : () => _menu(anchor),
                filled: false,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _failureBanner(BuildContext context) {
    final kc = KestrelColors.of(context);
    return Container(
      key: const ValueKey('nn-failure'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: kc.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kc.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              nomadFailureText(context, c),
              style: TextStyle(color: kc.danger, fontSize: 13),
            ),
          ),
          if (c.target != null)
            TextButton(
              key: const ValueKey('nn-retry'),
              onPressed: () => c.go(c.target!),
              child: Text(nt(context, 'nn_retry')),
            ),
        ],
      ),
    );
  }

  Widget _downloadBanner(BuildContext context) {
    final d = c.download!;
    final kc = KestrelColors.of(context);
    if (_lastSavedPrompt != d.name && d.savedTo == null) {
      _lastSavedPrompt = d.name;
      WidgetsBinding.instance.addPostFrameCallback((_) => c.saveDownload());
    }
    return Container(
      key: const ValueKey('nn-download'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(
        color: kc.accentSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              d.savedTo != null
                  ? nt(context, 'nn_saved', {'where': d.savedTo!})
                  : nt(context, 'nn_download_ready', {
                      'name': d.name,
                      'size': formatBytes(d.size),
                    }),
              style: TextStyle(color: kc.accentText, fontSize: 13),
            ),
          ),
          if (d.savedTo == null)
            TextButton(
              key: const ValueKey('nn-save'),
              onPressed: c.saveDownload,
              child: Text(nt(context, 'nn_save')),
            ),
          IconButton(
            icon: KIcon(KIcons.close, size: 18, color: kc.accentText),
            onPressed: c.dismissDownload,
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    final doc = c.document;
    if (doc == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                nt(context, 'nn_empty_page'),
                textAlign: TextAlign.center,
                style: TextStyle(color: KestrelColors.of(context).muted),
              ),
              if (!widget.desktop) ...[
                const SizedBox(height: 14),
                FilledButton(
                  key: const ValueKey('nn-open-nodes'),
                  onPressed: () => _showSeg(1),
                  child: Text(nt(context, 'nn_open_nodes')),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final view = MicronView(
      key: _viewKey,
      document: doc,
      zoom: _zoom,
      wrapAll: _wrapAll,
      padding: widget.desktop
          ? const EdgeInsets.fromLTRB(40, 28, 40, 28)
          : const EdgeInsets.fromLTRB(20, 16, 20, 24),
      onZoomChanged: (z) => _savePrefs(zoom: z),
      onLink: (target, data) => c.followLink(target, data),
      loadImage: c.loadImage,
      autoLoadImages: c.autoLoadImages,
      loadPartial: c.loadPartial,
    );
    // desktop: the page takes the whole pane, so wide pages fit at a
    // readable size instead of shrinking into a fixed column
    return view;
  }
}
