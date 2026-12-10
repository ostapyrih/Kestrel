import 'package:material_ui/material_ui.dart';

import '../desktop/window_frame.dart' show useMacTitleBar, macTrafficLightsBand;
import 'kestrel_icons.dart';
import 'kestrel_theme.dart';

// ---------------------------------------------------------------------------
// List components. Each class has a mockup component of the same name in
// docs/design/project (page "Компоненти"): change both together.
// ---------------------------------------------------------------------------

/// `SearchField.dc.html`: the search input above a list.
class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.hint,
    this.controller,
    this.onChanged,
    this.dense = false,
    this.autofocus = false,
    this.focusNode,
  });

  final TextEditingController? controller;
  final bool autofocus;
  final FocusNode? focusNode;
  final String hint;
  final ValueChanged<String>? onChanged;

  /// Desktop list panes: a lower field.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return TextField(
      controller: controller,
      autofocus: autofocus,
      focusNode: focusNode,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: dense ? 9 : 11,
        ),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 12, right: 8),
          child: KIcon(KIcons.search, size: 18, color: c.muted),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
      ),
      onChanged: onChanged,
    );
  }
}

/// `EmptyState`: a muted line where a list has nothing to show.
class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: KestrelColors.of(context).muted),
    ),
  );
}

/// `ListRow.dc.html`: a row of a node, bookmark or heard list: leading
/// avatar or icon, a one-line title with an optional [tag] (after the title
/// on the phone, at the end of the row on desktop), a one-line subtitle and
/// a trailing widget. Highlighted when [selected]; [onMenu] opens the row's
/// menu on long press and right click, anchored to the row.
class ListRow extends StatelessWidget {
  const ListRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.tag,
    this.trailing,
    this.selected = false,
    this.dense = false,
    this.monoSubtitle = false,
    this.onTap,
    this.onMenu,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? tag;
  final Widget? trailing;
  final bool selected;

  /// Desktop list panes: smaller type and padding, the tag at the end.
  final bool dense;
  final bool monoSubtitle;
  final VoidCallback? onTap;
  final void Function(BuildContext anchor)? onMenu;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final v = dense ? 9.0 : 10.0;
    return Builder(
      builder: (anchor) => Material(
        color: selected ? c.accentSoft : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onMenu == null ? null : () => onMenu!(anchor),
          onSecondaryTap: onMenu == null ? null : () => onMenu!(anchor),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, v, trailing == null ? 16 : 8, v),
            child: Row(
              children: [
                leading,
                SizedBox(width: dense ? 10 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: dense ? 14 : 15,
                                fontWeight: FontWeight.w500,
                                color: c.text,
                              ),
                            ),
                          ),
                          if (tag != null && !dense) ...[
                            const SizedBox(width: 6),
                            tag!,
                          ],
                        ],
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.muted,
                            fontSize: dense ? 12 : 13,
                            fontFamily: monoSubtitle ? kestrelMonoFamily : null,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (tag != null && dense) ...[const SizedBox(width: 8), tag!],
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// `InfoRow.dc.html`: "label — value" on a detail card; the value can be
/// selected and copied.
class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.label,
    required this.value,
    this.mono = false,
    this.color,
  });

  final String label;
  final String value;
  final bool mono;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: TextStyle(color: c.muted, fontSize: 14)),
          ),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: mono ? 13.5 : 14,
                color: color ?? c.text,
                fontFamily: mono ? kestrelMonoFamily : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// `DesktopListPane.dc.html`: the left pane of a desktop section, one width
/// for every section and tab: the title with a [note] on the right, the
/// filter [segments], the [search] field, the list and an optional [footer].
class DesktopListPane extends StatelessWidget {
  const DesktopListPane({
    super.key,
    required this.title,
    required this.child,
    this.note,
    this.segments,
    this.search,
    this.footer,
    this.actions = const [],
  });

  static const width = 360.0;

  /// Small buttons after the note (Nodes: the map).
  final List<Widget> actions;

  final String title;
  final Widget? note;
  final Widget? segments;
  final Widget? search;
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final footer = this.footer;
    return DesktopSideCard(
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
                        title,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (note != null)
                      DefaultTextStyle.merge(
                        style: TextStyle(color: c.muted, fontSize: 13),
                        child: note!,
                      ),
                    for (final a in actions) ...[const SizedBox(width: 8), a],
                  ],
                ),
                if (segments != null) ...[
                  const SizedBox(height: 12),
                  segments!,
                ],
                if (search != null) ...[const SizedBox(height: 12), search!],
              ],
            ),
          ),
          if (footer == null)
            Expanded(child: child)
          else ...[
            // the footer sits above the dock; the list above it needs no room
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: true,
                child: child,
              ),
            ),
            Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              child: footer,
            ),
          ],
        ],
      ),
    );
  }
}

/// Desktop: the left column of a section (chat list, node list, settings
/// areas, LoRa heard list) as a rounded card floating on the window, with
/// the section dock over its bottom (`HomeShell`). The card hands its
/// children a bottom padding of [dockClearance], so lists that take the
/// padding from `MediaQuery` scroll their last row clear of the dock.
class DesktopSideCard extends StatelessWidget {
  const DesktopSideCard({super.key, required this.child});

  final Widget child;

  /// Gap between the card and the window edges.
  static const margin = 10.0;
  static const radius = 22.0;

  /// Room the dock takes at the bottom of the card.
  static const dockClearance = 76.0;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return SizedBox(
      width: DesktopListPane.width,
      child: _DesktopCard(
        margin: const EdgeInsets.fromLTRB(margin, margin, 0, margin),
        color: KestrelColors.of(context).surface,
        child: MediaQuery(
          data: mq.copyWith(
            padding: mq.padding.copyWith(bottom: dockClearance),
          ),
          // macOS: the traffic lights sit in this band of the card
          child: useMacTitleBar
              ? Padding(
                  padding: const EdgeInsets.only(top: macTrafficLightsBand),
                  child: child,
                )
              : child,
        ),
      ),
    );
  }
}

/// Desktop: the right-hand side of a section (chat, node, page, settings
/// page) as a rounded card matching [DesktopSideCard]: the same radius,
/// border and gaps, so both cards line up at the top and the bottom.
class DesktopMainCard extends StatelessWidget {
  const DesktopMainCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _DesktopCard(
    margin: const EdgeInsets.all(DesktopSideCard.margin),
    color: KestrelColors.of(context).bg,
    child: child,
  );
}

class _DesktopCard extends StatelessWidget {
  const _DesktopCard({
    required this.margin,
    required this.color,
    required this.child,
  });

  final EdgeInsets margin;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(DesktopSideCard.radius);
    return Padding(
      padding: margin,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: KestrelColors.of(context).line),
          borderRadius: shape,
        ),
        child: ClipRRect(
          borderRadius: shape,
          child: ColoredBox(color: color, child: child),
        ),
      ),
    );
  }
}
