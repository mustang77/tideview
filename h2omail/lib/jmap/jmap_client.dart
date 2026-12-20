import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// Thrown for any JMAP/network problem; [message] is safe to show in the UI.
class JmapException implements Exception {
  final String message;
  /// The server said 401: the e-mail / password pair was refused.
  final bool unauthorized;
  JmapException(this.message, {this.unauthorized = false});
  @override
  String toString() => message;
}

/// The account has two-factor authentication: ask for the 6-digit code.
class MfaRequired implements Exception {}

const _kCore = 'urn:ietf:params:jmap:core';
const _kMail = 'urn:ietf:params:jmap:mail';
const _kSubmission = 'urn:ietf:params:jmap:submission';

class JmapMailbox {
  final String id;
  final String serverName;

  /// Standard folders show their Indonesian name whatever the server calls
  /// them (Stalwart: "Inbox", "Deleted Items", "Junk Mail"...).
  String get name => switch (role) {
        'inbox' => 'Kotak Masuk',
        'drafts' => 'Draf',
        'sent' => 'Terkirim',
        'archive' => 'Arsip',
        'junk' => 'Spam',
        'trash' => 'Sampah',
        _ => serverName,
      };
  final String? parentId;
  final String? role;
  final int totalEmails;
  final int unreadEmails;
  final int sortOrder;

  JmapMailbox.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        serverName = (j['name'] ?? '') as String,
        parentId = j['parentId'] as String?,
        role = j['role'] as String?,
        totalEmails = (j['totalEmails'] ?? 0) as int,
        unreadEmails = (j['unreadEmails'] ?? 0) as int,
        sortOrder = (j['sortOrder'] ?? 0) as int;
}

class EmailAddress {
  final String? name;
  final String? email;
  const EmailAddress({this.name, this.email});

  factory EmailAddress.fromJson(Map<String, dynamic> j) =>
      EmailAddress(name: j['name'] as String?, email: j['email'] as String?);

  String get display =>
      (name != null && name!.trim().isNotEmpty) ? name! : (email ?? '?');
  String get full => (name != null && name!.trim().isNotEmpty)
      ? '$name <${email ?? ''}>'
      : (email ?? '?');
}

List<EmailAddress> _addresses(dynamic v) => (v is List)
    ? v
        .whereType<Map<String, dynamic>>()
        .map(EmailAddress.fromJson)
        .toList(growable: false)
    : const [];

class EmailHeader {
  final String id;
  final String? threadId;
  final List<EmailAddress> from;
  final String subject;
  final String preview;
  final DateTime? receivedAt;
  Map<String, dynamic> keywords;
  final Map<String, dynamic> mailboxIds;
  final bool hasAttachment;

  EmailHeader.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        threadId = j['threadId'] as String?,
        from = _addresses(j['from']),
        subject = (j['subject'] ?? '(tanpa subjek)') as String,
        preview = (j['preview'] ?? '') as String,
        receivedAt = j['receivedAt'] != null
            ? DateTime.tryParse(j['receivedAt'] as String)?.toLocal()
            : null,
        keywords = Map<String, dynamic>.from(j['keywords'] ?? const {}),
        mailboxIds = Map<String, dynamic>.from(j['mailboxIds'] ?? const {}),
        hasAttachment = (j['hasAttachment'] ?? false) as bool;

  bool get flagged => keywords[r'$flagged'] == true;
  set flagged(bool v) {
    if (v) {
      keywords[r'$flagged'] = true;
    } else {
      keywords.remove(r'$flagged');
    }
  }

  bool get seen => keywords[r'$seen'] == true;
  set seen(bool v) {
    if (v) {
      keywords[r'$seen'] = true;
    } else {
      keywords.remove(r'$seen');
    }
  }
}

class EmailAttachment {
  final String? blobId;
  final String name;
  final String type;
  final int size;

  EmailAttachment.fromJson(Map<String, dynamic> j)
      : blobId = j['blobId'] as String?,
        name = (j['name'] ?? 'attachment') as String,
        type = (j['type'] ?? 'application/octet-stream') as String,
        size = (j['size'] ?? 0) as int;
}

class EmailDetail {
  final EmailHeader header;
  final List<EmailAddress> to;
  final List<EmailAddress> cc;
  final String? html;
  final String? text;
  final List<EmailAttachment> attachments;

  EmailDetail({
    required this.header,
    required this.to,
    required this.cc,
    required this.html,
    required this.text,
    required this.attachments,
  });
}

class EmailPage {
  final List<EmailHeader> emails;
  final int total;
  final int position;
  EmailPage({required this.emails, required this.total, required this.position});
}

/// Minimal JMAP client for Stalwart (Basic auth over HTTPS).
class JmapClient {
  final String server; // e.g. mail.h2olaundry.com
  final String username; // full email address
  final String password;

  late String _apiUrl;
  late String _downloadTemplate;
  late String _uploadTemplate;
  late String accountId;
  String? identityId;

  /// Token login (2026-12-20, 2FA): set after [signIn] or from a saved
  /// refresh token; then requests carry a `Bearer` token instead of the password.
  String? refreshToken;
  String? _accessToken;
  DateTime? _tokenExpiry;
  Future<void>? _refreshing;

  /// Called when the server hands out a new refresh token (save it).
  void Function(JmapClient client)? onTokens;

  static const oauthClientId = 'webmail';
  static const _scope = 'openid offline_access urn:ietf:params:oauth:scope:mail';
  static String get _redirectUri => kIsWeb ? '${Uri.base.origin}/' : 'stalwart://auth';

  JmapClient({
    required this.server,
    required this.username,
    required this.password,
    this.refreshToken,
  });

  bool get usesToken => refreshToken != null || _accessToken != null;

  Map<String, String> get _headers => {
        'Authorization': _accessToken != null
            ? 'Bearer $_accessToken'
            : 'Basic ${base64Encode(utf8.encode('$username:$password'))}',
        'Content-Type': 'application/json',
      };

  static String _random(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// Signs in the way the server's own sign-in page does (POST /api/auth),
  /// which is where two-factor authentication happens, then swaps the
  /// one-time code for tokens (PKCE). Throws [MfaRequired] when the account
  /// has 2FA and no [otp] was given. Returns false on a server without this
  /// sign-in (older Stalwart): the client then keeps sending the password.
  Future<bool> signIn({String? otp}) async {
    final verifier = _random(64);
    final challenge =
        base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
    final http.Response res;
    try {
      res = await http.post(Uri.parse('https://$server/api/auth'),
          headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: jsonEncode({
            'type': 'authCode',
            'accountName': username,
            'accountSecret': password,
            'clientId': oauthClientId,
            'redirectUri': _redirectUri,
            'scope': _scope,
            'state': _random(16),
            'codeChallenge': challenge,
            'codeChallengeMethod': 'S256',
            if (otp != null && otp.isNotEmpty) 'mfaToken': otp,
          }));
    } catch (e) {
      // unreachable sign-in: the old check below gives the clearer answer
      return false;
    }
    if (res.statusCode == 429) {
      throw JmapException('Terlalu banyak percobaan masuk dari jaringan ini. '
          'Tunggu beberapa menit, lalu coba lagi.');
    }
    if (res.statusCode != 200) return false;
    Map<String, dynamic> j;
    try {
      j = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      return false;
    }
    switch (j['type']) {
      case 'mfaRequired':
        throw MfaRequired();
      case 'failure':
        if (otp != null && otp.isNotEmpty) {
          throw JmapException('Kode 2FA salah atau sudah kedaluwarsa. Masukkan kode yang baru.');
        }
        // without a code, let the old password check give the verdict: a
        // refusal here can also mean the server does not accept this app's
        // token sign-in, and then the password alone must still work
        return false;
      case 'authenticated':
        break;
      default:
        return false;
    }
    final code = j['client_code'];
    if (code is! String) return false;
    final http.Response t;
    try {
      t = await http.post(Uri.parse('https://$server/auth/token'), body: {
        'grant_type': 'authorization_code',
        'code': code,
        'client_id': oauthClientId,
        'redirect_uri': _redirectUri,
        'code_verifier': verifier,
      });
    } catch (e) {
      throw JmapException('Koneksi ke server terputus. ($e)');
    }
    if (t.statusCode != 200) {
      // without 2FA the password still works the old way
      if (otp == null || otp.isEmpty) return false;
      throw JmapException('Server menolak login token (${t.statusCode}). Hubungi admin.');
    }
    _takeTokens(jsonDecode(t.body) as Map<String, dynamic>);
    return true;
  }

  void _takeTokens(Map<String, dynamic> j) {
    _accessToken = j['access_token'] as String?;
    refreshToken = (j['refresh_token'] as String?) ?? refreshToken;
    final secs = (j['expires_in'] as num?)?.toInt() ?? 3600;
    _tokenExpiry = DateTime.now().add(Duration(seconds: secs));
    onTokens?.call(this);
  }

  /// Keeps the access token fresh (one refresh at a time).
  Future<void> _freshToken({bool force = false}) async {
    if (refreshToken == null) return;
    if (!force &&
        _accessToken != null &&
        _tokenExpiry != null &&
        DateTime.now().isBefore(_tokenExpiry!.subtract(const Duration(seconds: 60)))) {
      return;
    }
    _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
    await _refreshing;
  }

  Future<void> _refresh() async {
    final http.Response t;
    try {
      t = await http.post(Uri.parse('https://$server/auth/token'), body: {
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken!,
        'client_id': oauthClientId,
      });
    } catch (e) {
      throw JmapException('Koneksi ke server terputus. ($e)');
    }
    if (t.statusCode != 200) {
      _accessToken = null;
      throw JmapException('Sesi login sudah habis. Masuk ulang.', unauthorized: true);
    }
    _takeTokens(jsonDecode(t.body) as Map<String, dynamic>);
  }

  /// Fetches the JMAP session and the sending identity. Must be called first.
  Future<void> connect() async {
    await _freshToken();
    final http.Response res;
    try {
      res = await http.get(Uri.parse('https://$server/.well-known/jmap'),
          headers: _headers);
    } catch (e) {
      // the browser hides the reason; on 2026-12-20 it was the mail server
      // blocking this network after too many logins
      throw JmapException('Server mail ($server) tidak bisa dihubungi dari jaringan ini. '
          'Bisa jadi jaringan ini sedang diblokir sementara karena terlalu banyak percobaan login. '
          'Coba lagi nanti atau pakai jaringan lain (data seluler).');
    }
    if (res.statusCode == 401) {
      throw JmapException('Login gagal: email atau password salah.',
          unauthorized: true);
    }
    if (res.statusCode == 429) {
      // Stalwart's limit on login attempts / requests from one address
      throw JmapException('Terlalu banyak percobaan masuk dari jaringan ini. '
          'Tunggu beberapa menit, lalu coba lagi.');
    }
    if (res.statusCode != 200) {
      throw JmapException('Server menjawab ${res.statusCode}. Coba lagi.');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    _apiUrl = j['apiUrl'] as String;
    _downloadTemplate = j['downloadUrl'] as String;
    _uploadTemplate = (j['uploadUrl'] ?? '') as String;
    final primary = j['primaryAccounts'] as Map<String, dynamic>? ?? const {};
    accountId = (primary[_kMail] ??
        (j['accounts'] as Map<String, dynamic>).keys.first) as String;

    try {
      final resp = await call([
        ['Identity/get', {'accountId': accountId}, 'i'],
      ]);
      final list = (resp[0][1]['list'] as List?) ?? const [];
      if (list.isNotEmpty) {
        final match = list.cast<Map<String, dynamic>>().where(
            (i) => (i['email'] as String?)?.toLowerCase() ==
                username.toLowerCase());
        identityId =
            (match.isNotEmpty ? match.first : list.first)['id'] as String?;
      }
    } catch (_) {
      identityId = null; // sending disabled, reading still works
    }
  }

  Future<List<dynamic>> call(List<List<dynamic>> methodCalls, {bool retried = false}) async {
    await _freshToken();
    final http.Response res;
    try {
      res = await http.post(Uri.parse(_apiUrl),
          headers: _headers,
          body: jsonEncode({
            'using': [_kCore, _kMail, _kSubmission],
            'methodCalls': methodCalls,
          }));
    } catch (e) {
      throw JmapException('Koneksi ke server terputus. ($e)');
    }
    if (res.statusCode == 401 && refreshToken != null && !retried) {
      await _freshToken(force: true); // token ran out early: one fresh try
      return call(methodCalls, retried: true);
    }
    if (res.statusCode == 401) {
      throw JmapException(
          usesToken
              ? 'Sesi login sudah habis. Masuk ulang.'
              : 'Password akun ini sudah berubah. Masuk ulang dengan password baru.',
          unauthorized: true);
    }
    if (res.statusCode == 429) {
      throw JmapException('Server sedang membatasi permintaan. Tunggu sebentar, lalu coba lagi.');
    }
    if (res.statusCode != 200) {
      throw JmapException('JMAP error ${res.statusCode}.');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final responses = j['methodResponses'] as List;
    for (final r in responses) {
      if (r[0] == 'error') {
        throw JmapException('JMAP: ${r[1]['type'] ?? 'unknown error'}');
      }
    }
    return responses;
  }

  Future<List<JmapMailbox>> getMailboxes() async {
    final resp = await call([
      ['Mailbox/get', {'accountId': accountId, 'ids': null}, 'm'],
    ]);
    final list = (resp[0][1]['list'] as List).cast<Map<String, dynamic>>();
    final boxes = list.map(JmapMailbox.fromJson).toList();
    const roleOrder = [
      'inbox', 'drafts', 'sent', 'archive', 'junk', 'trash'
    ];
    boxes.sort((a, b) {
      final ra = a.role != null ? roleOrder.indexOf(a.role!) : -1;
      final rb = b.role != null ? roleOrder.indexOf(b.role!) : -1;
      final ka = ra >= 0 ? ra : 100 + a.sortOrder;
      final kb = rb >= 0 ? rb : 100 + b.sortOrder;
      final c = ka.compareTo(kb);
      return c != 0 ? c : a.name.compareTo(b.name);
    });
    return boxes;
  }

  static const _listProperties = [
    'id', 'threadId', 'mailboxIds', 'keywords', 'hasAttachment',
    'from', 'subject', 'receivedAt', 'preview',
  ];

  /// [mailboxId] may be [starredView]: every starred email in any folder but Trash / Spam.
  static const starredView = '*starred';

  Future<EmailPage> queryEmails(String mailboxId,
      {int position = 0, int limit = 50, List<String> notIn = const []}) async {
    final filter = mailboxId == starredView
        ? {
            'hasKeyword': r'$flagged',
            if (notIn.isNotEmpty) 'inMailboxOtherThan': notIn,
          }
        : {'inMailbox': mailboxId};
    final resp = await call([
      [
        'Email/query',
        {
          'accountId': accountId,
          'filter': filter,
          'sort': [
            {'property': 'receivedAt', 'isAscending': false}
          ],
          'position': position,
          'limit': limit,
          'calculateTotal': true,
        },
        'q'
      ],
      [
        'Email/get',
        {
          'accountId': accountId,
          '#ids': {'resultOf': 'q', 'name': 'Email/query', 'path': '/ids'},
          'properties': _listProperties,
        },
        'g'
      ],
    ]);
    final total = (resp[0][1]['total'] ?? 0) as int;
    final list = (resp[1][1]['list'] as List).cast<Map<String, dynamic>>();
    final emails = list.map(EmailHeader.fromJson).toList();
    emails.sort((a, b) {
      final da = a.receivedAt, db = b.receivedAt;
      if (da == null || db == null) return 0;
      return db.compareTo(da);
    });
    return EmailPage(emails: emails, total: total, position: position);
  }

  Future<List<EmailHeader>> searchEmails(String text, {int limit = 50}) async {
    final resp = await call([
      [
        'Email/query',
        {
          'accountId': accountId,
          'filter': {'text': text},
          'sort': [
            {'property': 'receivedAt', 'isAscending': false}
          ],
          'limit': limit,
        },
        'q'
      ],
      [
        'Email/get',
        {
          'accountId': accountId,
          '#ids': {'resultOf': 'q', 'name': 'Email/query', 'path': '/ids'},
          'properties': _listProperties,
        },
        'g'
      ],
    ]);
    final list = (resp[1][1]['list'] as List).cast<Map<String, dynamic>>();
    final emails = list.map(EmailHeader.fromJson).toList();
    emails.sort((a, b) {
      final da = a.receivedAt, db = b.receivedAt;
      if (da == null || db == null) return 0;
      return db.compareTo(da);
    });
    return emails;
  }

  Future<EmailDetail> getEmail(String id) async {
    final resp = await call([
      [
        'Email/get',
        {
          'accountId': accountId,
          'ids': [id],
          'properties': [
            ..._listProperties,
            'to', 'cc', 'replyTo', 'htmlBody', 'textBody', 'bodyValues',
            'attachments',
          ],
          'fetchAllBodyValues': true,
          'maxBodyValueBytes': 1048576,
        },
        'd'
      ],
    ]);
    final list = (resp[0][1]['list'] as List).cast<Map<String, dynamic>>();
    if (list.isEmpty) throw JmapException('Email tidak ditemukan.');
    final j = list.first;
    final bodyValues =
        Map<String, dynamic>.from(j['bodyValues'] ?? const {});

    String? collect(dynamic parts) {
      if (parts is! List || parts.isEmpty) return null;
      final buf = StringBuffer();
      for (final p in parts.cast<Map<String, dynamic>>()) {
        final v = bodyValues[p['partId']];
        if (v is Map<String, dynamic>) buf.write(v['value'] ?? '');
      }
      final s = buf.toString();
      return s.trim().isEmpty ? null : s;
    }

    return EmailDetail(
      header: EmailHeader.fromJson(j),
      to: _addresses(j['to']),
      cc: _addresses(j['cc']),
      html: collect(j['htmlBody']),
      text: collect(j['textBody']),
      attachments: ((j['attachments'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .map(EmailAttachment.fromJson)
          .toList(),
    );
  }

  Future<void> setSeen(String id, bool seen) async {
    await call([
      [
        'Email/set',
        {
          'accountId': accountId,
          'update': {
            id: {r'keywords/$seen': seen ? true : null}
          },
        },
        's'
      ],
    ]);
  }

  Future<void> setFlagged(String id, bool flagged) async {
    await call([
      [
        'Email/set',
        {
          'accountId': accountId,
          'update': {
            id: {r'keywords/$flagged': flagged ? true : null}
          },
        },
        'f'
      ],
    ]);
  }

  /// Puts an email back in exactly these mailboxes (undo of a move).
  Future<void> setMailboxIds(String id, Map<String, dynamic> mailboxIds) async {
    await call([
      [
        'Email/set',
        {
          'accountId': accountId,
          'update': {
            id: {'mailboxIds': mailboxIds}
          },
        },
        'mb'
      ],
    ]);
  }

  Future<void> moveToMailbox(String id, String targetMailboxId) async {
    await call([
      [
        'Email/set',
        {
          'accountId': accountId,
          'update': {
            id: {
              'mailboxIds': {targetMailboxId: true}
            }
          },
        },
        'mv'
      ],
    ]);
  }

  Future<void> destroyEmail(String id) async {
    await call([
      [
        'Email/set',
        {
          'accountId': accountId,
          'destroy': [id],
        },
        'del'
      ],
    ]);
  }

  /// Uploads [bytes] as a blob and returns its blobId (for inline images).
  Future<String> uploadBlob(List<int> bytes, String type) async {
    if (_uploadTemplate.isEmpty) {
      throw JmapException('Server tidak mengizinkan upload.');
    }
    final url = _uploadTemplate.replaceAll(
        '{accountId}', Uri.encodeComponent(accountId));
    await _freshToken();
    final http.Response res;
    try {
      res = await http.post(Uri.parse(url),
          headers: {
            'Authorization': _headers['Authorization']!,
            'Content-Type': type,
          },
          body: bytes);
    } catch (e) {
      throw JmapException('Gagal upload logo. ($e)');
    }
    if (res.statusCode != 200) {
      throw JmapException('Upload logo gagal (${res.statusCode}).');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final id = j['blobId'] as String?;
    if (id == null) throw JmapException('Upload logo: blobId kosong.');
    return id;
  }

  /// Creates the message in [sentMailboxId] and submits it for delivery.
  ///
  /// When [htmlBody] is supplied the message is multipart/alternative
  /// (text + HTML). If [inlineLogoBlobId] is also set, an inline image is
  /// wrapped in via multipart/related and referenced from the HTML as
  /// `cid:<inlineLogoCid>`.
  Future<void> sendEmail({
    required String sentMailboxId,
    required List<String> to,
    List<String> cc = const [],
    required String subject,
    required String textBody,
    String? fromName,
    String? htmlBody,
    String? inlineLogoBlobId,
    String? inlineLogoCid,
    String inlineLogoType = 'image/png',
  }) async {
    if (identityId == null) {
      throw JmapException(
          'Akun ini tidak punya identitas pengirim (Identity). Hubungi admin.');
    }

    final Map<String, dynamic> bodyStructure;
    final Map<String, dynamic> bodyValues;
    if (htmlBody == null) {
      bodyStructure = {'type': 'text/plain', 'partId': 'text'};
      bodyValues = {
        'text': {'value': textBody}
      };
    } else {
      final alternative = {
        'type': 'multipart/alternative',
        'subParts': [
          {'type': 'text/plain', 'partId': 'text'},
          {'type': 'text/html', 'partId': 'html'},
        ],
      };
      bodyValues = {
        'text': {'value': textBody},
        'html': {'value': htmlBody},
      };
      if (inlineLogoBlobId != null && inlineLogoCid != null) {
        bodyStructure = {
          'type': 'multipart/related',
          'subParts': [
            alternative,
            {
              'type': inlineLogoType,
              'blobId': inlineLogoBlobId,
              'cid': inlineLogoCid,
              'disposition': 'inline',
            },
          ],
        };
      } else {
        bodyStructure = alternative;
      }
    }

    final create = {
      'draft': {
        'mailboxIds': {sentMailboxId: true},
        'keywords': {r'$seen': true},
        'from': [
          {
            if (fromName != null && fromName.trim().isNotEmpty)
              'name': fromName.trim(),
            'email': username,
          }
        ],
        'to': [
          for (final a in to) {'email': a}
        ],
        if (cc.isNotEmpty)
          'cc': [
            for (final a in cc) {'email': a}
          ],
        'subject': subject,
        'bodyStructure': bodyStructure,
        'bodyValues': bodyValues,
      }
    };
    final resp = await call([
      ['Email/set', {'accountId': accountId, 'create': create}, 'c'],
      [
        'EmailSubmission/set',
        {
          'accountId': accountId,
          'create': {
            'sub': {'emailId': '#draft', 'identityId': identityId}
          },
        },
        'sub'
      ],
    ]);
    final created = resp[0][1]['created'] as Map<String, dynamic>?;
    if (created == null || !created.containsKey('draft')) {
      final notCreated = resp[0][1]['notCreated'];
      throw JmapException('Gagal membuat email: $notCreated');
    }
    final subCreated = resp[1][1]['created'] as Map<String, dynamic>?;
    if (subCreated == null || subCreated.isEmpty) {
      final notCreated = resp[1][1]['notCreated'];
      throw JmapException('Gagal mengirim: $notCreated');
    }
  }

  /// The attachment's bytes, fetched with the login (a plain link cannot
  /// carry a token).
  Future<List<int>> downloadBytes(EmailAttachment a) async {
    await _freshToken();
    final res = await http.get(Uri.parse(downloadUrl(a)), headers: {
      'Authorization': _headers['Authorization']!,
    });
    if (res.statusCode != 200) throw JmapException('Lampiran gagal diunduh (${res.statusCode}).');
    return res.bodyBytes;
  }

  Map<String, String> get authHeader => {'Authorization': _headers['Authorization']!};

  String downloadUrl(EmailAttachment a) => _downloadTemplate
      .replaceAll('{accountId}', Uri.encodeComponent(accountId))
      .replaceAll('{blobId}', Uri.encodeComponent(a.blobId ?? ''))
      .replaceAll('{name}', Uri.encodeComponent(a.name))
      .replaceAll('{type}', Uri.encodeComponent(a.type));
}
