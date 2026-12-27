// The side menu keeps clear of the system bars: the title under the clock and
// the last line above Android's 3 buttons.
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/widgets/navbar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (name, platform, size, top, bottom, last) in [
    ('Honor, gestures', TargetPlatform.android, const Size(360, 780), 27.0, 0.0, 'Exit'),
    ('Honor, 3 buttons', TargetPlatform.android, const Size(360, 780), 27.0, 48.0, 'Exit'),
    ('Newer Android, 3 buttons', TargetPlatform.android, const Size(412, 915), 48.0, 48.0, 'Exit'),
    ('iPhone 15 Pro Max', TargetPlatform.iOS, const Size(430, 932), 59.0, 34.0, 'Web Dashboard'),
  ]) {
    testWidgets('Menu clear of the system bars: $name', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: Scaffold(drawer: NavBar(onTabTapped: (_) {})),
          ),
        ),
      );
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      tester.takeException(); // the test font is too wide for the menu

      final icon = tester.getRect(find.byIcon(Icons.sports_mma));
      expect(icon.top, greaterThanOrEqualTo(top));
      expect(icon.height, 40);
      // As high as the bar of the screen behind it.
      final header = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.sports_mma),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration != null,
          ),
        ),
      );
      expect(header.top, 0);
      expect(header.bottom, top + 40);
      // The themes start right under "Theme:", without a second status bar gap.
      final themes = find.byType(GridView);
      final firstTheme = find
          .descendant(of: themes, matching: find.byType(GestureDetector))
          .first;
      expect(tester.getRect(firstTheme).top - tester.getRect(themes).top, 8);

      await tester.drag(find.text('Settings'), const Offset(0, -600));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.getRect(find.widgetWithText(ListTile, last)).bottom,
        lessThanOrEqualTo(size.height - bottom),
      );
    });
  }
}
