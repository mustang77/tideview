import 'package:flutter/material.dart';

import '../jmap/jmap_client.dart';
import '../util/brand.dart';
import '../util/format.dart';
import '../util/signature.dart';

class ComposeScreen extends StatefulWidget {
  final JmapClient client;
  final String sentMailboxId;
  final EmailDetail? replyTo;

  /// Forward: subject "Fwd: ..." and the original text quoted below (attachments are not carried over).
  final EmailDetail? forward;

  /// Set when the composer is the floating window on a wide screen (instead of
  /// its own page): called with true after sending, false when closed.
  final void Function(bool sent)? onClose;

  const ComposeScreen({
    super.key,
    required this.client,
    required this.sentMailboxId,
    this.replyTo,
    this.forward,
    this.onClose,
  });

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _to = TextEditingController();
  final _cc = TextEditingController();
  final _subject = TextEditingController();
  final _body = TextEditingController();
  bool _busy = false;

  Signature _sig = const Signature(enabled: false);
  bool _useSig = false;

  @override
  void initState() {
    super.initState();
    _loadSignature();
    if (widget.forward != null) _fillForward(widget.forward!);
    final r = widget.replyTo;
    if (r != null) {
      final h = r.header;
      final replyAddr = h.from.isNotEmpty ? (h.from.first.email ?? '') : '';
      _to.text = replyAddr;
      _subject.text = h.subject.toLowerCase().startsWith('re:')
          ? h.subject
          : 'Re: ${h.subject}';
      final original = (r.text ?? '').trim();
      if (original.isNotEmpty) {
        final quoted =
            original.split('\n').map((l) => '> $l').join('\n');
        _body.text =
            '\n\nPada ${formatDateFull(h.receivedAt)}, $replyAddr menulis:\n$quoted';
        _body.selection = const TextSelection.collapsed(offset: 0);
      }
    }
  }

  void _fillForward(EmailDetail f) {
    final h = f.header;
    _subject.text =
        h.subject.toLowerCase().startsWith('fwd:') ? h.subject : 'Fwd: ${h.subject}';
    final from = h.from.isNotEmpty ? h.from.first.full : '';
    final to = f.to.map((a) => a.full).join(', ');
    _body.text = '\n\n---------- Pesan terusan ----------\n'
        'Dari: $from\nTanggal: ${formatDateFull(h.receivedAt)}\n'
        'Subjek: ${h.subject}\nKepada: $to\n\n${(f.text ?? '').trim()}';
    _body.selection = const TextSelection.collapsed(offset: 0);
  }

  Future<void> _loadSignature() async {
    final s = await SignatureStore.load(widget.client.username);
    if (!mounted) return;
    setState(() {
      _sig = s;
      _useSig = s.enabled;
    });
  }

  bool get _hasSignature =>
      !_sig.isEmpty || _sig.logoAvailableFor(widget.client.username);

  String _plainToHtml(String s) {
    final esc = s
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('\n', '<br>');
    return '<div style="font-family:Arial,Helvetica,sans-serif;'
        'font-size:14px;color:#222222;line-height:1.5;">$esc</div>';
  }

  List<String> _splitAddresses(String raw) => raw
      .split(RegExp(r'[,;\s]+'))
      .map((s) => s.trim())
      .where((s) => s.contains('@'))
      .toList();

  Future<void> _send() async {
    final to = _splitAddresses(_to.text);
    if (to.isEmpty) {
      _toast('Isi alamat tujuan (kolom Kepada).');
      return;
    }
    setState(() => _busy = true);
    try {
      final email = widget.client.username;
      final fromName = _sig.senderNameFor(email);
      final useSig = _useSig && _hasSignature;

      var textBody = _body.text;
      String? htmlBody;

      if (useSig) {
        textBody = '${_body.text}\n\n${_sig.toText(email)}';
        htmlBody =
            '${_plainToHtml(_body.text)}<br><br>${_sig.toHtml(email)}';
      }

      await widget.client.sendEmail(
        sentMailboxId: widget.sentMailboxId,
        to: to,
        cc: _splitAddresses(_cc.text),
        subject: _subject.text.trim().isEmpty
            ? '(tanpa subjek)'
            : _subject.text.trim(),
        textBody: textBody,
        fromName: fromName,
        htmlBody: htmlBody,
      );
      if (!mounted) return;
      if (widget.onClose != null) {
        widget.onClose!(true);
      } else {
        Navigator.of(context).pop(true);
      }
    } on JmapException catch (e) {
      _toast(e.message);
    } catch (e) {
      _toast('Gagal mengirim: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor:
          widget.onClose == null ? null : Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        automaticallyImplyLeading: widget.onClose == null,
        toolbarHeight: widget.onClose == null ? null : 52,
        backgroundColor: widget.onClose == null
            ? null
            : Color.alphaBlend(
                Theme.of(context).colorScheme.primary.withValues(alpha: .12),
                Theme.of(context).colorScheme.surface),
        titleTextStyle: widget.onClose == null
            ? null
            : Theme.of(context).textTheme.titleSmall,
        title: Text(widget.forward != null
            ? 'Teruskan Email'
            : widget.replyTo == null
                ? (widget.onClose == null ? 'Tulis Email' : 'Pesan Baru')
                : 'Balas Email'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _busy ? null : _send,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.send, size: 18),
              label: const Text('Kirim'),
            ),
          ),
          if (widget.onClose != null)
            IconButton(
              key: const ValueKey('compose-close'),
              tooltip: 'Tutup',
              onPressed: () => widget.onClose!(false),
              icon: const Icon(Icons.close, size: 20),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                TextField(
                  controller: _to,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Kepada',
                    hintText: 'nama@contoh.com (pisahkan dengan koma)',
                    border: UnderlineInputBorder(),
                  ),
                ),
                TextField(
                  controller: _cc,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Cc',
                    border: UnderlineInputBorder(),
                  ),
                ),
                TextField(
                  controller: _subject,
                  decoration: const InputDecoration(
                    labelText: 'Subjek',
                    border: UnderlineInputBorder(),
                  ),
                ),
                if (_hasSignature)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _useSig,
                    onChanged: (v) => setState(() => _useSig = v),
                    secondary: const Icon(Icons.draw_outlined),
                    title: const Text('Sertakan tanda tangan'),
                    subtitle: Text(
                      _sig.name.isNotEmpty
                          ? _sig.name
                          : Brand.defFor(widget.client.username).companyName,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const SizedBox(height: 8),
                Expanded(
                  child: TextField(
                    controller: _body,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: const InputDecoration(
                      hintText: 'Tulis pesan...',
                      border: InputBorder.none,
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
