import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:reticulum/reticulum.dart';
import 'package:share_plus/share_plus.dart';

import '../node/attachment_fields.dart'
    show PaperRecipientUnknown, PaperTooLong;
import '../platform.dart';
import '../providers.dart';
import '../storage/chat_target.dart';
import '../storage/repo.dart' show ChatRow;
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import '../theme/notices.dart';
import 'bridge_setup_screen.dart' show scanQr;
import 'share_strings.dart';

/// About how much UTF-8 text fits one paper message: the QR capacity
/// ([LXMessage.paperMdu]) less the destination, the LXMF header and
/// signature, the encryption (ephemeral key, IV, HMAC, padding) and the
/// msgpack framing. The router has the final word ([PaperTooLong]).
const paperTextBudget = LXMessage.paperMdu - 16 - 16 - 64 - 80 - 16 - 20;

/// Opens the paper message screen for [target] (PaperMessage.dc.html): a
/// page on phones, a dialog on desktop. [text] starts the message (the
/// composer's text); [onCreated] gets the chat a draft becomes.
Future<void> openPaperMessage(
  BuildContext context, {
  required ChatTarget target,
  required String name,
  String text = '',
  ValueChanged<int>? onCreated,
}) {
  final body = PaperMessagePane(
    target: target,
    name: name,
    text: text,
    onCreated: onCreated,
  );
  if (MediaQuery.sizeOf(context).width >= wideLayoutBreakpoint) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 820),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 12, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        sst(ctx, 'paper_title'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('paper-close'),
                      tooltip: MaterialLocalizations.of(ctx).closeButtonTooltip,
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Flexible(child: body),
            ],
          ),
        ),
      ),
    );
  }
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (ctx) => Scaffold(
        appBar: TopBarNav(title: sst(ctx, 'paper_title')),
        body: body,
      ),
    ),
  );
}

/// A direct chat of our own address can get paper messages.
bool paperable(ChatRow chat) =>
    !chat.isRemote &&
    chat.accountIdentity == 'B' &&
    chat.kind == 'lxmf' &&
    chat.peerHash != null;

/// [openPaperMessage] for a stored chat (the contact sheet and pane).
Future<void> openPaperForChat(BuildContext context, ChatRow chat) =>
    openPaperMessage(
      context,
      target: ChatTarget(
        chatId: chat.id,
        identity: 'B',
        peer: chat.peerHash!,
        name: chat.displayTitle,
      ),
      name: chat.displayTitle,
    );

/// Write a paper message to [target]'s peer, or read one received.
class PaperMessagePane extends ConsumerStatefulWidget {
  const PaperMessagePane({
    super.key,
    required this.target,
    required this.name,
    this.text = '',
    this.onCreated,
  });

  final ChatTarget target;
  final String name;
  final String text;
  final ValueChanged<int>? onCreated;

  @override
  ConsumerState<PaperMessagePane> createState() => _PaperMessagePaneState();
}

class _PaperMessagePaneState extends ConsumerState<PaperMessagePane> {
  late final _text = TextEditingController(text: widget.text);

  /// The code of the text as it was when it was created.
  String? _uri;
  String? _uriText;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  int get _bytes => utf8.encode(_text.text.trim()).length;

  Future<void> _make() async {
    final text = _text.text.trim();
    if (text.isEmpty || _busy) return;
    final notice = noticesOf(context);
    setState(() => _busy = true);
    try {
      final paper = await ref
          .read(nodeProvider)
          .writePaperMessage(widget.target, text);
      if (widget.target.isDraft) widget.onCreated?.call(paper.chatId);
      if (!mounted) return;
      setState(() {
        _uri = paper.uri;
        _uriText = text;
      });
    } on PaperRecipientUnknown {
      notice(sst(context, 'paper_unknown_key'), error: true);
    } on PaperTooLong {
      notice(sst(context, 'paper_too_long'), error: true);
    } on Object {
      notice(sst(context, 'paper_failed'), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String uri) async {
    await Clipboard.setData(ClipboardData(text: uri));
    if (mounted) showNotice(context, sst(context, 'paper_copied'));
  }

  Future<void> _share(String uri) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: uri,
        subject: sst(context, 'paper_title'),
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Future<void> _read(String? uri) async {
    if (uri == null || uri.trim().isEmpty || !mounted) return;
    final notice = noticesOf(context);
    final failed = sst(context, 'paper_in_failed');
    final LxmPaperResult r;
    try {
      r = await ref.read(nodeProvider).readPaperMessage(uri.trim());
    } on Object {
      notice(failed, error: true);
      return;
    }
    if (!mounted) return;
    notice(
      sst(context, switch (r) {
        LxmPaperResult.delivered => 'paper_in_delivered',
        LxmPaperResult.duplicate => 'paper_in_duplicate',
        LxmPaperResult.invalid => 'paper_in_invalid',
        LxmPaperResult.notForUs => 'paper_in_not_for_us',
        LxmPaperResult.persistFailed => 'paper_in_failed',
      }),
      error: r != LxmPaperResult.delivered && r != LxmPaperResult.duplicate,
    );
  }

  Future<void> _paste() async {
    final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    final uri = await showDialog<String>(
      context: context,
      builder: (_) => _PasteDialog(
        initial: clip.trim().toLowerCase().startsWith('lxm://')
            ? clip.trim()
            : '',
      ),
    );
    await _read(uri);
  }

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final bytes = _bytes;
    final over = bytes > paperTextBudget;
    final uri = _uriText == _text.text.trim() ? _uri : null;
    final phone = !isDesktop;
    return ListView(
      key: const ValueKey('paper-pane'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      children: [
        Text(
          sst(context, 'paper_hint', {'name': widget.name}),
          style: TextStyle(color: c.muted, fontSize: 13.5, height: 1.45),
        ),
        const SizedBox(height: 12),
        KField(
          label: sst(context, 'paper_text'),
          child: TextField(
            key: const ValueKey('paper-text'),
            controller: _text,
            minLines: 3,
            maxLines: 6,
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Text(
            sst(context, 'paper_bytes', {
              'used': '$bytes',
              'limit': _thousands(paperTextBudget),
            }),
            key: const ValueKey('paper-bytes'),
            style: TextStyle(color: over ? c.danger : c.muted, fontSize: 12),
          ),
        ),
        const SizedBox(height: 12),
        if (uri == null)
          FilledButton(
            key: const ValueKey('paper-make'),
            onPressed: _text.text.trim().isEmpty || over || _busy
                ? null
                : _make,
            child: Text(sst(context, 'paper_make')),
          )
        else
          Container(
            key: const ValueKey('paper-code'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: c.surface,
              border: Border.all(color: c.line),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      // dark modules on white: scanners need the contrast
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: QrImageView(
                      key: const ValueKey('paper-qr'),
                      data: uri,
                      size: 260,
                      padding: EdgeInsets.zero,
                      errorCorrectionLevel: QrErrorCorrectLevel.L,
                      backgroundColor: Colors.white,
                      semanticsLabel: sst(context, 'paper_title'),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _ellipsize(uri),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: c.muted,
                    fontSize: 12,
                    fontFamily: kestrelMonoFamily,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('paper-copy'),
                        onPressed: () => _copy(uri),
                        child: Text(sst(context, 'paper_copy')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('paper-share'),
                        onPressed: () => _share(uri),
                        child: Text(sst(context, 'paper_share')),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  sst(context, 'paper_saved_hint'),
                  style: TextStyle(color: c.muted, fontSize: 12),
                ),
              ],
            ),
          ),
        const SizedBox(height: 18),
        SectionTitle(sst(context, 'paper_received_title')),
        const SizedBox(height: 8),
        KCardList(
          children: [
            if (phone)
              KestrelRow(
                key: const ValueKey('paper-scan'),
                title: sst(context, 'paper_scan'),
                trailing: const SizedBox.shrink(),
                onTap: () async => _read(await scanQr(context)),
              ),
            KestrelRow(
              key: const ValueKey('paper-paste'),
              title: sst(context, 'paper_paste'),
              trailing: const SizedBox.shrink(),
              onTap: _paste,
            ),
          ],
        ),
      ],
    );
  }
}

String _thousands(int n) {
  final s = '$n';
  return s.length <= 3
      ? s
      : '${s.substring(0, s.length - 3)} ${s.substring(s.length - 3)}';
}

String _ellipsize(String uri) => uri.length <= 32
    ? uri
    : '${uri.substring(0, 18)}…${uri.substring(uri.length - 6)}';

/// Asks for a paper code; owns its field so the field outlives the
/// closing animation.
class _PasteDialog extends StatefulWidget {
  const _PasteDialog({required this.initial});

  final String initial;

  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  late final _field = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KDialog(
    title: sst(context, 'paper_paste_title'),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(sst(context, 'paper_cancel')),
      ),
      FilledButton(
        key: const ValueKey('paper-paste-read'),
        onPressed: () => Navigator.pop(context, _field.text),
        child: Text(sst(context, 'paper_read')),
      ),
    ],
    children: [
      TextField(
        key: const ValueKey('paper-paste-field'),
        controller: _field,
        autofocus: true,
        maxLines: 4,
        minLines: 2,
        style: TextStyle(fontFamily: kestrelMonoFamily, fontSize: 13),
        decoration: const InputDecoration(hintText: 'lxm://…'),
      ),
    ],
  );
}
