import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../jmap/jmap_client.dart';
import '../util/accounts_store.dart';
import '../util/brand.dart';
import '../util/look.dart';
import '../util/notifier.dart';
import '../widgets/email_tile.dart';
import 'compose_screen.dart';
import 'login_screen.dart';
import 'message_view.dart';
import 'search_screen.dart';
import 'signature_screen.dart';

class MailHomeScreen extends StatefulWidget {
  final JmapClient client;
  const MailHomeScreen({super.key, required this.client});

  @override
  State<MailHomeScreen> createState() => _MailHomeScreenState();
}

class _MailHomeScreenState extends State<MailHomeScreen> {
  List<JmapMailbox> _mailboxes = [];
  JmapMailbox? _selected;
  bool _starred = false; // the "Berbintang" view (all starred mail)
  List<EmailHeader> _emails = [];
  int _total = 0;
  bool _loadingList = false;
  bool _loadingMore = false;
  EmailDetail? _openDetail;
  bool _loadingDetail = false;
  Timer? _pollTimer;
  String? _newestSeenId;
  bool _mini = false; // wide screens: nav folded to icons
  bool _fabSmall = false;
  Widget? _composer; // wide screens: the floating compose window
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  JmapClient get client => widget.client;

  JmapMailbox? _byRole(String role) {
    for (final m in _mailboxes) {
      if (m.role == role) return m;
    }
    return null;
  }

  String get _viewId => _starred ? JmapClient.starredView : (_selected?.id ?? '');
  List<String> get _notInStarred =>
      [for (final r in ['trash', 'junk']) if (_byRole(r) != null) _byRole(r)!.id];
  String get _title => _starred ? 'Berbintang' : (_selected?.name ?? '');

  @override
  void initState() {
    super.initState();
    _bootstrap();
    _pollTimer = Timer.periodic(
        const Duration(seconds: 60), (_) => _checkNewMail());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkNewMail() async {
    final inbox = _byRole('inbox');
    if (inbox == null) return;
    try {
      final page = await client.queryEmails(inbox.id, limit: 10);
      final fresh = page.emails;
      if (fresh.isEmpty) return;
      final newestId = fresh.first.id;
      if (_newestSeenId == null) {
        _newestSeenId = newestId; // baseline on first check
        return;
      }
      if (newestId == _newestSeenId) return;
      final prevIdx = fresh.indexWhere((e) => e.id == _newestSeenId);
      final newOnes = prevIdx == -1 ? fresh : fresh.sublist(0, prevIdx);
      _newestSeenId = newestId;
      final unseen = newOnes.where((e) => !e.seen).toList();
      if (unseen.isEmpty) return;
      final first = unseen.first;
      Notifier.newMail(
        from: first.from.isNotEmpty ? first.from.first.display : 'Email baru',
        subject: first.subject,
        count: unseen.length,
      );
      // Refresh the unread badges quietly.
      try {
        final boxes = await client.getMailboxes();
        if (mounted) setState(() => _mailboxes = boxes);
      } catch (_) {}
    } on JmapException catch (e) {
      // A refused password must stop the polling at once: an open tab / phone
      // with an old password otherwise fails a login every minute, and the
      // mail server then blocks the whole network (429, user 2026-12-20).
      if (e.unauthorized) _passwordRefused();
    } catch (_) {
      // Network hiccups during polling are ignored.
    }
  }

  void _passwordRefused() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Password ${client.username} sudah berubah. '
            'Pemeriksaan email baru dihentikan; masuk ulang dengan password baru.'),
        duration: const Duration(days: 1),
        action: SnackBarAction(
          label: 'Masuk ulang',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => LoginScreen(adding: true, email: client.username))),
        ),
      ));
  }

  Future<void> _bootstrap() async {
    try {
      final boxes = await client.getMailboxes();
      if (!mounted) return;
      setState(() => _mailboxes = boxes);
      final inbox = _byRole('inbox') ?? (boxes.isNotEmpty ? boxes.first : null);
      if (inbox != null) await _selectMailbox(inbox);
    } on JmapException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _selectMailbox(JmapMailbox? m, {bool starred = false}) async {
    setState(() {
      _selected = starred ? _selected : m;
      _starred = starred;
      _emails = [];
      _total = 0;
      _openDetail = null;
      _loadingList = true;
    });
    try {
      final page = await client.queryEmails(_viewId, notIn: _notInStarred);
      if (!mounted) return;
      setState(() {
        _emails = page.emails;
        _total = page.total;
      });
    } on JmapException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _loadingList = false);
    }
  }

  Future<void> _loadMore() async {
    if (_viewId.isEmpty || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await client.queryEmails(_viewId,
          position: _emails.length, notIn: _notInStarred);
      if (!mounted) return;
      setState(() {
        _emails = [..._emails, ...page.emails];
        _total = page.total;
      });
    } on JmapException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _refresh() async {
    try {
      final boxes = await client.getMailboxes();
      if (mounted) setState(() => _mailboxes = boxes);
    } on JmapException catch (_) {}
    if (_starred) {
      await _selectMailbox(null, starred: true);
    } else if (_selected != null) {
      await _selectMailbox(_selected);
    }
  }

  Future<void> _openEmail(EmailHeader h, {required bool wide}) async {
    setState(() => _loadingDetail = true);
    try {
      final detail = await client.getEmail(h.id);
      if (!h.seen) {
        h.seen = true;
        client.setSeen(h.id, true).catchError((_) {});
      }
      detail.header.seen = true;
      if (!mounted) return;
      if (wide) {
        setState(() => _openDetail = detail);
      } else {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (ctx) => Scaffold(
            backgroundColor: MailLook.of(ctx).card,
            body: SafeArea(
                child: _buildMessageView(detail, inPane: false, routeContext: ctx)),
          ),
        ));
        if (mounted) setState(() {});
      }
    } on JmapException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  void _dropFromList(String id) {
    _emails.removeWhere((e) => e.id == id);
    _total = _total > 0 ? _total - 1 : 0;
    if (_openDetail?.header.id == id) _openDetail = null;
  }

  /// Moves an email (Trash / Archive) with an "Urungkan" (undo) on the snack bar.
  Future<void> _moveWithUndo(EmailHeader h, JmapMailbox target, String done) async {
    final before = Map<String, dynamic>.from(h.mailboxIds);
    try {
      await client.moveToMailbox(h.id, target.id);
      if (!mounted) return;
      setState(() => _dropFromList(h.id));
      _toast(done, undo: () async {
        try {
          await client.setMailboxIds(h.id, before);
          await _refresh();
        } on JmapException catch (e) {
          _toast(e.message);
        }
      });
    } on JmapException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _delete(EmailHeader h) async {
    final trash = _byRole('trash');
    final inTrash = trash != null && h.mailboxIds[trash.id] == true;
    if (trash != null && !inTrash) {
      return _moveWithUndo(h, trash, 'Percakapan dipindahkan ke Sampah.');
    }
    try {
      await client.destroyEmail(h.id);
      if (!mounted) return;
      setState(() => _dropFromList(h.id));
      _toast('Email dihapus permanen.');
    } on JmapException catch (e) {
      _toast(e.message);
    }
  }

  /// Archive is offered only when the server has an Archive folder and the
  /// email is not already there.
  VoidCallback? _archiveFor(EmailHeader h) {
    final a = _byRole('archive');
    if (a == null || h.mailboxIds[a.id] == true) return null;
    return () => _moveWithUndo(h, a, 'Percakapan diarsipkan.');
  }

  EmailHeader _listCopy(EmailHeader h) =>
      _emails.firstWhere((e) => e.id == h.id, orElse: () => h);

  Future<void> _toggleStar(EmailHeader h) async {
    final on = !h.flagged;
    setState(() {
      h.flagged = on;
      _listCopy(h).flagged = on;
      if (_openDetail?.header.id == h.id) _openDetail!.header.flagged = on;
      if (_starred && !on) _dropFromList(h.id);
    });
    try {
      await client.setFlagged(h.id, on);
    } on JmapException catch (e) {
      if (!mounted) return;
      setState(() {
        h.flagged = !on;
        _listCopy(h).flagged = !on;
      });
      _toast(e.message);
    }
  }

  Future<void> _toggleRead(EmailHeader h) async {
    final seen = !h.seen;
    setState(() => h.seen = seen);
    try {
      await client.setSeen(h.id, seen);
      if (mounted) setState(() => _openDetail = seen ? _openDetail : null);
    } on JmapException catch (e) {
      if (mounted) setState(() => h.seen = !seen);
      _toast(e.message);
    }
  }

  Future<void> _compose({EmailDetail? replyTo, EmailDetail? forward}) async {
    final sent = _byRole('sent');
    if (sent == null) {
      _toast('Folder Sent tidak ditemukan.');
      return;
    }
    final wide = MediaQuery.sizeOf(context).width >= 900;
    if (wide) {
      // Gmail on a computer: a window at the bottom right; the inbox stays usable.
      setState(() => _composer = ComposeScreen(
            key: UniqueKey(),
            client: client,
            sentMailboxId: sent.id,
            replyTo: replyTo,
            forward: forward,
            onClose: (ok) {
              setState(() => _composer = null);
              if (ok) _toast('Email terkirim ✓');
            },
          ));
      return;
    }
    final sentOk = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => ComposeScreen(
        client: client,
        sentMailboxId: sent.id,
        replyTo: replyTo,
        forward: forward,
      ),
    ));
    if (sentOk == true) _toast('Email terkirim ✓');
  }

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => SearchScreen(
        client: client,
        sentMailboxId: _byRole('sent')?.id,
        trashMailboxId: _byRole('trash')?.id,
      ),
    ));
  }

  void _toast(String msg, {VoidCallback? undo}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        width: MediaQuery.sizeOf(context).width >= 900 ? 420 : null,
        action: undo == null ? null : SnackBarAction(label: 'Urungkan', onPressed: undo),
      ));
  }

  // ---------- Accounts (Gmail-style switcher) ----------

  Future<void> _switchToAccount(SavedAccount a, int index) async {
    _toast('Beralih ke ${a.email}...');
    final newClient = JmapClient(
        server: a.server, username: a.email, password: a.password, refreshToken: a.refreshToken)
      ..onTokens = (c) => AccountsStore.updateToken(c.server, c.username, c.refreshToken);
    try {
      await newClient.connect();
      await AccountsStore.setActive(index);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => MailHomeScreen(client: newClient)),
        (_) => false,
      );
    } on JmapException catch (e) {
      if (!mounted) return;
      // usually a password changed elsewhere: let the user type the new one
      // (same e-mail = the saved account is replaced, see AccountsStore.upsert)
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(e.unauthorized
              ? 'Password ${a.email} sudah berubah. Tekan Masuk ulang dan '
                  'masukkan password baru.'
              : 'Gagal masuk ${a.email}: ${e.message}'),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Masuk ulang',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => LoginScreen(adding: true, email: a.email))),
          ),
        ));
    }
  }

  Future<void> _signOutActive() async {
    final remaining = await AccountsStore.removeActive();
    if (!mounted) return;
    if (remaining.isEmpty) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
    } else {
      await _switchToAccount(remaining.first, 0);
    }
  }

  Future<void> _showAccountSheet() async {
    final accounts = await AccountsStore.list();
    final activeIdx = await AccountsStore.activeIndex();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      // many saved accounts made the sheet taller than the screen and cut off
      // "Tambah akun" / "Keluar": let it grow to 85 % and scroll
      isScrollControlled: true,
      constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
         child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < accounts.length; i++)
              ListTile(
                leading: SenderAvatar(name: accounts[i].email),
                title: Text(accounts[i].email,
                    overflow: TextOverflow.ellipsis),
                subtitle: Text(accounts[i].server,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall),
                trailing: i == activeIdx
                    ? Icon(Icons.check_circle,
                        color: Theme.of(context).colorScheme.primary)
                    : null,
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  if (i != activeIdx) _switchToAccount(accounts[i], i);
                },
              ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(children: [
                const Icon(Icons.palette_outlined),
                const SizedBox(width: 16),
                Expanded(child: _ThemeChoice()),
              ]),
            ),
            ListTile(
              leading: const Icon(Icons.draw_outlined),
              title: const Text('Tanda tangan email'),
              subtitle: Text(client.username,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) =>
                        SignatureScreen(email: client.username)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.person_add_alt),
              title: const Text('Tambah akun'),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const LoginScreen(adding: true)));
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: Text('Keluar dari ${client.username}'),
              onTap: () {
                Navigator.of(sheetCtx).pop();
                _signOutActive();
              },
            ),
          ],
         ),
        ),
      ),
    );
  }

  // ---------- UI ----------

  IconData _mailboxIcon(JmapMailbox m) => switch (m.role) {
        'inbox' => Icons.inbox_outlined,
        'drafts' => Icons.insert_drive_file_outlined,
        'sent' => Icons.send_outlined,
        'junk' => Icons.report_gmailerrorred,
        'trash' => Icons.delete_outline,
        'archive' => Icons.archive_outlined,
        _ => Icons.label_outline,
      };

  IconData _mailboxIconOn(JmapMailbox m) => switch (m.role) {
        'inbox' => Icons.inbox,
        'drafts' => Icons.insert_drive_file,
        'sent' => Icons.send,
        'junk' => Icons.report,
        'trash' => Icons.delete,
        'archive' => Icons.archive,
        _ => Icons.label,
      };

  Widget _brandMark({double size = 34}) {
    final logo = Brand.logoAsset;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * .28),
      child: Container(
        width: size,
        height: size,
        color: logo != null ? Colors.white : Theme.of(context).colorScheme.primary,
        alignment: Alignment.center,
        child: logo != null
            ? Image.asset(logo, width: size, height: size, fit: BoxFit.contain)
            : Icon(Brand.icon, color: Colors.white, size: size * .62),
      ),
    );
  }

  Widget _meAvatar() => InkWell(
        key: const ValueKey('me-avatar'),
        customBorder: const CircleBorder(),
        onTap: _showAccountSheet,
        child: SenderAvatar(name: client.username, size: 32),
      );

  Widget _themeButton() {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      key: const ValueKey('theme-toggle'),
      tooltip: dark ? 'Mode terang' : 'Mode gelap',
      onPressed: () => ThemeController.toggle(context),
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
    );
  }

  Widget _searchPill({required bool narrow}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: MailLook.of(context).searchFill,
      shape: const StadiumBorder(),
      child: InkWell(
        key: const ValueKey('search-pill'),
        customBorder: const StadiumBorder(),
        onTap: _openSearch,
        child: SizedBox(
          height: 48,
          child: Row(children: [
            if (narrow)
              IconButton(
                tooltip: 'Menu',
                onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                icon: const Icon(Icons.menu),
              )
            else
              const SizedBox(width: 14),
            Icon(Icons.search, color: cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Text('Cari email',
                  style: TextStyle(fontSize: 16, color: cs.onSurfaceVariant)),
            ),
            if (narrow) ...[
              Padding(padding: const EdgeInsets.only(right: 8), child: _meAvatar()),
            ] else
              const SizedBox(width: 12),
          ]),
        ),
      ),
    );
  }

  Widget _navItem({
    required IconData icon,
    required IconData iconOn,
    required String label,
    required bool on,
    required VoidCallback onTap,
    int count = 0,
    Key? key,
  }) {
    final cs = Theme.of(context).colorScheme;
    final fg = on ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    final item = Material(
      color: on ? cs.secondaryContainer : Colors.transparent,
      borderRadius: _mini
          ? BorderRadius.circular(17)
          : const BorderRadius.horizontal(right: Radius.circular(17)),
      child: InkWell(
        key: key,
        borderRadius: _mini
            ? BorderRadius.circular(17)
            : const BorderRadius.horizontal(right: Radius.circular(17)),
        onTap: onTap,
        child: SizedBox(
          height: 34,
          child: _mini
              ? Icon(on ? iconOn : icon, size: 20, color: fg)
              : Row(children: [
                  const SizedBox(width: 22),
                  Icon(on ? iconOn : icon, size: 20, color: fg),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Text(label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: fg,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
                  ),
                  if (count > 0)
                    Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: Text('$count',
                          style: TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w700, color: fg)),
                    ),
                ]),
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(right: _mini ? 0 : 8, left: _mini ? 8 : 0),
      child: _mini ? Tooltip(message: label, child: item) : item,
    );
  }

  List<Widget> _navEntries({required bool inDrawer}) {
    void go(VoidCallback f) {
      if (inDrawer) Navigator.of(context).pop();
      f();
    }

    final out = <Widget>[];
    for (final m in _mailboxes) {
      out.add(_navItem(
        key: ValueKey('nav-${m.role ?? m.id}'),
        icon: _mailboxIcon(m),
        iconOn: _mailboxIconOn(m),
        label: m.name,
        on: !_starred && _selected?.id == m.id,
        count: (m.role == 'trash' || m.role == 'sent') ? 0 : m.unreadEmails,
        onTap: () => go(() => _selectMailbox(m)),
      ));
      if (m.role == 'inbox') {
        out.add(_navItem(
          key: const ValueKey('nav-starred'),
          icon: Icons.star_outline_rounded,
          iconOn: Icons.star_rounded,
          label: 'Berbintang',
          on: _starred,
          onTap: () => go(() => _selectMailbox(null, starred: true)),
        ));
      }
    }
    return out;
  }

  Widget _composeButton() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(8, 4, _mini ? 8 : 0, 14),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Material(
          color: cs.primaryContainer,
          elevation: 1,
          shadowColor: Colors.black26,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: const ValueKey('compose-button'),
            borderRadius: BorderRadius.circular(16),
            onTap: () => _compose(),
            child: SizedBox(
              height: 56,
              width: _mini ? 56 : null,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: _mini ? 0 : 20),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.edit_outlined, color: cs.onPrimaryContainer),
                    if (!_mini) ...[
                      const SizedBox(width: 12),
                      Text('Tulis',
                          style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: cs.onPrimaryContainer)),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(_starred ? Icons.star_outline_rounded : Icons.inbox_outlined,
            size: 56, color: MailLook.of(context).line),
        const SizedBox(height: 10),
        Text(_starred ? 'Belum ada email berbintang.' : 'Tidak ada email di folder ini.',
            style: TextStyle(color: cs.onSurfaceVariant)),
      ]),
    );
  }

  Widget _moreButton() => Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: _loadingMore
              ? const CircularProgressIndicator()
              : TextButton(
                  onPressed: _loadMore,
                  child: Text('Muat lagi (${_emails.length} dari $_total)')),
        ),
      );

  Widget _wideList() {
    if (_loadingList) return const Center(child: CircularProgressIndicator());
    if (_emails.isEmpty) return _empty();
    final hasMore = _emails.length < _total;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        itemCount: _emails.length + (hasMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= _emails.length) return _moreButton();
          final e = _emails[i];
          return EmailRow(
            key: ValueKey(e.id),
            email: e,
            onTap: () => _openEmail(e, wide: true),
            onStar: () => _toggleStar(e),
            onDelete: () => _delete(e),
            onToggleRead: () => _toggleRead(e),
            onArchive: _archiveFor(e),
          );
        },
      ),
    );
  }

  Widget _narrowList() {
    if (_loadingList) return const Center(child: CircularProgressIndicator());
    if (_emails.isEmpty) return _empty();
    final hasMore = _emails.length < _total;
    return NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        final small = n.direction == ScrollDirection.reverse
            ? true
            : n.direction == ScrollDirection.forward
                ? false
                : _fabSmall;
        if (small != _fabSmall) setState(() => _fabSmall = small);
        return false;
      },
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView.builder(
          padding: const EdgeInsets.only(bottom: 96),
          itemCount: _emails.length + (hasMore ? 1 : 0) + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(_title,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              );
            }
            final k = i - 1;
            if (k >= _emails.length) return _moreButton();
            final e = _emails[k];
            return EmailTile(
              key: ValueKey(e.id),
              email: e,
              onTap: () => _openEmail(e, wide: false),
              onStar: () => _toggleStar(e),
            );
          },
        ),
      ),
    );
  }

  String _folderOf(EmailHeader h) {
    for (final m in _mailboxes) {
      if (h.mailboxIds[m.id] == true) return m.name;
    }
    return _title;
  }

  Widget _buildMessageView(EmailDetail d,
      {required bool inPane, BuildContext? routeContext}) {
    void back() => inPane
        ? setState(() => _openDetail = null)
        : Navigator.of(routeContext ?? context).pop();
    void then(VoidCallback f) {
      f();
      if (!inPane) back();
    }

    final archive = _archiveFor(d.header);
    return StatefulBuilder(
      builder: (ctx, setLocal) => MessageView(
        detail: d,
        client: client,
        folderName: _folderOf(d.header),
        onBack: back,
        onDelete: () => then(() => _delete(_listCopy(d.header))),
        onMarkUnread: () => then(() {
          final h = _listCopy(d.header);
          if (h.seen) _toggleRead(h);
          if (inPane) setState(() => _openDetail = null);
        }),
        onArchive: archive == null ? null : () => then(archive),
        onStar: () async {
          await _toggleStar(d.header);
          setLocal(() {});
        },
        onReply: () => _compose(replyTo: d),
        onForward: () => _compose(forward: d),
      ),
    );
  }

  Widget _wideTopBar() {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 64,
      child: Row(children: [
        const SizedBox(width: 12),
        IconButton(
          key: const ValueKey('nav-fold'),
          tooltip: 'Menu utama',
          onPressed: () => setState(() => _mini = !_mini),
          icon: const Icon(Icons.menu),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 206,
          child: Row(children: [
            _brandMark(),
            const SizedBox(width: 10),
            Flexible(
              child: Text(Brand.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
            ),
          ]),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: _searchPill(narrow: false),
            ),
          ),
        ),
        const SizedBox(width: 12),
        if (_loadingDetail)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: SizedBox(
                width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        _themeButton(),
        IconButton(
            key: const ValueKey('refresh'),
            tooltip: 'Muat ulang',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh)),
        const SizedBox(width: 6),
        _meAvatar(),
        const SizedBox(width: 18),
      ]),
    );
  }

  Widget _wideCard() {
    final look = MailLook.of(context);
    final cs = Theme.of(context).colorScheme;
    final shown = _emails.length;
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 0, 16, 16),
      decoration: BoxDecoration(color: look.card, borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: _openDetail != null
          ? _buildMessageView(_openDetail!, inPane: true)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 52,
                  child: Row(children: [
                    const SizedBox(width: 12),
                    IconButton(
                        tooltip: 'Muat ulang',
                        onPressed: _refresh,
                        icon: const Icon(Icons.refresh),
                        color: cs.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Text(_title,
                        style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurface)),
                    const Spacer(),
                    if (_total > 0)
                      Text('1–$shown dari $_total',
                          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
                    const SizedBox(width: 18),
                  ]),
                ),
                Divider(height: 1, color: look.line),
                Expanded(child: _wideList()),
              ],
            ),
    );
  }

  Widget _drawer() {
    final cs = Theme.of(context).colorScheme;
    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(top: 8, bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 16, 16),
              child: Row(children: [
                _brandMark(size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(Brand.name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 19, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                ),
              ]),
            ),
            ..._navEntries(inDrawer: true),
            const Divider(height: 24),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 16, 8),
              child: Text('Tampilan',
                  style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _ThemeChoice(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 900;
      if (!wide) {
        final cs = Theme.of(context).colorScheme;
        return Scaffold(
          key: _scaffoldKey,
          drawer: _drawer(),
          floatingActionButton: FloatingActionButton.extended(
            key: const ValueKey('compose-fab'),
            onPressed: () => _compose(),
            isExtended: !_fabSmall,
            backgroundColor: cs.primaryContainer,
            foregroundColor: cs.onPrimaryContainer,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Tulis', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: _searchPill(narrow: true),
                ),
                if (_loadingDetail) const LinearProgressIndicator(minHeight: 2),
                Expanded(child: _narrowList()),
              ],
            ),
          ),
        );
      }
      return Scaffold(
        key: _scaffoldKey,
        body: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _wideTopBar(),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: _mini ? 76 : 256,
                        child: ListView(
                          padding: const EdgeInsets.only(bottom: 16),
                          children: [_composeButton(), ..._navEntries(inDrawer: false)],
                        ),
                      ),
                      Expanded(child: _wideCard()),
                    ],
                  ),
                ),
              ],
            ),
            if (_composer != null)
              Positioned(
                right: 24,
                bottom: 0,
                width: 540,
                height: (constraints.maxHeight - 90).clamp(320.0, 580.0),
                child: Material(
                  key: const ValueKey('compose-window'),
                  elevation: 12,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
                  clipBehavior: Clip.antiAlias,
                  child: _composer,
                ),
              ),
          ],
        ),
      );
    });
  }
}

/// Terang / Gelap / Ikuti sistem (remembered on the device).
class _ThemeChoice extends StatelessWidget {
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: ThemeController.mode,
        builder: (context, mode, _) => SegmentedButton<ThemeMode>(
          key: const ValueKey('theme-choice'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(
                value: ThemeMode.light,
                label: Text('Terang')),
            ButtonSegment(
                value: ThemeMode.dark,
                label: Text('Gelap')),
            ButtonSegment(
                value: ThemeMode.system,
                label: Text('Sistem')),
          ],
          selected: {mode},
          onSelectionChanged: (s) => ThemeController.set(s.first),
        ),
      );
}
