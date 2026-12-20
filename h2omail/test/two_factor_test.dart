// 2FA login (2026-12-20): the server's sign-in asks for the code, the webmail
// swaps the one-time code for tokens and keeps only the refresh token.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2omail/screens/login_screen.dart';
import 'package:h2omail/util/accounts_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _session = jsonEncode({
  'apiUrl': 'https://mail.example.com/jmap/',
  'downloadUrl': 'https://mail.example.com/dl/{accountId}/{blobId}/{name}',
  'uploadUrl': 'https://mail.example.com/up/{accountId}/',
  'primaryAccounts': {'urn:ietf:params:jmap:mail': 'a1'},
  'accounts': {'a1': {}},
});

/// A fake Stalwart: password "good", 2FA code "123456".
MockClient fakeServer(List<String> log) => MockClient((r) async {
      final p = r.url.path;
      log.add('${r.method} $p');
      if (p == '/api/auth') {
        final b = jsonDecode(r.body) as Map<String, dynamic>;
        if (b['accountSecret'] != 'good') return http.Response('{"type":"failure"}', 200);
        if (b['mfaToken'] == null) return http.Response('{"type":"mfaRequired"}', 200);
        if (b['mfaToken'] != '123456') return http.Response('{"type":"failure"}', 200);
        expect(b['codeChallengeMethod'], 'S256');
        return http.Response('{"type":"authenticated","client_code":"cc1"}', 200);
      }
      if (p == '/auth/token') {
        final f = Uri.splitQueryString(r.body);
        if (f['grant_type'] == 'authorization_code' && f['code'] == 'cc1' && (f['code_verifier'] ?? '').length >= 43) {
          return http.Response('{"access_token":"at1","refresh_token":"rt1","expires_in":3600,"token_type":"bearer"}', 200);
        }
        if (f['grant_type'] == 'refresh_token' && f['refresh_token'] == 'rt-saved') {
          return http.Response('{"access_token":"at2","refresh_token":"rt2","expires_in":3600}', 200);
        }
        return http.Response('{"error":"invalid_grant"}', 400);
      }
      final auth = r.headers['Authorization'] ?? r.headers['authorization'] ?? '';
      if (!auth.startsWith('Bearer at')) return http.Response('', 401);
      if (p == '/.well-known/jmap') return http.Response(_session, 200);
      if (p == '/jmap/') {
        final calls = (jsonDecode(r.body)['methodCalls'] as List);
        return http.Response(
            jsonEncode({
              'methodResponses': [
                for (final c in calls) [c[0], {'list': [], 'ids': [], 'total': 0}, c[2]]
              ]
            }),
            200);
      }
      return http.Response('', 404);
    });

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('2FA: code box appears, right code signs in, only the token is saved', (t) async {
    SharedPreferences.setMockInitialValues({});
    final log = <String>[];
    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: LoginScreen()));
      await settle(t);
      final fields = find.byType(TextField);
      await t.enterText(fields.first, 'mail.example.com'); // Server (unbranded host)
      await t.enterText(fields.at(1), 'yoga@example.com');
      await t.enterText(fields.at(2), 'good');
      await t.tap(find.text('Masuk'));
      await settle(t);
      expect(find.byKey(const ValueKey('login-otp')), findsOneWidget);
      expect(find.text('Verifikasi'), findsOneWidget);

      await t.enterText(find.byKey(const ValueKey('login-otp')), '999999');
      await t.ensureVisible(find.text('Verifikasi'));
      await t.tap(find.text('Verifikasi'));
      await settle(t);
      expect(find.textContaining('Kode 2FA salah'), findsOneWidget);

      await t.enterText(find.byKey(const ValueKey('login-otp')), '123456');
      await t.ensureVisible(find.text('Verifikasi'));
      await t.tap(find.text('Verifikasi'));
      await settle(t);
    }, () => fakeServer(log));
    expect(find.byType(LoginScreen), findsNothing); // in the inbox now
    final saved = (await AccountsStore.list()).single;
    expect(saved.refreshToken, 'rt1');
    expect(saved.password, isEmpty);
    expect(log, contains('GET /.well-known/jmap'));
    await t.pumpWidget(const SizedBox()); // stops the inbox's poll timer
  });

  testWidgets('a saved token signs in without the password', (t) async {
    SharedPreferences.setMockInitialValues({
      'accounts.v1': jsonEncode([
        {'server': 'mail.example.com', 'email': 'yoga@example.com', 'password': '', 'refreshToken': 'rt-saved'}
      ]),
    });
    final log = <String>[];
    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: LoginScreen()));
      await settle(t);
    }, () => fakeServer(log));
    expect(find.byType(LoginScreen), findsNothing);
    expect(log.first, 'POST /auth/token');
    expect(log, isNot(contains('POST /api/auth')));
    expect((await AccountsStore.list()).single.refreshToken, 'rt2'); // rotated token kept
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('wrong password: the usual message, no code box', (t) async {
    SharedPreferences.setMockInitialValues({});
    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: LoginScreen()));
      await settle(t);
      final fields = find.byType(TextField);
      await t.enterText(fields.first, 'mail.example.com');
      await t.enterText(fields.at(1), 'yoga@example.com');
      await t.enterText(fields.at(2), 'bad');
      await t.tap(find.text('Masuk'));
      await settle(t);
    }, () => fakeServer([]));
    expect(find.textContaining('email atau password salah'), findsOneWidget);
    expect(find.byKey(const ValueKey('login-otp')), findsNothing);
  });
}
