// The legacy window_manager API, as in native_desktop.dart.
// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart' as wm;

import '../theme/kestrel_theme.dart';

/// Windows and Linux draw no system title bar: the app paints its own window
/// buttons and drag strip ([WindowFrame]). Set in `main` once the native
/// window host is in use (tests keep the plain window).
bool useCustomTitleBar = false;

/// Whether this platform gets the custom title bar with window buttons
/// (macOS keeps its traffic lights, see [useMacTitleBar]).
bool get customTitleBarPlatform => Platform.isWindows || Platform.isLinux;

/// macOS: the window has no title bar of its own (MainFlutterWindow.swift),
/// only the traffic lights over the app; [WindowFrame] keeps the top strip
/// free and draggable. Set in `main` with the native window host.
bool useMacTitleBar = false;

/// Hides the system title bar (the frame and resizing stay).
Future<void> hideSystemTitleBar() => wm.windowManager.setTitleBarStyle(
  wm.TitleBarStyle.hidden,
  windowButtonVisibility: false,
);

/// The window chrome over the whole app: a drag strip along the top and the
/// minimise / maximise / close buttons in the top right corner.
class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});

  final Widget child;

  static const height = 32.0;

  /// The strip under the macOS traffic lights.
  static const macHeight = 28.0;

  @override
  Widget build(BuildContext context) {
    if (!useCustomTitleBar && !useMacTitleBar) return child;
    final mac = !useCustomTitleBar;
    final height = mac ? macHeight : WindowFrame.height;
    final mq = MediaQuery.of(context);
    return Stack(
      children: [
        // bars that respect the safe area (TopBarNav, ChatTopBar) start
        // below the window buttons; their background still fills the top
        MediaQuery(
          data: mq.copyWith(
            padding: mq.padding.copyWith(top: height),
            viewPadding: mq.viewPadding.copyWith(top: height),
          ),
          child: child,
        ),
        Positioned(
          top: 0,
          left: 0,
          right: mac ? 0 : WindowButtons.width,
          height: height,
          // translucent: clicks still reach what is under the strip; only a
          // drag moves the window
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) => wm.windowManager.startDragging(),
          ),
        ),
        if (!mac) const Positioned(top: 0, right: 0, child: WindowButtons()),
      ],
    );
  }
}

/// Minimise, maximise / restore and close, Windows-style.
class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key});

  static const width = 46.0 * 3;

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> with wm.WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    wm.windowManager.addListener(this);
    wm.windowManager.isMaximized().then((v) {
      if (mounted) setState(() => _maximized = v);
    });
  }

  @override
  void dispose() {
    wm.windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    final l = MaterialLocalizations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CaptionButton(
          key: const ValueKey('window-minimize'),
          icon: Icons.remove,
          tooltip: 'Minimize',
          onTap: () => wm.windowManager.minimize(),
        ),
        _CaptionButton(
          key: const ValueKey('window-maximize'),
          icon: _maximized ? Icons.filter_none : Icons.crop_square,
          iconSize: _maximized ? 13 : 15,
          tooltip: _maximized ? 'Restore' : 'Maximize',
          onTap: () => _maximized
              ? wm.windowManager.unmaximize()
              : wm.windowManager.maximize(),
        ),
        _CaptionButton(
          key: const ValueKey('window-close'),
          icon: Icons.close,
          tooltip: l.closeButtonTooltip,
          close: true,
          // goes through the close policy (tray or quit), like the system
          // button did
          onTap: () => wm.windowManager.close(),
        ),
      ],
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconSize = 16,
    this.close = false,
  });

  final IconData icon;
  final double iconSize;
  final String tooltip;
  final VoidCallback onTap;
  final bool close;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final bg = !_hover
        ? Colors.transparent
        : (widget.close ? const Color(0xFFE81123) : c.surface2);
    final fg = _hover && widget.close ? Colors.white : c.muted;
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 46,
            height: WindowFrame.height,
            color: bg,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: fg),
          ),
        ),
      ),
    );
  }
}
