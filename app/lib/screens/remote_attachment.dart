import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../providers.dart';
import '../storage/message_attachment.dart';
import 'chat_attachments.dart' show formatBytes;
import '../theme/notices.dart';

/// Placeholder of an attachment whose bytes are still on another device of
/// the group: name, size and a download button (docs/device-sync.md,
/// "Attachments"). Over the internet the app fetches it by itself; over LoRa
/// only this tap does.
class RemoteAttachmentTile extends ConsumerStatefulWidget {
  const RemoteAttachmentTile({
    super.key,
    required this.messageId,
    required this.position,
    required this.file,
  });

  final int messageId;
  final int position;
  final MessageAttachment file;

  @override
  ConsumerState<RemoteAttachmentTile> createState() =>
      _RemoteAttachmentTileState();
}

class _RemoteAttachmentTileState extends ConsumerState<RemoteAttachmentTile> {
  bool _loading = false;

  IconData get _icon => switch (widget.file.kind) {
    AttachmentKind.photo => Icons.image_outlined,
    AttachmentKind.voice => Icons.mic_none,
    AttachmentKind.contact => Icons.person_outline,
    AttachmentKind.location => Icons.place_outlined,
    AttachmentKind.file => Icons.insert_drive_file_outlined,
  };

  Future<void> _download() async {
    setState(() => _loading = true);
    var ok = false;
    try {
      ok = await ref
          .read(nodeProvider)
          .downloadAttachment(widget.messageId, widget.position);
    } on Object {
      ok = false;
    }
    if (!mounted) return;
    setState(() => _loading = false);
    if (!ok) {
      showNotice(
        context,
        Strings.of(context).t('attachment_remote_offline'),
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final f = widget.file;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_icon),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(f.name, overflow: TextOverflow.ellipsis),
              Text(
                s.t('attachment_remote', {'size': formatBytes(s, f.size)}),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (_loading)
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          IconButton(
            tooltip: s.t('attachment_download'),
            onPressed: _download,
            icon: const Icon(Icons.download),
          ),
      ],
    );
  }
}
