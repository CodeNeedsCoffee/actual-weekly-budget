import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weekly_budget/data/cache.dart';
import 'package:weekly_budget/data/format.dart';
import 'package:weekly_budget/data/models.dart';
import 'package:weekly_budget/screens/ahead_screen.dart';
import 'package:weekly_budget/screens/home_shell.dart';
import 'package:weekly_budget/theme.dart';

import 'fake_bridge.dart';

void main() {
  setUp(() => clock = () => DateTime(2026, 12, 23, 8));
  tearDown(() => clock = DateTime.now);

  late FakeBridge bridge;
  late FakeReminders reminders;
  Future<void> start(WidgetTester t, {double text = 1, Size size = const Size(412, 915), FakeBridge? with_}) async {
    bridge = with_ ?? FakeBridge();
    reminders = FakeReminders();
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: appTheme(Brightness.light),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: child!),
      home: HomeShell(client: bridge.client, reminders: reminders),
    ));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).hitTestable();
    for (var i = 0; i < 12 && target.evaluate().isEmpty; i++) {
      await t.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -150));
      await t.pumpAndSettle();
    }
    await t.tap(target.first);
    await t.pumpAndSettle();
  }

  Finder seen(String text) => find.textContaining(text).hitTestable();

  testWidgets('this week leads with what needs doing, then the budgets that are over', (t) async {
    await start(t);
    expect(seen('Money left in 6 of 8 budgets'), findsOneWidget);
    expect(seen('3 purchases to sort'), findsOneWidget);
    expect(seen('Checking by Dec 31'), findsOneWidget);
    expect(t.getTopLeft(find.text('Shopping')).dy, lessThan(t.getTopLeft(find.text('Coffee')).dy));
    expect(seen('Rent'), findsNothing);
    await tap(t, '3 more budgets with nothing this week');
    await t.drag(find.byType(ListView).hitTestable().first, const Offset(0, -300));
    await t.pumpAndSettle();
    expect(seen('Rent'), findsOneWidget);
  });

  testWidgets('the afford answer follows the price', (t) async {
    await start(t);
    await tap(t, 'Eating out');
    await tap(t, 'Can I afford it?');
    expect(seen('Type a price'), findsOneWidget);
    for (final (price, answer) in [('10', 'Yes'), ('25', 'Yes, but'), ('300', 'Better not')]) {
      await t.enterText(find.byType(TextField), price);
      await t.pumpAndSettle();
      expect(find.text(answer).hitTestable(), findsOneWidget);
    }
  });

  testWidgets('sorting to the end, with undo and a skip', (t) async {
    await start(t);
    await tap(t, '3 purchases to sort');
    await tap(t, 'Groceries');
    expect(seen('Saved to Groceries'), findsOneWidget);
    await tap(t, 'Undo');
    expect(seen('Corner Market'), findsOneWidget);
    await tap(t, 'Groceries');
    await tap(t, 'Half Groceries, half Household items');
    await tap(t, 'Skip for now');
    expect(seen('2 of 3 sorted'), findsOneWidget);
    expect(bridge.sent.map((s) => s.split(' ').first), ['/transactions/1/category', '/transactions/1/uncategorize', '/transactions/1/category', '/transactions/2/split']);
    await tap(t, 'Back to this week');
    expect(seen('1 purchase to sort'), findsOneWidget);
  });

  testWidgets('a reminder can be set and cancelled, and moving the money clears the to-do', (t) async {
    await start(t);
    await tap(t, 'Coming up');
    await tap(t, 'Remind me');
    expect(reminders.at, DateTime(2026, 12, 31, 9));
    expect(seen('reminder Wednesday'), findsNothing);
    expect(seen('Thursday around 9 AM'), findsOneWidget);
    await tap(t, 'I moved it');
    expect(reminders.at, isNull);
    expect(seen('Nice, you moved'), findsOneWidget);
    await tap(t, 'This week');
    expect(seen('to Checking by'), findsNothing);
  });

  testWidgets('the tidy-up asks, applies, and undoes all of it', (t) async {
    await start(t);
    await tap(t, 'More');
    await tap(t, 'Monthly tidy-up');
    expect(seen('Question 1 of 2'), findsOneWidget);
    await tap(t, 'Yes, put it on Shopping');
    expect(seen('Question 2 of 2'), findsOneWidget);
    await tap(t, 'Yes, move it to Shopping');
    expect(seen('over to'), findsOneWidget);
    await tap(t, 'Undo');
    expect(bridge.sent.where((s) => s.contains('revert')), ['/balancing/revert {"id":"rebalance"}', '/balancing/revert {"id":"balancing"}']);
    expect(seen('Question 1 of 2'), findsOneWidget);
  });

  testWidgets('saying no to everything changes nothing', (t) async {
    await start(t);
    await tap(t, 'More');
    await tap(t, 'Monthly tidy-up');
    await tap(t, 'Not now');
    await tap(t, 'Not now');
    expect(seen('Nothing changed'), findsOneWidget);
    expect(bridge.sent, isEmpty);
  });

  testWidgets('a failed tidy-up step stays on the question and says so', (t) async {
    await start(t);
    await tap(t, 'More');
    await tap(t, 'Monthly tidy-up');
    bridge.failWrites = true;
    await tap(t, 'Yes, put it on Shopping');
    expect(seen('Can’t connect right now'), findsOneWidget);
    expect(seen('Question 1 of 2'), findsOneWidget);
  });

  testWidgets('without a connection the last numbers show, with a way to try again', (t) async {
    final cache = _Memory();
    await start(t, with_: FakeBridge(cache: cache));
    await t.pumpWidget(const SizedBox());
    final offline = FakeBridge(cache: cache)..down = true;
    await start(t, with_: offline);
    expect(seen('These numbers are from'), findsOneWidget);
    expect(seen('Money left in 6 of 8 budgets'), findsOneWidget);
    offline.down = false;
    await tap(t, 'Try again');
    expect(seen('These numbers are from'), findsNothing);
  });

  testWidgets('everything fits with very large text on a small phone', (t) async {
    await start(t, text: 2, size: const Size(360, 640));
    for (final tab in ['Sort', 'Coming up', 'More']) {
      await tap(t, tab);
    }
    await tap(t, 'Monthly tidy-up'); // an overflow anywhere fails the test
  });

  test('the forecast is put into words', () {
    Map<String, dynamic> day(String d, int w, int wo, [List<Map<String, dynamic>> items = const []]) => {'date': d, 'items': items, 'balanceWith': w, 'balanceWithout': wo};
    AheadStory story(String status, int start, List<Map<String, dynamic>> path) {
      final low = path.reduce((a, b) => (b['balanceWithout'] as int) < (a['balanceWithout'] as int) ? b : a);
      final lowW = path.reduce((a, b) => (b['balanceWith'] as int) < (a['balanceWith'] as int) ? b : a);
      return AheadStory(Forecast.fromJson({
        'today': '2026-12-23', 'status': status, 'startBalance': start, 'buffer': 100000, 'cardTotal': 0, 'warnings': <String>[], 'path': path, 'fix': null,
        'lowWithoutIncome': {'date': low['date'], 'amount': low['balanceWithout']},
        'lowWithIncome': {'date': lowW['date'], 'amount': lowW['balanceWith']},
      }));
    }

    const rent = {'name': 'Rent', 'amount': -200000, 'kind': 'bill'}, pay = {'name': 'Pay', 'amount': 150000, 'kind': 'income'};
    final late = story('tight', 250000, [day('2026-12-23', 250000, 250000), day('2026-12-29', 400000, 250000, [pay]), day('2027-01-01', 200000, 50000, [rent])]);
    expect(late.title, 'You’re fine until Rent on Friday, Jan 1');
    expect(late.detail, 'If your pay is late, Checking could get down to \$500 on Friday, Jan 1.');
    final short = story('bounce', 150000, [day('2026-12-23', 150000, 150000), day('2027-01-01', -50000, -50000, [rent])]);
    expect(short.title, 'Checking could run out on Friday, Jan 1');
    expect(short.detail, 'You would be \$500 short by Friday, Jan 1.');
    expect(story('tight', 50000, [day('2026-12-23', 50000, 50000), day('2026-12-24', 50000, 50000)]).title, 'Checking is getting low');
    expect(story('ok', 250000, [day('2026-12-23', 250000, 250000), day('2026-12-24', 240000, 240000)]).title, 'You’re fine for the next two weeks');
  });
}

class _Memory implements ResponseCache {
  final map = <String, CachedBody>{};
  @override
  Future<void> put(String key, String body) async => map[key] = CachedBody(body, clock());
  @override
  Future<CachedBody?> get(String key) async => map[key];
  @override
  Future<void> clear() async => map.clear();
}
