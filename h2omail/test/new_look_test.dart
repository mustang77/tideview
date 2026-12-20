import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:h2omail/jmap/jmap_client.dart';
import 'package:h2omail/util/look.dart';
import 'package:h2omail/widgets/email_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

EmailHeader _mail({bool seen = false, bool flagged = false}) => EmailHeader.fromJson({
      'id': 'e1',
      'threadId': 't1',
      'mailboxIds': {'inbox': true},
      'keywords': {if (seen) r'$seen': true, if (flagged) r'$flagged': true},
      'hasAttachment': true,
      'from': [
        {'name': 'Admin Keuangan', 'email': 'keuangan@contoh.id'}
      ],
      'subject': 'Rekap pembayaran',
      'receivedAt': DateTime.now().toUtc().toIso8601String(),
      'preview': 'Terlampir rekap bulan ini.',
    });

Widget _wrap(Widget child, {Brightness b = Brightness.light}) => MaterialApp(
      theme: buildMailTheme(const Color(0xFF0288D1), b, ThemeData(brightness: b).textTheme),
      home: Scaffold(body: child),
    );

void main() {
  test('theme choice is remembered on the device', () async {
    SharedPreferences.setMockInitialValues({});
    await ThemeController.set(ThemeMode.dark);
    expect((await SharedPreferences.getInstance()).getString('themeMode'), 'dark');
    ThemeController.mode.value = ThemeMode.system;
    await ThemeController.load();
    expect(ThemeController.mode.value, ThemeMode.dark);
    await ThemeController.set(ThemeMode.light);
    await ThemeController.load();
    expect(ThemeController.mode.value, ThemeMode.light);
  });

  test('standard folders get Indonesian names, others keep the server name', () {
    JmapMailbox box(String? role, String name) => JmapMailbox.fromJson(
        {'id': name, 'name': name, 'role': role, 'totalEmails': 0, 'unreadEmails': 0});
    expect(box('inbox', 'Inbox').name, 'Kotak Masuk');
    expect(box('trash', 'Deleted Items').name, 'Sampah');
    expect(box('junk', 'Junk Mail').name, 'Spam');
    expect(box(null, 'Proyek Hotel').name, 'Proyek Hotel');
  });

  test('flagged keyword reads and writes like the seen keyword', () {
    final m = _mail();
    expect(m.flagged, isFalse);
    m.flagged = true;
    expect(m.keywords[r'$flagged'], isTrue);
    m.flagged = false;
    expect(m.keywords.containsKey(r'$flagged'), isFalse);
  });

  for (final b in Brightness.values) {
    testWidgets('phone row: sender, subject, star tap (${b.name})', (tester) async {
      var starred = 0;
      await tester.pumpWidget(_wrap(
          EmailTile(email: _mail(flagged: true), onTap: () {}, onStar: () => starred++),
          b: b));
      expect(find.text('Admin Keuangan'), findsOneWidget);
      expect(find.text('Rekap pembayaran'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      await tester.tap(find.byTooltip('Hapus bintang'));
      expect(starred, 1);
    });
  }

  testWidgets('desktop row shows quick actions on hover instead of the time', (tester) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var deleted = 0, archived = 0;
    await tester.pumpWidget(_wrap(EmailRow(
      email: _mail(seen: true),
      onTap: () {},
      onStar: () {},
      onDelete: () => deleted++,
      onToggleRead: () {},
      onArchive: () => archived++,
    )));
    expect(find.byKey(const ValueKey('row-delete-e1')), findsNothing);
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: Offset.zero);
    addTearDown(g.removePointer);
    await g.moveTo(tester.getCenter(find.byType(EmailRow)));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('row-delete-e1')));
    await tester.tap(find.byKey(const ValueKey('row-archive-e1')));
    expect(deleted, 1);
    expect(archived, 1);
  });
}
