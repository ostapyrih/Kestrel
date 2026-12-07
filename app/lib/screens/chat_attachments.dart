import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

Future<MessageAttachment?> pickChatFile({required bool photo}) async {
  final result = await FilePicker.pickFiles(
    type: photo ? FileType.image : FileType.any,
  );
  if (result.isEmpty) return null;
  final picked = result.single;
  final path = picked.path;
  if (path == null) return null;
  final file = File(path);
  final limit = photo ? 20 * maxAttachmentBytes : maxAttachmentBytes;
  if (await file.length() > limit) throw ArgumentError('attachment too large');
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, limit + 1)) {
    if (buffer.length + chunk.length > limit) {
      throw ArgumentError('attachment too large');
    }
    buffer.add(chunk);
  }
  final bytes = buffer.takeBytes();
  return photo
      ? MessageAttachment(
          name: 'photo.jpg',
          bytes: await compute(compressAttachmentPhoto, bytes),
          kind: AttachmentKind.photo,
        )
      : MessageAttachment(name: picked.name, bytes: bytes);
}

Future<SharedContact?> pickChatContact(
  BuildContext context,
  WidgetRef ref,
) async {
  final repo = ref.read(repoProvider);
  final chats = await repo.chats(accountIdentity: 'B');
  final peers = await repo.peers(limit: 100);
  if (!context.mounted) return null;
  final contacts = {
    for (final peer in peers) peer.hash: peer.displayName ?? peer.hash,
    for (final chat in chats)
      if (chat.peerHash != null) chat.peerHash!: chat.displayTitle,
  };
  return showDialog<SharedContact>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(Strings.of(ctx).t('attach_contact')),
      children: [
        if (contacts.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(Strings.of(ctx).t('chats_empty')),
          ),
        for (final entry in contacts.entries)
          SimpleDialogOption(
            onPressed: () =>
                Navigator.pop(ctx, (name: entry.value, address: entry.key)),
            child: ListTile(
              title: Text(entry.value),
              subtitle: Text(entry.key),
            ),
          ),
      ],
    ),
  );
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

final _attachmentsProvider = FutureProvider.autoDispose
    .family<List<MessageAttachment>, int>(
      (ref, id) => ref.watch(repoProvider).messageAttachments(id),
    );

class ChatAttachmentPreview extends ConsumerWidget {
  const ChatAttachmentPreview({
    super.key,
    required this.messageId,
    this.openContact,
  });

  final int messageId;
  final ValueChanged<SharedContact>? openContact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final files = ref.watch(_attachmentsProvider(messageId)).value ?? const [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final file in files)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _view(context, file),
          ),
      ],
    );
  }

  Widget _view(BuildContext context, MessageAttachment file) {
    final s = Strings.of(context);
    if (file.kind == AttachmentKind.photo) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(
            file.bytes,
            fit: BoxFit.contain,
            cacheWidth: 720,
            errorBuilder: (_, _, _) => _saveButton(context, file),
          ),
        ),
      );
    }
    final contact = file.kind == AttachmentKind.contact
        ? readContactAttachment(file)
        : null;
    if (contact != null) {
      return TextButton.icon(
        onPressed: openContact == null ? null : () => openContact!(contact),
        icon: const Icon(Icons.person_outline),
        label: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(contact.name),
            Text(contact.address),
            Text(s.t('open_chat')),
          ],
        ),
      );
    }
    if (file.kind == AttachmentKind.voice &&
        codec2ModeForVoiceFile(file.name) != null) {
      return TextButton.icon(
        onPressed: () => _playVoice(context, file),
        icon: const Icon(Icons.play_arrow),
        label: Text(s.t('attach_voice_title')),
      );
    }
    return _saveButton(context, file);
  }

  Widget _saveButton(BuildContext context, MessageAttachment file) =>
      TextButton.icon(
        onPressed: () async {
          try {
            await FilePicker.saveFile(fileName: file.name, bytes: file.bytes);
          } on Object {
            if (context.mounted) _showAttachmentError(context);
          }
        },
        icon: const Icon(Icons.download),
        label: Text(file.name),
      );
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
