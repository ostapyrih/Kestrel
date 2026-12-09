import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../platform.dart' show wideLayoutBreakpoint;
import 'kestrel_colors.dart';
import 'kestrel_icons.dart';
import 'kestrel_widgets.dart';

/// Shows [text] as the app's one notice: a small glass card at the bottom
/// of the window, gone after a few seconds or a tap. [error] marks it with
/// the danger colour. A notice that is already showing is not repeated,
/// and a new one replaces the old.
void showNotice(BuildContext context, String text, {bool error = false}) =>
    noticesOf(context)(text, error: error);

/// Shows notices from [context] even after it is gone, for code that
/// awaits first: read it before the await.
typedef NoticeSender = void Function(String text, {bool error});

NoticeSender noticesOf(BuildContext context) {
  final host = context.findAncestorStateOfType<_NoticeHostState>();
  if (host != null) return host.show;
  // Outside the app shell (a bare widget in a test): the Material way.
  final messenger = ScaffoldMessenger.maybeOf(context);
  return (text, {error = false}) =>
      messenger?.showSnackBar(SnackBar(content: Text(text)));
}

/// Hosts the notices above every route, once for the whole window. The
/// snack bars it replaces showed once per pane on desktop (the chat list
/// and the chat are both scaffolds), so an error appeared twice.
class NoticeHost extends StatefulWidget {
  const NoticeHost({super.key, required this.child});

  final Widget? child;

  static const duration = Duration(seconds: 4);

  @override
  State<NoticeHost> createState() => _NoticeHostState();
}

typedef _Notice = ({String text, bool error, int id});

class _NoticeHostState extends State<NoticeHost> {
  _Notice? _notice;
  Timer? _timer;
  int _next = 0;

  void show(String text, {bool error = false}) {
    if (!mounted) return;
    _timer?.cancel();
    _timer = Timer(NoticeHost.duration, _hide);
    final same = _notice?.text == text && _notice?.error == error;
    // the same notice again only stays longer
    if (same) return;
    setState(() => _notice = (text: text, error: error, id: _next++));
  }

  void _hide() {
    _timer?.cancel();
    _timer = null;
    if (mounted && _notice != null) setState(() => _notice = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = _notice;
    final media = MediaQuery.of(context);
    final desktop = media.size.width >= wideLayoutBreakpoint;
    return Stack(
      children: [
        ?widget.child,
        Positioned(
          left: 16,
          right: 16,
          // above the phone composer and the desktop one
          bottom:
              media.viewInsets.bottom +
              media.padding.bottom +
              (desktop ? 96 : 84),
          child: IgnorePointer(
            ignoring: notice == null,
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0, .25),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: notice == null
                    ? const SizedBox.shrink()
                    : _NoticeCard(
                        key: ValueKey(notice.id),
                        text: notice.text,
                        error: notice.error,
                        onTap: _hide,
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    super.key,
    required this.text,
    required this.error,
    required this.onTap,
  });

  final String text;
  final bool error;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Semantics(
        liveRegion: true,
        container: true,
        child: GestureDetector(
          onTap: onTap,
          child: ConstrainedBox(
            key: const ValueKey('notice'),
            constraints: const BoxConstraints(maxWidth: 420),
            child: GlassSurface(
              frosted: true,
              borderRadius: BorderRadius.circular(16),
              padding: const EdgeInsets.fromLTRB(14, 11, 16, 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KIcon(
                    error ? KIcons.info : KIcons.check,
                    size: 18,
                    color: error ? c.danger : c.accentText,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      text,
                      style: TextStyle(
                        color: c.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
