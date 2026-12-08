import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../l10n/strings.dart';
import '../node/attachment_fields.dart';
import '../node/contact_attachment.dart';
import '../node/photo_attachment.dart';
import '../node/voice_attachment.dart';
import '../providers.dart';
import '../storage/message_attachment.dart';
import '../theme/kestrel_icons.dart';
import '../theme/kestrel_theme.dart';
import '../theme/kestrel_widgets.dart';
import 'chats_screen.dart' show shortAddress;

/// What the attach sheet, the desktop attach menu or the mic picked.
enum AttachChoice { camera, gallery, file, contact, voice }

/// The system camera is offered on phones; desktops pick image files.
bool get canTakePhoto =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Reads at most [limit] bytes of a picked file, refusing larger ones.
Future<Uint8List> _readLimited(
  Stream<List<int>> Function([int? start, int? end]) open,
  int length,
  int limit,
) async {
  if (length > limit) throw ArgumentError('attachment too large');
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in open(0, limit + 1)) {
    if (buffer.length + chunk.length > limit) {
      throw ArgumentError('attachment too large');
    }
    buffer.add(chunk);
  }
  return buffer.takeBytes();
}

/// A photo from the camera or the gallery (phones: the system pickers;
/// desktop: an image file), compressed for the radio budget.
Future<MessageAttachment?> pickChatPhoto({required bool camera}) async {
  const limit = 20 * maxAttachmentBytes;
  final Uint8List bytes;
  if (camera || canTakePhoto) {
    final picked = await ImagePicker().pickImage(
      source: camera ? ImageSource.camera : ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (picked == null) return null;
    bytes = await _readLimited(picked.openRead, await picked.length(), limit);
  } else {
    final result = await FilePicker.pickFiles(type: FileType.image);
    if (result.isEmpty) return null;
    final path = result.single.path;
    if (path == null) return null;
    final file = File(path);
    bytes = await _readLimited(file.openRead, await file.length(), limit);
  }
  return MessageAttachment(
    name: 'photo.jpg',
    bytes: await compute(compressAttachmentPhoto, bytes),
    kind: AttachmentKind.photo,
  );
}

/// Any file, sent with its original bytes.
Future<MessageAttachment?> pickChatFile() async {
  final result = await FilePicker.pickFiles(type: FileType.any);
  if (result.isEmpty) return null;
  final picked = result.single;
  final path = picked.path;
  if (path == null) return null;
  final file = File(path);
  final bytes = await _readLimited(
    file.openRead,
    await file.length(),
    maxAttachmentBytes,
  );
  return MessageAttachment(name: picked.name, bytes: bytes);
}

/// Picks a contact to share: a bottom sheet on phones, a dialog on desktop.
/// Known chats come first, then the peers heard on the network; [exclude]
/// (the open chat's peer) is left out.
Future<SharedContact?> pickChatContact(
  BuildContext context,
  WidgetRef ref, {
  String? exclude,
  bool desktop = false,
}) async {
  final repo = ref.read(repoProvider);
  final chats = await repo.chats(accountIdentity: 'B');
  final peers = await repo.peers(limit: 200);
  if (!context.mounted) return null;
  final contacts = <String, String>{
    for (final chat in chats)
      if (chat.peerHash != null) chat.peerHash!: chat.displayTitle,
  };
  for (final peer in peers) {
    contacts.putIfAbsent(peer.hash, () => peer.displayName ?? peer.hash);
  }
  contacts.remove(exclude);
  final list = [
    for (final e in contacts.entries) (name: e.value, address: e.key),
  ];
  final s = Strings.of(context);
  if (desktop) {
    final height = MediaQuery.sizeOf(context).height;
    return showKDialog<SharedContact>(
      context,
      (ctx) => KDialog(
        title: s.t('share_contact_title'),
        width: 480,
        children: [
          SizedBox(
            height: (height - 260).clamp(220, 440),
            child: ContactPicker(contacts: list, desktop: true),
          ),
        ],
      ),
    );
  }
  return showModalBottomSheet<SharedContact>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => FractionallySizedBox(
      heightFactor: 0.8,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: SheetHeader(s.t('share_contact_title')),
            ),
            Expanded(child: ContactPicker(contacts: list)),
          ],
        ),
      ),
    ),
  );
}

/// Search and a list of contacts; a tap returns the contact.
class ContactPicker extends StatefulWidget {
  const ContactPicker({
    super.key,
    required this.contacts,
    this.desktop = false,
  });

  final List<SharedContact> contacts;
  final bool desktop;

  @override
  State<ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<ContactPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final c in widget.contacts)
        if (q.isEmpty ||
            c.name.toLowerCase().contains(q) ||
            c.address.contains(q))
          c,
    ];
    final edge = widget.desktop ? 0.0 : 20.0;
    return Column(
      key: const ValueKey('contact-picker'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: edge),
          child: SearchField(
            hint: s.t('share_contact_search'),
            dense: widget.desktop,
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: shown.isEmpty
              ? EmptyState(
                  s.t(
                    widget.contacts.isEmpty
                        ? 'share_contact_empty'
                        : 'share_contact_none',
                  ),
                )
              : ListView.builder(
                  itemCount: shown.length,
                  padding: EdgeInsets.only(bottom: widget.desktop ? 0 : 16),
                  itemBuilder: (_, i) {
                    final c = shown[i];
                    final named = c.name != c.address;
                    return ListRow(
                      key: ValueKey('share-contact-${c.address}'),
                      dense: widget.desktop,
                      leading: KestrelAvatar(
                        name: named ? c.name : '?',
                        size: widget.desktop ? 36 : 42,
                      ),
                      title: named ? c.name : shortAddress(c.address),
                      subtitle: shortAddress(c.address),
                      monoSubtitle: true,
                      onTap: () => Navigator.pop(context, c),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

Future<MessageAttachment?> recordChatVoice(BuildContext context) async {
  final recorder = AudioRecorder();
  final bytes = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? subscription;
  Timer? timer;
  const limit = voiceSampleRate * maxVoiceSeconds * 2;
  try {
    if (!await recorder.hasPermission()) {
      throw StateError('microphone permission denied');
    }
    if (!context.mounted) return null;
    final stream = await recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: voiceSampleRate,
        numChannels: 1,
      ),
    );
    final full = ValueNotifier(false);
    Object? recordingError;
    try {
      subscription = stream.listen(
        (chunk) {
          final remaining = limit - bytes.length;
          if (remaining <= 0) return;
          bytes.add(
            chunk.length <= remaining
                ? chunk
                : Uint8List.sublistView(chunk, 0, remaining),
          );
        },
        onError: (Object error) {
          recordingError = error;
          full.value = true;
        },
      );
      if (!context.mounted) return null;
      Future<void>? stopped;
      timer = Timer(const Duration(seconds: maxVoiceSeconds), () {
        stopped = recorder.stop().then<void>(
          (_) {},
          onError: (Object error) {
            recordingError = error;
          },
        );
        full.value = true;
      });
      final keep = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final s = Strings.of(ctx);
          return ValueListenableBuilder(
            valueListenable: full,
            builder: (_, ready, _) => AlertDialog(
              title: Text(s.t('attach_voice_title')),
              content: Text(
                s.t(ready ? 'voice_ready' : 'voice_recording', {
                  'seconds': '$maxVoiceSeconds',
                }),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(s.t('cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(s.t('voice_use')),
                ),
              ],
            ),
          );
        },
      );
      timer.cancel();
      await (stopped ?? recorder.stop());
      if (keep != true) return null;
      if (recordingError != null) throw recordingError!;
      final data = bytes.takeBytes();
      if (data.isEmpty) throw StateError('empty recording');
      return encodeVoiceAttachment(data);
    } finally {
      timer?.cancel();
      await subscription?.cancel();
      full.dispose();
    }
  } finally {
    await recorder.dispose();
  }
}

final messageAttachmentsProvider = FutureProvider.autoDispose
    .family<List<MessageAttachment>, int>(
      (ref, id) => ref.watch(repoProvider).messageAttachments(id),
    );

final _photoSizes = Expando<Size>();

/// Pixel size of an image from its header (no full decode), cached per
/// byte buffer; null when the bytes are not an image this app can read.
Size? photoSize(Uint8List bytes) {
  final cached = _photoSizes[bytes];
  if (cached != null) return cached;
  try {
    final info = img.findDecoderForData(bytes)?.startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    return _photoSizes[bytes] = Size(
      info.width.toDouble(),
      info.height.toDouble(),
    );
  } on Object {
    return null;
  }
}

/// The size a photo takes in a bubble: as wide as fits, the aspect ratio
/// kept within limits (very long or wide photos are cropped).
Size photoBubbleSize(Size image, {bool desktop = false}) {
  final maxW = desktop ? 340.0 : 260.0;
  final maxH = desktop ? 380.0 : 340.0;
  const minW = 150.0, minH = 100.0;
  final aspect = image.width / image.height;
  final w = (maxH * aspect).clamp(minW, maxW);
  final h = (w / aspect).clamp(minH, maxH);
  return Size(w, h);
}

/// "12 КБ": a byte count for people.
String formatBytes(Strings s, int n) {
  if (n < 1024) return s.t('size_b', {'n': '$n'});
  if (n < 1024 * 1024) {
    return s.t('size_kb', {'n': (n / 1024).toStringAsFixed(n < 10240 ? 1 : 0)});
  }
  return s.t('size_mb', {'n': (n / 1024 / 1024).toStringAsFixed(1)});
}

/// The bubble of a message: background, tail and border, the message's
/// attachments and its text. A photo fills the top of the bubble edge to
/// edge and sets the bubble's width (as in Telegram); files and contacts
/// are cards above the text.
class MessageBubbleFrame extends ConsumerWidget {
  const MessageBubbleFrame({
    super.key,
    required this.messageId,
    required this.text,
    required this.textBuilder,
    required this.out,
    this.desktop = false,
    this.openContact,
  });

  /// Null for messages of other devices (no local attachment rows).
  final int? messageId;
  final String text;
  final Widget Function(String text) textBuilder;
  final bool out;
  final bool desktop;
  final ValueChanged<SharedContact>? openContact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = KestrelColors.of(context);
    final id = messageId;
    final files = id == null
        ? const <MessageAttachment>[]
        : ref.watch(messageAttachmentsProvider(id)).value ?? const [];
    MessageAttachment? photo;
    Size? size;
    for (final f in files) {
      if (f.kind != AttachmentKind.photo) continue;
      size = photoSize(f.bytes);
      if (size != null) {
        photo = f;
        break;
      }
    }
    var caption = text;
    for (final f in files) {
      final contact = f.kind == AttachmentKind.contact
          ? readContactAttachment(f)
          : null;
      // the plain-text fallback that goes with a contact card
      final fallback = contact == null
          ? null
          : '${contact.name}\n${contact.address}';
      if (fallback != null && caption.endsWith(fallback)) {
        caption = caption.substring(0, caption.length - fallback.length).trim();
      }
    }
    final content = [
      for (final f in files)
        if (f != photo)
          AttachmentCard(
            file: f,
            out: out,
            messageId: id,
            openContact: openContact,
          ),
      if (caption.isNotEmpty) textBuilder(caption),
    ];
    const r = Radius.circular(18);
    const tail = Radius.circular(6);
    final radius = BorderRadius.only(
      topLeft: r,
      topRight: r,
      bottomLeft: out ? r : tail,
      bottomRight: out ? tail : r,
    );
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, w) in content.indexed) ...[
          if (i > 0) const SizedBox(height: 8),
          w,
        ],
      ],
    );
    const pad = EdgeInsets.fromLTRB(13, 9, 13, 9);
    final border = out ? null : Border.all(color: c.line);
    if (photo == null) {
      return Container(
        padding: pad,
        decoration: BoxDecoration(
          color: out ? c.bubbleOut : c.bubbleIn,
          border: border,
          borderRadius: radius,
        ),
        child: column,
      );
    }
    final box = photoBubbleSize(size!, desktop: desktop);
    return Container(
      width: box.width,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: out ? c.bubbleOut : c.bubbleIn,
        borderRadius: radius,
      ),
      // the border goes over the photo, so it is not clipped away
      foregroundDecoration: border == null
          ? null
          : BoxDecoration(border: border, borderRadius: radius),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ChatPhoto(
            key: ValueKey('chat-photo-$id'),
            photo: photo,
            height: box.height,
          ),
          if (content.isNotEmpty) Padding(padding: pad, child: column),
        ],
      ),
    );
  }
}

/// A photo in a bubble; a tap opens it full screen.
class ChatPhoto extends StatelessWidget {
  const ChatPhoto({super.key, required this.photo, required this.height});

  final MessageAttachment photo;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      image: true,
      button: true,
      label: Strings.of(context).t('attach_photo'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openPhotoViewer(context, photo),
        child: MouseRegion(
          cursor: SystemMouseCursors.zoomIn,
          child: SizedBox(
            height: height,
            child: Image.memory(
              photo.bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: (400 * ratio).round(),
              errorBuilder: (_, _, _) => ColoredBox(
                color: c.surface2,
                child: Center(child: KIcon(KIcons.photo, color: c.muted)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A file, contact or voice attachment as a card inside a bubble.
class AttachmentCard extends StatelessWidget {
  const AttachmentCard({
    super.key,
    required this.file,
    required this.out,
    this.messageId,
    this.openContact,
  });

  final MessageAttachment file;
  final bool out;
  final int? messageId;
  final ValueChanged<SharedContact>? openContact;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final c = KestrelColors.of(context);
    final contact = file.kind == AttachmentKind.contact
        ? readContactAttachment(file)
        : null;
    if (contact != null) {
      final named = contact.name != contact.address;
      return SizedBox(
        width: 240,
        child: Column(
          key: ValueKey('contact-card-$messageId'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                KestrelAvatar(
                  name: named ? contact.name : '?',
                  size: 44,
                  accent: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        named ? contact.name : s.t('attach_contact'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        shortAddress(contact.address),
                        style: TextStyle(
                          color: c.muted,
                          fontSize: 12.5,
                          fontFamily: kestrelMonoFamily,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Divider(height: 1, thickness: 1, color: c.line),
            TextButton(
              key: ValueKey('contact-write-$messageId'),
              onPressed: openContact == null
                  ? null
                  : () => openContact!(contact),
              style: TextButton.styleFrom(
                foregroundColor: c.accentText,
                padding: const EdgeInsets.only(top: 8),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                s.t('contact_card_write'),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }
    final voice =
        file.kind == AttachmentKind.voice &&
        codec2ModeForVoiceFile(file.name) != null;
    return _FileRow(
      key: ValueKey('file-card-$messageId-${file.name}'),
      icon: voice ? KIcons.play : KIcons.file,
      title: voice ? s.t('attach_voice_title') : file.name,
      subtitle: voice ? null : formatBytes(s, file.bytes.length),
      onTap: voice
          ? () => _playVoice(context, file)
          : () => saveAttachment(context, file),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    super.key,
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final KIconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
            child: KIcon(icon, size: 20, color: c.onAccent),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: TextStyle(color: c.muted, fontSize: 12.5),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

/// Saves an attachment where the person chooses.
Future<void> saveAttachment(
  BuildContext context,
  MessageAttachment file,
) async {
  try {
    await FilePicker.saveFile(fileName: file.name, bytes: file.bytes);
  } on Object {
    if (context.mounted) _showAttachmentError(context);
  }
}

/// A small preview of the attachment waiting in the composer.
class ComposerAttachmentThumb extends StatelessWidget {
  const ComposerAttachmentThumb({super.key, required this.file});

  final MessageAttachment file;

  @override
  Widget build(BuildContext context) {
    final c = KestrelColors.of(context);
    if (file.kind == AttachmentKind.photo) {
      return GestureDetector(
        onTap: () => openPhotoViewer(context, file),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            file.bytes,
            key: const ValueKey('composer-photo'),
            width: 40,
            height: 40,
            fit: BoxFit.cover,
            cacheWidth: 120,
          ),
        ),
      );
    }
    final contact = file.kind == AttachmentKind.contact
        ? readContactAttachment(file)
        : null;
    if (contact != null) {
      return KestrelAvatar(name: contact.name, size: 40, accent: true);
    }
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
      child: KIcon(
        file.kind == AttachmentKind.voice ? KIcons.voice : KIcons.file,
        size: 18,
        color: c.accentText,
      ),
    );
  }
}

/// Label and line for the composer preview of [file].
({String label, String text}) composerAttachmentLabel(
  Strings s,
  MessageAttachment file,
) => switch (file.kind) {
  AttachmentKind.photo => (
    label: s.t('attach_photo'),
    text: formatBytes(s, file.bytes.length),
  ),
  AttachmentKind.contact => (
    label: s.t('attach_contact'),
    text: readContactAttachment(file)?.name ?? file.name,
  ),
  AttachmentKind.voice => (
    label: s.t('attach_voice_title'),
    text: formatBytes(s, file.bytes.length),
  ),
  AttachmentKind.file => (
    label: s.t('attach_file'),
    text: '${file.name} · ${formatBytes(s, file.bytes.length)}',
  ),
};

/// Opens [photo] full screen: pinch or scroll to zoom, save, close with
/// the back button, Escape or the close button.
Future<void> openPhotoViewer(BuildContext context, MessageAttachment photo) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: false,
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, _, _) => PhotoViewer(photo: photo),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween(begin: 0.94, end: 1.0).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        ),
      ),
    );

class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.photo});

  final MessageAttachment photo;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  bool _chrome = true;

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    // a photo viewer is dark in every theme, like the system galleries
    const ink = Colors.white;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          key: const ValueKey('photo-viewer'),
          color: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: () => setState(() => _chrome = !_chrome),
                  child: InteractiveViewer(
                    maxScale: 6,
                    child: Center(
                      child: Image.memory(
                        widget.photo.bytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedOpacity(
                opacity: _chrome ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: IgnorePointer(
                  ignoring: !_chrome,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x99000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                        child: Row(
                          children: [
                            IconButton(
                              key: const ValueKey('photo-close'),
                              tooltip: MaterialLocalizations.of(context)
                                  .closeButtonLabel,
                              color: ink,
                              onPressed: () => Navigator.maybePop(context),
                              icon: const KIcon(KIcons.close, color: ink),
                            ),
                            const Spacer(),
                            IconButton(
                              key: const ValueKey('photo-save'),
                              tooltip: s.t('photo_save'),
                              color: ink,
                              onPressed: () =>
                                  saveAttachment(context, widget.photo),
                              icon: const KIcon(KIcons.download, color: ink),
                            ),
                          ],
                        ),
                      ),
                    ),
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

Future<void> _playVoice(BuildContext context, MessageAttachment file) async {
  final player = AudioPlayer();
  Directory? temporary;
  try {
    final bytes = await compute(playableVoice, file);
    if (bytes == null) {
      throw StateError('unsupported Codec2 recording');
    }
    if (!context.mounted) return;
    temporary = await (await getTemporaryDirectory()).createTemp(
      'kestrel-voice-',
    );
    final wav = await File('${temporary.path}/voice.wav').writeAsBytes(bytes);
    await player.play(DeviceFileSource(wav.path, mimeType: 'audio/wav'));
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Strings.of(ctx).t('attach_voice_title')),
        content: StreamBuilder<Duration>(
          stream: player.onPositionChanged,
          builder: (_, value) {
            final seconds = value.data?.inSeconds ?? 0;
            return Text(
              '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(MaterialLocalizations.of(ctx).closeButtonLabel),
          ),
        ],
      ),
    );
  } on Object {
    if (context.mounted) _showAttachmentError(context);
  } finally {
    try {
      await player.dispose();
    } finally {
      if (temporary != null) await temporary.delete(recursive: true);
    }
  }
}

void _showAttachmentError(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(Strings.of(context).t('attachment_failed'))),
  );
}
