import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weekly_budget/main.dart';
import 'package:weekly_budget/screens/home_shell.dart';
import 'package:weekly_budget/screens/settings_screen.dart';

const _storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

Future<void> _settle(WidgetTester t) async {
  // Not pumpAndSettle: loading spinners never settle.
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void _go(WidgetTester t, List<AppLifecycleState> states) => states.forEach(t.binding.handleAppLifecycleStateChanged);

void main() {
  late bool allow;

  Future<void> openSettings(WidgetTester t) async {
    allow = true;
    SharedPreferences.setMockInitialValues({'loginSaved': true});
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_storage, (c) async {
      if (!allow) throw PlatformException(code: 'cancelled');
      if (c.method != 'read') return null;
      return jsonEncode({'url': 'https://h.example', 'token': 't', 'cacheKey': base64Encode(List.filled(32, 1))});
    });
    addTearDown(() => lockAfter = const Duration(seconds: 30));
    await t.pumpWidget(const WeeklyBudgetApp());
    await _settle(t);
    await t.tap(find.text('More'));
    await t.pump();
    await t.tap(find.text('Settings'));
    await _settle(t);
    expect(find.byType(SettingsScreen).hitTestable(), findsOneWidget);
  }

  const leave = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
  const comeBack = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];

  testWidgets('in the background an opened screen is covered, and a short absence keeps it open', (t) async {
    await openSettings(t);
    _go(t, leave);
    await t.pump();
    expect(find.byType(SettingsScreen).hitTestable(), findsNothing);
    _go(t, comeBack);
    await _settle(t);
    expect(find.byType(SettingsScreen).hitTestable(), findsOneWidget);
  });

  testWidgets('the lock covers opened screens and dialogs until the unlock succeeds', (t) async {
    await openSettings(t);
    showDialog<void>(context: t.element(find.byType(SettingsScreen)), builder: (_) => const AlertDialog(title: Text('a dialog')));
    await _settle(t);
    lockAfter = Duration.zero;
    allow = false;
    _go(t, leave);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    _go(t, comeBack);
    await _settle(t);
    expect(find.text('Weekly Grind is locked').hitTestable(), findsOneWidget);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.text('a dialog'), findsNothing);
    expect(find.byType(HomeShell), findsNothing);

    allow = true;
    await t.tap(find.text('Unlock'));
    await _settle(t);
    expect(find.byType(HomeShell).hitTestable(), findsOneWidget);
  });
}
