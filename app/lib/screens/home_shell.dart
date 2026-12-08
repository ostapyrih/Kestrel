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

/// The five sections of the app (bottom tabs on phones, rail on desktop).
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

  static const _railWidth = 84.0;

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
            child: Stack(
              children: [
                Positioned.fill(left: _railWidth, child: pages),
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: SectionRail(selected: section, onSelect: go),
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

KIconData _icon(HomeSection s, {bool rail = false}) => switch (s) {
  HomeSection.chats => rail ? KIcons.railChats : KIcons.chats,
  HomeSection.nodes => rail ? KIcons.railNodes : KIcons.nodes,
  HomeSection.browser => rail ? KIcons.railBrowser : KIcons.browser,
  HomeSection.lora => rail ? KIcons.railLora : KIcons.lora,
  HomeSection.settings => rail ? KIcons.railSettings : KIcons.settings,
};

/// Short label (tab bar, rail) and full name (tooltip, screen readers).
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
    this.rail = false,
  });

  final HomeSection section;
  final bool rail;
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
      // rail's opaque surface and the highlight would not show
      child: Material(
        color: selected ? c.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(rail ? 14 : 28),
        child: InkWell(
          borderRadius: BorderRadius.circular(rail ? 14 : 28),
          onTap: onTap,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KIcon(_icon(section, rail: rail), size: 22, color: fg),
                    SizedBox(height: rail ? 4 : 3),
                    Text(
                      labels.$1,
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: TextStyle(
                        color: fg,
                        fontSize: rail ? 11 : 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (badge > 0)
                Positioned(
                  top: rail ? 2 : 0,
                  right: rail ? 8 : 6,
                  child: CountBadge(badge, small: true),
                ),
              if (dot)
                Positioned(
                  top: 6,
                  right: 14,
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

/// Desktop: section rail on the left.
class SectionRail extends ConsumerWidget {
  const SectionRail({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final HomeSection selected;
  final ValueChanged<HomeSection> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final unread = ref.watch(unreadTotalProvider).value ?? 0;
    final loraOn = ref.watch(loraOnProvider);
    final mod = Platform.isMacOS ? '⌘' : 'Ctrl+';
    return SizedBox(
      width: 84,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: GlassSurface(
                frosted: true,
                // the pages start right of the rail: only the window
                // background is behind it
                blur: false,
                borderRadius: BorderRadius.circular(26),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'K',
                          style: TextStyle(
                            color: c.onAccent,
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      for (final (i, sec) in HomeSection.values.indexed) ...[
                        Tooltip(
                          message: '${_labels(s, sec).$2} ($mod${i + 1})',
                          waitDuration: const Duration(milliseconds: 500),
                          child: SizedBox(
                            width: 68,
                            height: 60,
                            child: _TabItem(
                              key: ValueKey('rail-${sec.name}'),
                              rail: true,
                              section: sec,
                              labels: _labels(s, sec),
                              selected: sec == selected,
                              badge: sec == HomeSection.chats ? unread : 0,
                              dot: sec == HomeSection.lora && loraOn,
                              onTap: () => onSelect(sec),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text('${mod}1…5', style: TextStyle(color: c.muted, fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
