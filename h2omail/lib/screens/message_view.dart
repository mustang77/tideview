import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../jmap/jmap_client.dart';
import '../util/format.dart';
import '../util/look.dart';
import '../util/save_file.dart';
import '../util/text_size.dart';
import '../widgets/email_tile.dart';
import '../widgets/html_view.dart';

/// Reading view (Gmail style): toolbar, subject + folder chip, sender row,
/// attachments, the message, then Balas / Teruskan.
class MessageView extends StatelessWidget {
  final EmailDetail detail;
  final JmapClient client;
  final VoidCallback onDelete;
  final VoidCallback onMarkUnread;
  final VoidCallback onReply;
  final VoidCallback? onForward;
  final VoidCallback? onArchive;
  final VoidCallback? onStar;
  final VoidCallback? onBack;
  final String? folderName;

  const MessageView({
    super.key,
    required this.detail,
    required this.client,
    required this.onDelete,
    required this.onMarkUnread,
    required this.onReply,
    this.onForward,
    this.onArchive,
    this.onStar,
    this.onBack,
    this.folderName,
  });

  /// Token logins fetch the file with the login and save it; password
  /// logins open the server link as before.
  Future<void> _open(BuildContext context, EmailAttachment a) async {
    if (!client.usesToken) {
      await launchUrl(Uri.parse(client.downloadUrl(a)), mode: LaunchMode.externalApplication);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await client.downloadBytes(a);
      final saved = await saveBytes(a.name, a.type, bytes);
      if (!saved) {
        await launchUrl(Uri.parse(client.downloadUrl(a)),
            mode: LaunchMode.inAppWebView,
            webViewConfiguration: WebViewConfiguration(headers: client.authHeader));
      }
    } on JmapException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = detail.header;
    final cs = Theme.of(context).colorScheme;
    final look = MailLook.of(context);
    final name = h.from.isNotEmpty ? h.from.first.display : '(tanpa pengirim)';
    final addr = h.from.isNotEmpty ? (h.from.first.email ?? '') : '';
    final toText = detail.to.map((a) => a.display).join(', ');
    final ccText = detail.cc.map((a) => a.display).join(', ');
    final narrow = MediaQuery.sizeOf(context).width < 700;
    Widget tool(IconData i, String tip, VoidCallback? f, String key) => IconButton(
        key: ValueKey(key), tooltip: tip, onPressed: f, icon: Icon(i), color: cs.onSurfaceVariant);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: Row(children: [
            const SizedBox(width: 4),
            if (onBack != null) tool(Icons.arrow_back, 'Kembali', onBack, 'msg-back'),
            if (onArchive != null) tool(Icons.archive_outlined, 'Arsipkan', onArchive, 'msg-archive'),
            tool(Icons.delete_outline, 'Hapus', onDelete, 'msg-delete'),
            tool(Icons.mark_email_unread_outlined, 'Tandai belum dibaca', onMarkUnread, 'msg-unread'),
            const Spacer(),
          ]),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 8, 16, 4),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(h.subject.isEmpty ? '(tanpa subjek)' : h.subject,
                        style: TextStyle(
                            fontSize: narrow ? 20 : 22,
                            fontWeight: FontWeight.w500,
                            height: 1.3,
                            color: cs.onSurface)),
                    if (folderName != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                            color: look.chip, borderRadius: BorderRadius.circular(4)),
                        child: Text(folderName!,
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(narrow ? 16 : 16, 12, 8, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SenderAvatar(name: name),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(children: [
                              TextSpan(
                                  text: name,
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                              if (addr.isNotEmpty && addr != name && !narrow)
                                TextSpan(
                                    text: '  <$addr>',
                                    style: TextStyle(
                                        fontSize: 12.5, color: cs.onSurfaceVariant)),
                            ]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (addr.isNotEmpty && addr != name && narrow)
                            Text(addr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                          if (toText.isNotEmpty)
                            Text('kepada $toText',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                          if (ccText.isNotEmpty)
                            Text('cc $ccText',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                          narrow ? formatDateShort(h.receivedAt) : formatDateFull(h.receivedAt),
                          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                    ),
                    if (onStar != null)
                      StarButton(on: h.flagged, onTap: onStar)
                    else
                      const SizedBox(width: 8),
                    if (!narrow)
                      IconButton(
                          tooltip: 'Balas',
                          visualDensity: VisualDensity.compact,
                          color: cs.onSurfaceVariant,
                          onPressed: onReply,
                          icon: const Icon(Icons.reply)),
                  ],
                ),
              ),
              if (detail.attachments.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(narrow ? 16 : 68, 10, 16, 0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final a in detail.attachments)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                              side: BorderSide(color: look.line),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10))),
                          icon: Icon(
                              a.type.contains('pdf')
                                  ? Icons.picture_as_pdf_outlined
                                  : a.type.startsWith('image/')
                                      ? Icons.image_outlined
                                      : Icons.attach_file,
                              size: 18,
                              color: a.type.contains('pdf') ? const Color(0xFFD93025) : null),
                          label: Text('${a.name} (${formatSize(a.size)})',
                              overflow: TextOverflow.ellipsis),
                          onPressed: () => _open(context, a),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: narrow ? 0 : 52),
                  child: detail.html != null
                      ? HtmlContentView(html: detail.html!)
                      : SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: SelectableText(detail.text ?? '(email kosong)',
                              style: const TextStyle(fontSize: kEmailFontSize, height: 1.6)),
                        ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(narrow ? 16 : 68, 10, 16, 14),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('msg-reply'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: onReply,
                icon: const Icon(Icons.reply, size: 18),
                label: const Text('Balas'),
              ),
              if (onForward != null)
                OutlinedButton.icon(
                  key: const ValueKey('msg-forward'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                  onPressed: onForward,
                  icon: const Icon(Icons.forward_outlined, size: 18),
                  label: const Text('Teruskan'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
