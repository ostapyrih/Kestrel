import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reticulum/reticulum.dart';

import '../platform.dart';
import '../providers.dart';
import '../theme/kestrel_colors.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_widgets.dart';
import 'call_providers.dart';
import 'call_service.dart';
import 'call_strings.dart';

/// The status line under the name: phase or duration, route and codec
/// (`0:42 · інтернет · Opus 16k`).
String callStatus(BuildContext context, CallView v, DateTime now) {
  final head = switch (v.phase) {
    CallPhase.dialing => ct(context, 'call_dialing'),
    CallPhase.ringing => ct(context, 'call_ringing'),
    CallPhase.incoming => ct(context, 'call_incoming'),
    CallPhase.connecting => ct(context, 'call_connecting'),
    CallPhase.established => formatCallDuration(
      now.difference(v.establishedAt ?? now),
    ),
    CallPhase.idle => switch (v.ended) {
      CallEndReason.busy => ct(context, 'call_end_busy'),
      CallEndReason.rejected => ct(context, 'call_end_rejected'),
      CallEndReason.noAnswer => ct(context, 'call_end_noanswer'),
      CallEndReason.unreachable => ct(context, 'call_end_unreachable'),
      _ => ct(context, 'call_ended'),
    },
  };
  if (v.phase == CallPhase.idle || v.phase == CallPhase.dialing) return head;
  final route = ct(context, v.viaLora ? 'call_lora' : 'call_internet');
  return '$head · $route · ${v.codecLabel}';
}

/// `m:ss`, or `h:mm:ss` past an hour.
String formatCallDuration(Duration d) {
  final s = d.inSeconds.clamp(0, 1 << 30);
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// The call: `Call.dc.html` on phones (full screen), `DesktopCall.dc.html`
/// on desktop (in the main card). Shown over the app while a call runs and
/// for a moment after it ends.
class CallPanel extends ConsumerStatefulWidget {
  const CallPanel({
    super.key,
    required this.view,
    this.desktop = false,
    this.onOpenChat,
  });

  final CallView view;
  final bool desktop;

  /// Opens a chat (the app's own navigation); null selects it in place.
  final void Function(int chatId)? onOpenChat;

  @override
  ConsumerState<CallPanel> createState() => _CallPanelState();
}

class _CallPanelState extends ConsumerState<CallPanel> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.view.phase == CallPhase.established) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _openChat() {
    final id = widget.view.chatId;
    if (id == null) return;
    ref.read(callMinimizedProvider.notifier).set(true);
    final open = widget.onOpenChat;
    if (open != null) {
      open(id);
    } else {
      ref.read(selectedChatProvider.notifier).select(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final c = KestrelColors.of(context);
    // read on tap: the service needs the node
    CallService calls() => ref.read(callServiceProvider);
    final incoming = v.phase == CallPhase.incoming;
    final ended = v.phase == CallPhase.idle;
    final phone = Platform.isAndroid || Platform.isIOS;
    final status = callStatus(context, v, DateTime.now());

    final header = <Widget>[
      KestrelAvatar(
        name: v.name,
        size: widget.desktop ? 120 : 112,
        accent: widget.desktop,
        lora: v.viaLora,
      ),
      const SizedBox(height: 14),
      Text(
        v.name,
        key: const ValueKey('call-name'),
        textAlign: TextAlign.center,
        style: TextStyle(
          color: c.text,
          fontSize: 28,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        status,
        key: const ValueKey('call-status'),
        textAlign: TextAlign.center,
        style: TextStyle(color: c.muted, fontSize: 15),
      ),
      if (v.noMicrophone && !ended) ...[
        const SizedBox(height: 12),
        StatusChip(ct(context, 'call_no_mic'), tone: ChipTone.danger),
      ],
    ];

    Widget roundAction(
      String key,
      KIconData icon,
      String label,
      VoidCallback? onTap, {
      bool on = false,
    }) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          toggled: on,
          child: GlassSurface(
            frosted: true,
            control: true,
            borderRadius: BorderRadius.circular(32),
            child: Material(
              color: on ? c.accentSoft : Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey(key),
                onTap: onTap,
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: Center(
                    child: KIcon(
                      icon,
                      size: 24,
                      color: on ? c.accentText : c.text,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: TextStyle(color: c.text, fontSize: 12)),
      ],
    );

    Widget bigButton(
      String key,
      String label,
      Color bg,
      VoidCallback onTap, {
      bool answer = false,
    }) => Semantics(
      button: true,
      label: label,
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey(key),
          onTap: onTap,
          child: SizedBox(
            width: 72,
            height: 72,
            child: Center(
              child: Transform.rotate(
                // the handset lies down to hang up
                angle: answer ? 0 : 2.356,
                child: const KIcon(KIcons.call, size: 28, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );

    final answerColor = const Color(0xFF3FA56B);
    final hint = Text(
      ct(context, v.viaLora ? 'call_hint_lora' : 'call_hint_internet'),
      textAlign: TextAlign.center,
      style: TextStyle(color: c.muted, fontSize: 12),
    );

    if (widget.desktop) {
      Widget btn(
        String key,
        String label,
        VoidCallback? onTap, {
        Color? bg,
        bool on = false,
      }) => SizedBox(
        width: 140,
        child: bg != null
            ? FilledButton(
                key: ValueKey(key),
                style: FilledButton.styleFrom(
                  backgroundColor: bg,
                  foregroundColor: Colors.white,
                ),
                onPressed: onTap,
                child: Text(label),
              )
            : OutlinedButton(
                key: ValueKey(key),
                style: on
                    ? OutlinedButton.styleFrom(
                        backgroundColor: c.accentSoft,
                        foregroundColor: c.accentText,
                      )
                    : null,
                onPressed: onTap,
                child: Text(label),
              ),
      );
      return Material(
        color: c.bg,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...header,
                const SizedBox(height: 32),
                if (!ended)
                  Wrap(
                    spacing: 14,
                    runSpacing: 14,
                    alignment: WrapAlignment.center,
                    children: incoming
                        ? [
                            btn(
                              'call-decline',
                              ct(context, 'call_decline'),
                              () => calls().hangup(),
                              bg: c.danger,
                            ),
                            btn(
                              'call-answer',
                              ct(context, 'call_answer'),
                              () => calls().answer(),
                              bg: answerColor,
                            ),
                          ]
                        : [
                            btn(
                              'call-mute',
                              ct(context, 'call_mic'),
                              () => calls().toggleMute(),
                              on: v.muted,
                            ),
                            if (v.chatId != null)
                              btn(
                                'call-chat',
                                ct(context, 'call_chat'),
                                _openChat,
                              ),
                            btn(
                              'call-hangup',
                              ct(context, 'call_hangup'),
                              () => calls().hangup(),
                              bg: c.danger,
                            ),
                          ],
                  ),
                const SizedBox(height: 18),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: hint,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: c.bg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 72, 24, 32),
          child: Column(
            children: [
              ...header,
              const Spacer(),
              if (!ended && !incoming)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    roundAction(
                      'call-mute',
                      v.muted ? KIcons.micOff : KIcons.mic,
                      ct(context, 'call_mic'),
                      () => calls().toggleMute(),
                      on: v.muted,
                    ),
                    if (phone)
                      roundAction(
                        'call-speaker',
                        KIcons.speaker,
                        ct(context, 'call_speaker'),
                        () => calls().toggleSpeaker(),
                        on: v.speaker,
                      ),
                    roundAction(
                      'call-chat',
                      KIcons.chats,
                      ct(context, 'call_chat'),
                      v.chatId == null ? null : _openChat,
                    ),
                  ],
                ),
              const SizedBox(height: 24),
              if (incoming)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    bigButton(
                      'call-decline',
                      ct(context, 'call_decline'),
                      c.danger,
                      () => calls().hangup(),
                    ),
                    bigButton(
                      'call-answer',
                      ct(context, 'call_answer'),
                      answerColor,
                      () => calls().answer(),
                      answer: true,
                    ),
                  ],
                )
              else if (!ended)
                bigButton(
                  'call-hangup',
                  ct(context, 'call_hangup'),
                  c.danger,
                  () => calls().hangup(),
                ),
              const SizedBox(height: 16),
              hint,
            ],
          ),
        ),
      ),
    );
  }
}

/// A slim bar over the app while a minimised call runs: tap to return.
class CallBar extends ConsumerWidget {
  const CallBar({super.key, required this.view});

  final CallView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    return Material(
      color: c.accent,
      child: InkWell(
        key: const ValueKey('call-bar'),
        onTap: () => ref.read(callMinimizedProvider.notifier).set(false),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                KIcon(KIcons.call, size: 16, color: c.onAccent),
                const SizedBox(width: 8),
                Expanded(
                  child: StreamBuilder<void>(
                    stream: Stream<void>.periodic(const Duration(seconds: 1)),
                    builder: (context, _) => Text(
                      '${view.name} · '
                      '${callStatus(context, view, DateTime.now())}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.onAccent, fontSize: 13),
                    ),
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

/// Puts the call over the app: the whole screen on phones, the main card on
/// desktop, or a bar on top while the user is in the chat.
class CallHost extends ConsumerWidget {
  const CallHost({super.key, required this.child, this.onOpenChat});

  final Widget child;
  final void Function(int chatId)? onOpenChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(callViewProvider).value;
    final minimized = ref.watch(callMinimizedProvider);
    if (v == null) return child;
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint;
    if (minimized && v.active) {
      return Column(
        children: [
          CallBar(view: v),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: child,
            ),
          ),
        ],
      );
    }
    if (minimized) return child;
    final panel = CallPanel(
      key: const ValueKey('call-panel'),
      view: v,
      desktop: wide,
      onOpenChat: onOpenChat,
    );
    if (!wide) {
      // the phone panel covers the app: the chat composer under it lets go
      // of the keyboard, which would hide the buttons and could not be closed
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => FocusManager.instance.primaryFocus?.unfocus(),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: ExcludeFocus(excluding: !wide, child: child),
        ),
        if (wide)
          Positioned(
            left: DesktopListPane.width,
            top: 0,
            right: 0,
            bottom: 0,
            child: DesktopMainCard(child: panel),
          )
        else
          Positioned.fill(child: panel),
      ],
    );
  }
}
