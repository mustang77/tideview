import 'package:flutter/material.dart';

import '../jmap/jmap_client.dart';
import '../util/format.dart';
import '../util/look.dart';

/// Gmail-like avatar colours (readable white letter in light and dark).
const _avatarColors = [
  Color(0xFF1A73E8), Color(0xFFD93025), Color(0xFF188038), Color(0xFFE37400),
  Color(0xFF9334E6), Color(0xFF12B5CB), Color(0xFFC5221F), Color(0xFF3C4043),
  Color(0xFFB06000), Color(0xFF1E8E3E),
];

Color senderColor(String seed) {
  var h = 0;
  for (final c in seed.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _avatarColors[h % _avatarColors.length];
}

String _fromText(EmailHeader e) =>
    e.from.isNotEmpty ? e.from.first.display : '(tanpa pengirim)';

class SenderAvatar extends StatelessWidget {
  final String name;
  final double size;
  const SenderAvatar({super.key, required this.name, this.size = 40});

  @override
  Widget build(BuildContext context) => CircleAvatar(
        radius: size / 2,
        backgroundColor: senderColor(name),
        foregroundColor: Colors.white,
        child: Text(name.isNotEmpty ? name.characters.first.toUpperCase() : '?',
            style: TextStyle(fontSize: size * .42, fontWeight: FontWeight.w600)),
      );
}

class StarButton extends StatelessWidget {
  final bool on;
  final VoidCallback? onTap;
  final double size;
  const StarButton({super.key, required this.on, this.onTap, this.size = 20});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: on ? 'Hapus bintang' : 'Beri bintang',
        visualDensity: VisualDensity.compact,
        onPressed: onTap,
        icon: Icon(on ? Icons.star_rounded : Icons.star_outline_rounded,
            size: size + 2,
            color: on
                ? MailLook.of(context).star
                : Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

/// Phone / narrow list: avatar, sender + time, subject, one line of preview, star.
class EmailTile extends StatelessWidget {
  final EmailHeader email;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onStar;

  const EmailTile({
    super.key,
    required this.email,
    required this.onTap,
    this.selected = false,
    this.onStar,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final from = _fromText(email);
    final bold = email.seen ? FontWeight.w500 : FontWeight.w800;
    final muted = cs.onSurfaceVariant;
    return Material(
      color: selected
          ? Color.alphaBlend(cs.primary.withValues(alpha: .14), MailLook.of(context).page)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SenderAvatar(name: from),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                        child: Text(from,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 16, fontWeight: bold)),
                      ),
                      const SizedBox(width: 8),
                      Text(formatDateShort(email.receivedAt),
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: email.seen ? FontWeight.w500 : FontWeight.w800,
                              color: email.seen ? muted : cs.onSurface)),
                      const SizedBox(width: 10),
                    ]),
                    Text(email.subject,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontWeight: bold)),
                    Row(children: [
                      Expanded(
                        child: Text(email.preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w400, color: muted)),
                      ),
                      if (email.hasAttachment)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(Icons.attach_file, size: 16, color: muted),
                        ),
                    ]),
                  ],
                ),
              ),
              if (onStar != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: StarButton(on: email.flagged, onTap: onStar),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wide list (Gmail desktop): one line per email; hovering shows quick actions
/// in place of the time.
class EmailRow extends StatefulWidget {
  final EmailHeader email;
  final VoidCallback onTap;
  final VoidCallback onStar;
  final VoidCallback onDelete;
  final VoidCallback onToggleRead;
  final VoidCallback? onArchive;

  const EmailRow({
    super.key,
    required this.email,
    required this.onTap,
    required this.onStar,
    required this.onDelete,
    required this.onToggleRead,
    this.onArchive,
  });

  @override
  State<EmailRow> createState() => _EmailRowState();
}

class _EmailRowState extends State<EmailRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.email;
    final cs = Theme.of(context).colorScheme;
    final look = MailLook.of(context);
    final from = _fromText(e);
    final w = e.seen ? FontWeight.w500 : FontWeight.w800;
    Widget act(IconData i, String tip, VoidCallback f, String key) => IconButton(
          key: ValueKey('$key-${e.id}'),
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          iconSize: 20,
          color: cs.onSurfaceVariant,
          onPressed: f,
          icon: Icon(i),
        );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: e.seen ? look.rowRead : look.card,
        elevation: _hover ? 2 : 0,
        shadowColor: Colors.black54,
        child: InkWell(
          onTap: widget.onTap,
          child: Container(
            height: 44,
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: look.line))),
            padding: const EdgeInsets.only(left: 8, right: 12),
            child: Row(children: [
              StarButton(on: e.flagged, onTap: widget.onStar),
              const SizedBox(width: 4),
              SizedBox(
                width: 200,
                child: Text(from,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: w, color: cs.onSurface)),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: e.subject,
                        style: TextStyle(fontWeight: w, color: cs.onSurface)),
                    TextSpan(
                        text: e.preview.isEmpty ? '' : '  –  ${e.preview}',
                        style: TextStyle(fontWeight: FontWeight.w400, color: cs.onSurfaceVariant)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (e.hasAttachment && !_hover)
                Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Icon(Icons.attach_file,
                      size: 16, color: cs.onSurfaceVariant),
                ),
              const SizedBox(width: 10),
              if (_hover) ...[
                if (widget.onArchive != null)
                  act(Icons.archive_outlined, 'Arsipkan', widget.onArchive!, 'row-archive'),
                act(Icons.delete_outline, 'Hapus', widget.onDelete, 'row-delete'),
                act(e.seen ? Icons.mark_email_unread_outlined : Icons.drafts_outlined,
                    e.seen ? 'Tandai belum dibaca' : 'Tandai sudah dibaca',
                    widget.onToggleRead, 'row-read'),
              ] else
                SizedBox(
                  width: 64,
                  child: Text(formatDateShort(e.receivedAt),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: w,
                          color: e.seen ? cs.onSurfaceVariant : cs.onSurface)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
