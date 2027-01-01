import 'package:chronos_app/repo.dart';
import 'package:chronos_app/screens/alarm_edit_screen.dart';
import 'package:chronos_app/screens/home_shell.dart';
import 'package:chronos_app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every role can add, switch off/on and delete alarms; the other tabs depend on the role.
void main() {
  const tabs = {
    'admin': ['Alarms', 'Users', 'History', 'Device', 'Account'],
    'rreyes': ['Alarms', 'Approvals', 'Account'], // superintendent
    'jdoe': ['Alarms', 'Account'], // faculty
    'msantos': ['Alarms', 'Account'], // lab assistant
  };

  for (final MapEntry(key: user, value: expected) in tabs.entries) {
    testWidgets('$user: tabs, add, switch and delete an alarm', (t) async {
      t.view.physicalSize = const Size(1080, 2340); // 360 x 780 phone
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);

      Repo.signInDemo(user);
      await t.pumpWidget(
        MaterialApp(
          theme: chronosTheme(),
          home: HomeShell(
            profile: Repo.demoProfile.value!,
            onProfileChanged: () {},
          ),
        ),
      );
      await t.pumpAndSettle(const Duration(milliseconds: 300));
      expect(
        t
            .widgetList<NavigationDestination>(
              find.byType(NavigationDestination),
            )
            .map((d) => d.label),
        expected,
      );

      Finder inEditor(Finder f) =>
          find.descendant(of: find.byType(AlarmEditScreen), matching: f);

      // Add (the editor defaults to 07:00 Mon-Fri, which sorts first).
      await t.tap(find.text('Add alarm'));
      await t.pumpAndSettle();
      await t.enterText(inEditor(find.byType(TextField)), 'NEW ALARM');
      FocusManager.instance.primaryFocus?.unfocus(); // hides the cursor handle
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byIcon(Icons.save),
        300,
        scrollable: find
            .descendant(
              of: inEditor(find.byType(ListView)),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.ensureVisible(find.byIcon(Icons.save));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.save));
      await t.pumpAndSettle(const Duration(milliseconds: 300));
      expect(find.text('NEW ALARM'), findsOneWidget);
      expect(
        find.text('Sent to a superintendent for approval'),
        user == 'rreyes' ? findsNothing : findsOneWidget,
      );

      final tile = find.ancestor(
        of: find.text('NEW ALARM'),
        matching: find.byType(ListTile),
      );
      Finder inTile(Type w) =>
          find.descendant(of: tile, matching: find.byType(w));
      bool isOn() => t.widget<Switch>(inTile(Switch)).value;

      for (final on in [false, true]) {
        await t.tap(inTile(Switch));
        await t.pumpAndSettle(const Duration(milliseconds: 300));
        expect(isOn(), on);
      }

      await t.tap(
        find.descendant(of: tile, matching: find.byTooltip('Alarm options')),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle(const Duration(milliseconds: 300));
      expect(find.text('NEW ALARM'), findsNothing);

      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle(const Duration(seconds: 1));
    });
  }
}
