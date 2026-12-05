import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../providers.dart';
import '../storage/database.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';

/// Settings, Appearance: theme, follow the system, less transparency,
/// compact lists, language. Stored per device.
class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = Strings.of(context);
    final a = ref.watch(appearanceProvider);
    final repo = ref.read(repoProvider);
    Future<void> set(String key, String value) => repo.setSetting(key, value);

    final desktop = SettingsPage.isDesktopPane(context);
    Widget toggle(String key, String title, String hint, bool v, String set_) =>
        KestrelRow(
          title: title,
          subtitle: hint,
          trailing: Switch(
            key: ValueKey(key),
            value: v,
            onChanged: (on) => set(set_, on ? '1' : '0'),
          ),
        );
    // Appearance.dc.html / DesktopSettings.dc.html: four themes a row, then
    // the switches in one card
    return SettingsPage(
      title: s.t('st_appearance'),
      children: [
        SectionTitle(s.t('appearance_theme')),
        LayoutBuilder(
          builder: (context, box) {
            final gap = desktop ? 12.0 : 8.0;
            final w = (box.maxWidth - 3 * gap) / 4;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final t in KestrelThemeId.values)
                  SizedBox(
                    width: w,
                    child: ThemePreview(
                      key: ValueKey('theme-${t.name}'),
                      theme: t,
                      label: s.t('theme_${t.name}'),
                      selected: t == a.theme,
                      previewHeight: desktop ? 70 : 44,
                      onTap: () => set(SettingKeys.appearanceTheme, t.name),
                    ),
                  ),
              ],
            );
          },
        ),
        KCardList(
          children: [
            toggle(
              'appearance-system',
              s.t('appearance_system'),
              s.t('appearance_system_hint', {
                'light': s.t('theme_${a.lightPartner.name}'),
                'dark': s.t('theme_${a.darkPartner.name}'),
              }),
              a.followSystem,
              SettingKeys.appearanceFollowSystem,
            ),
            toggle(
              'appearance-less-glass',
              s.t('appearance_less_glass'),
              s.t('appearance_less_glass_hint'),
              a.lessGlass,
              SettingKeys.appearanceLessGlass,
            ),
            toggle(
              'appearance-compact',
              s.t('appearance_compact'),
              s.t('appearance_compact_hint'),
              a.compact,
              SettingKeys.appearanceCompact,
            ),
          ],
        ),
        // language names stay in their own language
        SectionTitle(s.t('appearance_language')),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: desktop ? 420 : double.infinity,
            ),
            child: KestrelSegmented<String?>(
              keyPrefix: 'appearance-language',
              values: const [null, 'uk', 'en'],
              labels: [
                s.t('appearance_language_system'),
                'Українська',
                'English',
              ],
              selected: a.language,
              onChanged: (v) => set(SettingKeys.appLanguage, v ?? ''),
            ),
          ),
        ),
      ],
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
    this.previewHeight = 56,
  });

  /// The miniature chat: 44 on phones, 70 on desktop (the mockups).
  final double previewHeight;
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
          padding: const EdgeInsets.all(10),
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
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: previewHeight,
                child: Container(
                  padding: EdgeInsets.all(previewHeight < 60 ? 6 : 8),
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
                      SizedBox(height: previewHeight < 60 ? 4 : 5),
                      bar(c.accent, 0.5, Alignment.centerRight),
                      if (previewHeight >= 60) ...[
                        const SizedBox(height: 5),
                        bar(c.lora, 0.3, Alignment.centerLeft),
                      ],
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
