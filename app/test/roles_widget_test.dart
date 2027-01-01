import 'dart:async';

import 'package:chronos_app/models.dart';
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
      await t.tap(find.text('Save')); // on screen without scrolling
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

  testWidgets('a rejected alarm is resubmitted only after a change', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      const MaterialApp(
        home: AlarmEditScreen(
          alarm: Alarm(
            id: 'x',
            hour: 10,
            label: 'ASSEMBLY',
            status: AlarmStatus.rejected,
          ),
        ),
      ),
    );
    await t.tap(find.text('Save'));
    await t.pump();
    expect(find.textContaining('This alarm was rejected'), findsOneWidget);
    expect(find.byType(AlarmEditScreen), findsOneWidget);
  });

  testWidgets('alarm screens fit a small phone with large text', (t) async {
    t.view.physicalSize = const Size(640, 1136); // 320 x 568
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    Repo.signInDemo('jdoe');
    await t.pumpWidget(
      MaterialApp(
        home: HomeShell(
          profile: Repo.demoProfile.value!,
          onProfileChanged: () {},
        ),
      ),
    );
    await t.pumpAndSettle(const Duration(milliseconds: 300));
    await t.tap(find.text('Add alarm'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull); // no overflow
    expect(find.text('Save').hitTestable(), findsOneWidget);
  });

  testWidgets('superintendent: the waiting banner opens Approvals', (t) async {
    Repo.signInDemo('rreyes');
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
    await t.tap(find.textContaining('Tap to review'));
    await t.pumpAndSettle();
    expect(find.text('Approve').hitTestable(), findsWidgets);
  });

  for (final (user, manages) in [('rreyes', true), ('jdoe', false)]) {
    testWidgets('$user: holidays screen, can change it: $manages', (t) async {
      t.view.physicalSize = const Size(1080, 2340);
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
      await t.tap(find.byTooltip('Holidays and pause'));
      await t.pumpAndSettle();
      final sw = find.byType(SwitchListTile);
      expect(t.widget<SwitchListTile>(sw).onChanged != null, manages);
      expect(find.text('Add holiday'), manages ? findsOneWidget : findsNothing);
      if (!manages) return;
      await t.tap(sw);
      await t.pumpAndSettle();
      await t.tap(find.text('Pause'));
      await t.pumpAndSettle(const Duration(milliseconds: 300));
      expect(t.widget<SwitchListTile>(sw).value, isTrue);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('All bells are paused.'), findsOneWidget);
      unawaited(Repo.setPaused(false)); // finishes while pumping
      await t.pumpAndSettle(const Duration(milliseconds: 300));
      expect(find.text('All bells are paused.'), findsNothing);
    });
  }
}
