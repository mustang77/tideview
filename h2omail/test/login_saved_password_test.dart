// A password changed elsewhere (2026-12-16: the hotel accounts after the spam):
// the saved one is refused, the field is emptied and the message says so.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2omail/screens/login_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> pumpLogin(WidgetTester t, int status, {Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues(prefs);
    final client = MockClient((_) async => http.Response('', status));
    await http.runWithClient(() async {
      await t.pumpWidget(const MaterialApp(home: LoginScreen()));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
    }, () => client);
  }

  const saved = {
    'accounts.v1': '[{"server":"mail.example.com","email":"hrm@example.com","password":"old-pass"}]',
  };

  testWidgets('saved password refused: field emptied, "sudah berubah"', (t) async {
    await pumpLogin(t, 401, prefs: saved);
    expect(find.textContaining('sudah berubah'), findsOneWidget);
    final fields = t.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields.last.controller!.text, isEmpty); // password
    expect(fields[fields.length - 2].controller!.text, 'hrm@example.com'); // e-mail stays (a Server field comes first off the branded hosts)
  });

  testWidgets('typed password refused: the usual message, field kept', (t) async {
    await pumpLogin(t, 401);
    final client = MockClient((_) async => http.Response('', 401));
    await http.runWithClient(() async {
      final fields = find.byType(TextField);
      await t.enterText(fields.at(t.widgetList(fields).length - 2), 'hrm@example.com');
      await t.enterText(fields.last, 'typed-pass');
      await t.tap(find.text('Masuk'));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
      }
    }, () => client);
    expect(find.textContaining('email atau password salah'), findsOneWidget);
    expect(find.textContaining('sudah berubah'), findsNothing);
    expect(t.widgetList<TextField>(find.byType(TextField)).last.controller!.text, 'typed-pass');
  });

  testWidgets('the eye shows and hides the password', (t) async {
    await pumpLogin(t, 401);
    final pass = find.byType(TextField).last;
    await t.enterText(pass, 'a1B2c3');
    expect(t.widget<TextField>(pass).obscureText, isTrue);
    await t.tap(find.byKey(const ValueKey('login-eye')));
    await t.pump();
    expect(t.widget<TextField>(pass).obscureText, isFalse);
    expect(find.text('a1B2c3'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('login-eye')));
    await t.pump();
    expect(t.widget<TextField>(pass).obscureText, isTrue);
  });
}
