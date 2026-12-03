import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';

/// The Nodes section: everything heard on the network (people, pages, mail
/// nodes). A placeholder until step R4 of the redesign fills it.
class NodesScreen extends StatelessWidget {
  const NodesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tab_nodes_full'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          StubOutline(
            key: const ValueKey('nodes-stub'),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.t('nodes_stub_title'),
                        style: TextStyle(
                          color: c.text,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SoonChip(),
                  ],
                ),
                const SizedBox(height: 8),
                Text(s.t('nodes_stub_body'), style: TextStyle(color: c.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
