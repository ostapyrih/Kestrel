import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../providers.dart';
import '../storage/database.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';

/// Settings, Appearance: theme, follow the system, less transparency,
/// compact lists. Stored per device.
class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final a = ref.watch(appearanceProvider);
    final repo = ref.read(repoProvider);
    Future<void> set(String key, String value) => repo.setSetting(key, value);

    final desktop = SettingsPage.isDesktopPane(context);
    return Scaffold(
      appBar: desktop ? null : TopBarNav(title: s.t('st_appearance')),
      body: Align(
        alignment: desktop ? Alignment.topCenter : Alignment.topLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: desktop ? 760 : double.infinity,
          ),
          child: ListView(
            padding: EdgeInsets.only(
              top: desktop ? 28 : 0,
              bottom: 24,
              left: desktop ? 24 : 0,
              right: desktop ? 24 : 0,
            ),
            children: [
              if (desktop)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    s.t('st_appearance'),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              SectionTitle(s.t('appearance_theme')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final cols = (box.maxWidth / 150).floor().clamp(2, 7);
                    return GridView.count(
                      crossAxisCount: cols,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.95,
                      children: [
                        for (final t in KestrelThemeId.values)
                          ThemePreview(
                            key: ValueKey('theme-${t.name}'),
                            theme: t,
                            label: s.t('theme_${t.name}'),
                            selected: t == a.theme,
                            onTap: () =>
                                set(SettingKeys.appearanceTheme, t.name),
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      SwitchListTile(
                        key: const ValueKey('appearance-system'),
                        title: Text(s.t('appearance_system')),
                        subtitle: Text(
                          s.t('appearance_system_hint', {
                            'light': s.t('theme_${a.lightPartner.name}'),
                            'dark': s.t('theme_${a.darkPartner.name}'),
                          }),
                        ),
                        value: a.followSystem,
                        onChanged: (v) => set(
                          SettingKeys.appearanceFollowSystem,
                          v ? '1' : '0',
                        ),
                      ),
                      const Divider(),
                      SwitchListTile(
                        key: const ValueKey('appearance-less-glass'),
                        title: Text(s.t('appearance_less_glass')),
                        subtitle: Text(s.t('appearance_less_glass_hint')),
                        value: a.lessGlass,
                        onChanged: (v) =>
                            set(SettingKeys.appearanceLessGlass, v ? '1' : '0'),
                      ),
                      const Divider(),
                      SwitchListTile(
                        key: const ValueKey('appearance-compact'),
                        title: Text(s.t('appearance_compact')),
                        subtitle: Text(s.t('appearance_compact_hint')),
                        value: a.compact,
                        onChanged: (v) =>
                            set(SettingKeys.appearanceCompact, v ? '1' : '0'),
                      ),
                    ],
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

/// A miniature chat in [theme]'s colours.
class ThemePreview extends StatelessWidget {
  const ThemePreview({
    super.key,
    required this.theme,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final KestrelThemeId theme;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = theme.colors;
    final ring = KestrelColors.of(context);
    Widget bar(Color color, double w, Alignment align) => Align(
      alignment: align,
      child: FractionallySizedBox(
        widthFactor: w,
        child: Container(
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: c.bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? ring.accent : ring.line,
              width: 2,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      bar(
                        Color.alphaBlend(c.bubbleIn, c.surface),
                        0.6,
                        Alignment.centerLeft,
                      ),
                      const SizedBox(height: 5),
                      bar(c.accent, 0.5, Alignment.centerRight),
                      const SizedBox(height: 5),
                      bar(c.lora, 0.3, Alignment.centerLeft),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
