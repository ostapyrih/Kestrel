import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../lora/lora_providers.dart';
import '../lora/lora_screen.dart';
import '../nomadnet/nomad_screen.dart';
import '../platform.dart';
import '../providers.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'chats_screen.dart';
import 'nodes_screen.dart';
import 'settings_screen.dart';

/// The five sections of the app (bottom tabs on phones, a dock on desktop).
enum HomeSection { chats, nodes, browser, lora, settings }

class HomeSectionNotifier extends Notifier<HomeSection> {
  @override
  HomeSection build() => HomeSection.chats;

  void select(HomeSection s) => state = s;
}

final homeSectionProvider = NotifierProvider<HomeSectionNotifier, HomeSection>(
  HomeSectionNotifier.new,
);

/// Unread messages over all chats, whatever the chat-list filter (the same
/// count as the tray).
final unreadTotalProvider = StreamProvider<int>((ref) {
  final repo = ref.watch(repoProvider);
  return repo.watch(() async {
    final chats = await repo.chats();
    return chats.fold<int>(0, (a, c) => a + c.unread);
  });
});

/// A connected LoRa radio (the dot on the LoRa tab).
final loraOnProvider = Provider<bool>(
  (ref) => switch (ref.watch(loraViewProvider)) {
    AsyncData(:final value) => value.connected,
    _ => false,
  },
);

/// Root of the app: the sections and the navigation between them. Each
/// section keeps its state while another one is shown; it is built the
/// first time it is opened. Pages opened from a section cover the tab bar.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  final _visited = <HomeSection>{HomeSection.chats};

  static Widget _page(HomeSection s) => switch (s) {
    HomeSection.chats => const ChatsScreen(),
    HomeSection.nodes => const NodesScreen(),
    HomeSection.browser => const NomadScreen(),
    HomeSection.lora => const LoraScreen(),
    HomeSection.settings => const SettingsScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final section = ref.watch(homeSectionProvider);
    // out of the group (left here, or removed by another device): say so
    ref.listen(groupLeftProvider, (_, next) {
      final left = next.value;
      if (left == null) return;
      final s = Strings.of(context);
      final by = left.removedBy;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('group-left-dialog'),
          content: Text(
            by == null
                ? s.t('group_left')
                : s.t('group_removed_by', {'name': by}),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(s.t('ok')),
            ),
          ],
        ),
      );
    });
    _visited.add(section);
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    final pages = IndexedStack(
      index: section.index,
      children: [
        for (final s in HomeSection.values)
          _visited.contains(s)
              // A hidden section keeps its state, but its tickers stop and
              // Riverpod pauses its subscriptions: lists that follow every
              // announce do not rebuild off screen.
              ? TickerMode(
                  enabled: s == section,
                  child: KeyedSubtree(
                    key: ValueKey('section-${s.name}'),
                    child: _page(s),
                  ),
                )
              : const SizedBox.shrink(),
      ],
    );
    void go(HomeSection s) => ref.read(homeSectionProvider.notifier).select(s);

    if (wide) {
      return CallbackShortcuts(
        bindings: {
          for (final s in HomeSection.values) ...{
            SingleActivator(_digit(s), control: true): () => go(s),
            SingleActivator(_digit(s), meta: true): () => go(s),
          },
        },
        child: Focus(
          autofocus: true,
          child: Material(
            color: KestrelColors.of(context).bg,
            // the dock floats over the bottom of the section's side card
            // (DesktopSideCard), as in Telegram for macOS
            child: Stack(
              children: [
                Positioned.fill(child: pages),
                Positioned(
                  left: DesktopSideCard.margin,
                  width: DesktopListPane.width - DesktopSideCard.margin,
                  bottom: DesktopSideCard.margin * 2,
                  child: SectionDock(selected: section, onSelect: go),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return PopScope(
      // back on a section other than the chats returns to the chats first
      canPop: section == HomeSection.chats,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) go(HomeSection.chats);
      },
      child: Scaffold(
        extendBody: true,
        body: pages,
        bottomNavigationBar: SectionTabBar(selected: section, onSelect: go),
      ),
    );
  }

  static LogicalKeyboardKey _digit(HomeSection s) => switch (s) {
    HomeSection.chats => LogicalKeyboardKey.digit1,
    HomeSection.nodes => LogicalKeyboardKey.digit2,
    HomeSection.browser => LogicalKeyboardKey.digit3,
    HomeSection.lora => LogicalKeyboardKey.digit4,
    HomeSection.settings => LogicalKeyboardKey.digit5,
  };
}

KIconData _icon(HomeSection s) => switch (s) {
  HomeSection.chats => KIcons.chats,
  HomeSection.nodes => KIcons.nodes,
  HomeSection.browser => KIcons.browser,
  HomeSection.lora => KIcons.lora,
  HomeSection.settings => KIcons.settings,
};

/// Short label (tab bar, dock) and full name (tooltip, screen readers).
(String, String) _labels(Strings s, HomeSection sec) =>
    (s.t('tab_${sec.name}'), s.t('tab_${sec.name}_full'));

/// Phone: floating glass tab bar.
class SectionTabBar extends ConsumerWidget {
  const SectionTabBar({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final HomeSection selected;
  final ValueChanged<HomeSection> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final unread = ref.watch(unreadTotalProvider).value ?? 0;
    final loraOn = ref.watch(loraOnProvider);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        child: GlassSurface(
          frosted: true,
          borderRadius: BorderRadius.circular(34),
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                for (final (i, sec) in HomeSection.values.indexed) ...[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    child: _TabItem(
                      key: ValueKey('tab-${sec.name}'),
                      section: sec,
                      labels: _labels(s, sec),
                      selected: sec == selected,
                      badge: sec == HomeSection.chats ? unread : 0,
                      dot: sec == HomeSection.lora && loraOn,
                      onTap: () => onSelect(sec),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    super.key,
    required this.section,
    required this.labels,
    required this.selected,
    required this.badge,
    required this.dot,
    required this.onTap,
    this.compact = false,
  });

  final HomeSection section;

  /// Desktop dock: the icon alone (the name is in the tooltip).
  final bool compact;
  final (String, String) labels;
  final bool selected;
  final int badge;
  final bool dot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final fg = selected ? c.accentText : c.muted;
    return Semantics(
      label: labels.$2,
      selected: selected,
      button: true,
      excludeSemantics: true,
      // a Material of its own: Ink would paint on the Material behind the
      // bar's glass surface and the highlight would not show
      child: Material(
        color: selected ? c.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(28),
        child: InkWell(
          borderRadius: BorderRadius.circular(28),
          onTap: onTap,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KIcon(_icon(section), size: 22, color: fg),
                    if (!compact) ...[
                      const SizedBox(height: 3),
                      Text(
                        labels.$1,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: TextStyle(
                          color: fg,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (badge > 0)
                Positioned(
                  top: compact ? -2 : 0,
                  right: compact ? 2 : 6,
                  child: CountBadge(badge, small: true),
                ),
              if (dot)
                Positioned(
                  top: compact ? 4 : 6,
                  right: compact ? 8 : 14,
                  child: Container(
                    key: const ValueKey('lora-dot'),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: c.lora,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Desktop: a small frosted pill of section icons floating over the bottom
/// of the section's side card, as in Telegram for macOS; each tooltip names
/// the section and its Ctrl/⌘+digit shortcut.
class SectionDock extends ConsumerWidget {
  const SectionDock({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final HomeSection selected;
  final ValueChanged<HomeSection> onSelect;

  static const itemSize = Size(54, 44);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final unread = ref.watch(unreadTotalProvider).value ?? 0;
    final loraOn = ref.watch(loraOnProvider);
    final mod = Platform.isMacOS ? '⌘' : 'Ctrl+';
    return Center(
      heightFactor: 1,
      child: GlassSurface(
        frosted: true,
        borderRadius: BorderRadius.circular(28),
        padding: const EdgeInsets.all(6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, sec) in HomeSection.values.indexed) ...[
              if (i > 0) const SizedBox(width: 2),
              Tooltip(
                message: '${_labels(s, sec).$2} ($mod${i + 1})',
                waitDuration: const Duration(milliseconds: 500),
                child: SizedBox.fromSize(
                  size: itemSize,
                  child: _TabItem(
                    key: ValueKey('dock-${sec.name}'),
                    compact: true,
                    section: sec,
                    labels: _labels(s, sec),
                    selected: sec == selected,
                    badge: sec == HomeSection.chats ? unread : 0,
                    dot: sec == HomeSection.lora && loraOn,
                    onTap: () => onSelect(sec),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
