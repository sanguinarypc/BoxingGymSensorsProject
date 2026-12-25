// The Dashboard key field in Settings → Dashboard Web Server → Add / Edit.
import 'dart:io';

import 'package:box_sensors/services/dashboard_key.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/widgets/web_server_settings_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _url = 'https://one.test/api/data';

class _FakeDb implements DatabaseHelper {
  final servers = <Map<String, dynamic>>[
    {'id': 1, 'name': 'One', 'url': _url},
  ];
  String inUse = _url;

  @override
  Future<List<Map<String, dynamic>>> fetchWebServers() async => [
    for (final s in servers) {...s},
  ];

  @override
  Future<bool> saveWebServer({
    int? id,
    required String name,
    required String url,
  }) async {
    servers.firstWhere((s) => s['id'] == id).addAll({'name': name, 'url': url});
    return true;
  }

  @override
  Future<void> deleteWebServer(int id) async =>
      servers.removeWhere((s) => s['id'] == id);

  @override
  Future<Map<String, dynamic>?> fetchSettings() async => {
    'webServerUrl': inUse,
  };

  @override
  Future<bool> updateWebServerUrl(String url) async {
    inUse = url;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeDb db;
  late TextEditingController url;

  // Real letters: the test font is about twice as wide, so nothing would fit.
  setUpAll(() async {
    final fonts =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final bytes = File('$fonts/$file').readAsBytesSync();
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.sublistView(bytes))))
          .load();
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = _FakeDb();
    url = TextEditingController(text: _url);
  });

  /// Runs [steps] on a 360×780 phone; the server knows only the key "right".
  Future<void> onCard(
    WidgetTester tester,
    Future<void> Function() steps,
  ) => http.runWithClient(
    () async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Builder(
                builder: (context) => WebServerSettingsCard(
                  theme: Theme.of(context),
                  webServerUrlController: url,
                  isLoading: false,
                  onSave: () {},
                  dbHelper: db,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await steps();
    },
    () => MockClient(
      (r) async => http.Response(
        '{"required":true,"valid":${r.headers['X-Dashboard-Key'] == 'right'}}',
        200,
      ),
    ),
  );

  Finder field(String label) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(TextFormField, label),
  );
  final keyField = field('Dashboard key (if you have one)');

  Future<void> edit(WidgetTester tester, {String? key, String? newUrl}) async {
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    if (key != null) await tester.enterText(keyField, key);
    if (newUrl != null) await tester.enterText(field('URL'), newUrl);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('saves the key and says if it is correct', (tester) async {
    await onCard(tester, () async {
      await edit(tester, key: ' right ');
      expect(find.text('Dashboard key is correct.'), findsOneWidget);
      expect(await DashboardKey.load(_url), 'right');
    });
  });

  testWidgets('says when the key is wrong', (tester) async {
    await onCard(tester, () async {
      await edit(tester, key: 'nope');
      expect(find.text('Wrong dashboard key.'), findsOneWidget);
    });
  });

  testWidgets('no key: works as before', (tester) async {
    await onCard(tester, () async {
      await edit(tester);
      expect(find.text('Server updated.'), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    });
  });

  testWidgets('hidden until the eye is tapped; Greek letters are refused', (
    tester,
  ) async {
    await DashboardKey.save(_url, 'right');
    await onCard(tester, () async {
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      EditableText text() => tester.widget(
        find.descendant(of: keyField, matching: find.byType(EditableText)),
      );
      expect(text().controller.text, 'right');
      expect(text().obscureText, isTrue);
      expect(
        tester.getSize(find.byTooltip('Show key')),
        const Size.square(48),
      );
      await tester.tap(find.byTooltip('Show key'));
      await tester.pump();
      expect(text().obscureText, isFalse);

      await tester.enterText(keyField, 'κλειδί');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Only Latin letters'), findsOneWidget);
      expect(await DashboardKey.load(_url), 'right');
    });
  });

  testWidgets('a new address takes the key along, the old one loses it', (
    tester,
  ) async {
    const moved = 'https://two.test/api/data';
    await DashboardKey.save(_url, 'right');
    await onCard(tester, () async {
      await edit(tester, newUrl: moved);
      expect(await DashboardKey.load(moved), 'right');
      expect(await DashboardKey.load(_url), '');
    });
  });

  testWidgets('deleting removes the key, unless the address is in use', (
    tester,
  ) async {
    await DashboardKey.save(_url, 'right');
    Future<void> delete() async {
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes'));
      await tester.pumpAndSettle();
    }

    await onCard(tester, () async {
      await delete();
      expect(await DashboardKey.load(_url), 'right');
    });
    db = _FakeDb()..inUse = 'https://two.test/api/data';
    await tester.pumpWidget(const SizedBox());
    await onCard(tester, () async {
      await delete();
      expect(await DashboardKey.load(_url), '');
    });
  });

  testWidgets('fits above the keyboard', (tester) async {
    await onCard(tester, () async {
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 420);
      await tester.pumpAndSettle();
      await tester.ensureVisible(keyField);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getBottomLeft(keyField).dy, lessThan(360));
    });
  });
}
