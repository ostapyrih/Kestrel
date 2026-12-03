import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../platform.dart';
import '../providers.dart';
import '../theme/kestrel_widgets.dart';
import 'desktop_strings.dart';

/// Settings key of "Close to tray" ('0' = off; default on).
const closeToTrayKey = 'close_to_tray';

/// Reads the setting (default on).
bool closeToTrayFrom(String? stored) => stored != '0';

/// "Close to tray" as a settings row (DesktopAbout.dc.html). Desktop only.
class CloseToTrayRow extends ConsumerWidget {
  const CloseToTrayRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDesktop) return const SizedBox.shrink();
    final on = closeToTrayFrom(
      ref.watch(settingProvider(closeToTrayKey)).value,
    );
    return KestrelRow(
      title: dt(context, 'close_to_tray'),
      subtitle: dt(context, 'close_to_tray_hint'),
      trailing: Switch(
        key: const ValueKey('close-to-tray'),
        value: on,
        onChanged: (v) =>
            ref.read(repoProvider).setSetting(closeToTrayKey, v ? '1' : '0'),
      ),
    );
  }
}
