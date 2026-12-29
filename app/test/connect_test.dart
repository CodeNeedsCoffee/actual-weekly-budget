import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:weekly_budget/main.dart';
import 'package:weekly_budget/screens/home_shell.dart';
import 'package:weekly_budget/widgets/site_links.dart';

const _storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

void main() {
  final real = openPage;
  var asked = 0; // times the protected storage was opened, which asks for a fingerprint
  tearDown(() => openPage = real);

  /// The app on a phone where nothing was [saved] yet. Without [secure] the phone has no fingerprint or PIN.
  Future<void> firstStart(WidgetTester t, {bool secure = true, bool saved = false, Size size = const Size(412, 915), double text = 1}) async {
    SharedPreferences.setMockInitialValues({if (saved) 'loginSaved': true});
    asked = 0;
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_storage, (c) async {
      asked++;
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

  for (final (name, size, text) in const [('normal', Size(412, 915), 1.0), ('small phone, large text', Size(360, 640), 2.0)]) {
    testWidgets('the demo opens without a login, and leaving it leads back ($name)', (t) async {
      await firstStart(t, size: size, text: text);
      await tap(t, 'Try the demo');
      expect(find.byType(HomeShell), findsOneWidget);
      expect(find.text('Demo with made-up numbers'), findsOneWidget);
      await t.tap(find.text('Leave'));
      await t.pumpAndSettle();
      expect(find.text('Connect to your budget'), findsOneWidget);
    });
  }

  testWidgets('the first start asks for no fingerprint, also not to try and leave the demo', (t) async {
    await firstStart(t, secure: false);
    expect(find.text('Connect to your budget'), findsOneWidget);
    await tap(t, 'Try the demo');
    await t.tap(find.text('Leave'));
    await t.pumpAndSettle();
    expect(find.text('Connect to your budget'), findsOneWidget);
    expect(asked, 0);
  });

  testWidgets('each kind of phone gets its own words for unlocking', (t) async {
    for (final (words, saved) in const [('behind your', false), ('Use your', true)]) {
      await firstStart(t, secure: false, saved: saved);
      final its = defaultTargetPlatform == TargetPlatform.iOS ? 'Face ID or passcode' : 'fingerprint or PIN';
      expect(find.textContaining('$words $its'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('when the phone cannot unlock a saved login, the demo still opens', (t) async {
    await firstStart(t, secure: false, saved: true);
    expect(find.text('Weekly Grind is locked'), findsOneWidget);
    await t.tap(find.text('Try the demo'));
    await t.pumpAndSettle();
    expect(find.byType(HomeShell).hitTestable(), findsOneWidget);
    await t.tap(find.text('Leave'));
    await t.pumpAndSettle();
    expect(find.text('Weekly Grind is locked'), findsOneWidget);
  });

  testWidgets('the demo does not lock after a while in the background', (t) async {
    addTearDown(() => lockAfter = const Duration(seconds: 30));
    await firstStart(t);
    await tap(t, 'Try the demo');
    lockAfter = Duration.zero;
    for (final s in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    for (final s in const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pumpAndSettle();
    expect(find.byType(HomeShell).hitTestable(), findsOneWidget);
  });
}
