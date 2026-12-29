import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weekly_budget/main.dart';
import 'package:weekly_budget/widgets/site_links.dart';

const _storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void main() {
  final real = openPage;
  tearDown(() => openPage = real);

  /// The app on a phone where nothing was saved yet. Without [secure] the phone has no fingerprint or PIN.
  Future<void> firstStart(WidgetTester t, {bool secure = true, Size size = const Size(412, 915), double text = 1}) async {
    SharedPreferences.setMockInitialValues({});
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_storage, (c) async {
      if (!secure) throw PlatformException(code: 'BIOMETRIC_UNAVAILABLE');
      return null;
    });
    await t.pumpWidget(const WeeklyBudgetApp());
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.scrollUntilVisible(find.text(label), 150, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text(label));
    await t.pumpAndSettle();
  }

  testWidgets('the privacy policy and help open before signing in', (t) async {
    final opened = <String>[];
    openPage = (p) async {
      opened.add('$p');
      return true;
    };
    await firstStart(t);
    await tap(t, 'Privacy policy');
    await tap(t, 'Help and support');
    expect(opened, ['https://weeklygrind.codeneedscoffee.com/privacy', 'https://weeklygrind.codeneedscoffee.com/support']);
  });

  testWidgets('without a browser it says where the page is', (t) async {
    openPage = (_) async => throw PlatformException(code: 'none');
    await firstStart(t);
    await tap(t, 'Privacy policy');
    expect(find.textContaining('weeklygrind.codeneedscoffee.com/privacy'), findsOneWidget);
  });
}
