import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weekly_budget/data/app_data.dart';
import 'package:weekly_budget/data/bridge_client.dart';
import 'package:weekly_budget/data/demo.dart';
import 'package:weekly_budget/data/format.dart';
import 'package:weekly_budget/data/models.dart';
import 'package:weekly_budget/data/sorter.dart';
import 'package:weekly_budget/screens/home_shell.dart';
import 'package:weekly_budget/theme.dart';

void main() {
  setUp(() => clock = () => DateTime(2026, 12, 23, 8));
  tearDown(() => clock = DateTime.now);

  Future<AppData> load() async {
    final d = AppData(demoClient());
    await d.loadAll();
    await d.loadDeposits();
    return d;
  }

  Future<Map<String, CategoryWeek>> week(BridgeClient c) async => {for (final b in (await c.weekly()).budgets) b.id: b};

  test('every page has something to show, whatever day it is', () async {
    for (var i = 0; i < 400; i++) {
      final day = DateTime(2027, 12, 1 + i, 23, 30);
      clock = () => day;
      final d = await load();
      for (final (name, s) in <(String, Slot<Object?>)>[
        ('week', d.week), ('sort', d.inbox), ('budgets', d.categories), ('coming up', d.forecast), ('payoff', d.payoff),
        ('banks', d.accounts), ('tidy-up', d.tidy), ('wrap-up', d.wrap), ('money in', d.deposits), ('history', d.history),
      ]) {
        expect(s.error, isNull, reason: '$name on $day');
        expect(s.value, isNotNull, reason: '$name on $day');
      }
      final wrap = d.wrap.value!;
      expect(DateTime.parse(wrap.to).isBefore(dateOnly(day)), isTrue);
      expect(wrap.suggested.total, wrap.totalOver);
      expect(d.tidy.value!.questions, 2);
      expect(d.forecast.value!.status, 'tight');
      expect(d.forecast.value!.path, hasLength(15));
      for (final b in d.week.value!.budgets) {
        expect(b.monthRemaining, greaterThanOrEqualTo(b.remainingThisWeek), reason: '${b.name} on $day');
        if (d.week.value!.endsMonth) expect(b.monthRemaining, b.remainingThisWeek, reason: '${b.name} on $day');
      }
      d.dispose();
    }
  });

  test('sorting moves the money, and undoing it puts everything back', () async {
    final c = demoClient();
    final before = await week(c);
    final items = (await c.uncategorized()).items;
    final box = items.firstWhere((t) => t.splitSuggestion != null);
    await c.split(box.id, box.splitSuggestion!.parts);
    var now = await week(c);
    expect(now['groceries']!.spentThisWeek + now['household']!.spentThisWeek,
        before['groceries']!.spentThisWeek + before['household']!.spentThisWeek - box.amount);
    expect((await c.uncategorized()).items, hasLength(items.length - 1));
    await c.uncategorize(box.id);

    await c.split(box.id, [{'categoryId': 'gas', 'amount': box.amount + 1000}, {'categoryId': 'gifts', 'amount': -1000}]);
    expect((await week(c))['gifts']!.spentThisWeek, before['gifts']!.spentThisWeek + 1000);
    await c.uncategorize(box.id);

    final pay = items.firstWhere((t) => t.transfer != null);
    await c.transfer(pay.id, otherId: pay.transfer!.id);
    expect((await c.uncategorized()).items, hasLength(items.length - 2));
    await c.uncategorize(pay.id, transfer: true);

    now = await week(c);
    for (final id in before.keys) {
      expect(now[id]!.spentThisWeek, before[id]!.spentThisWeek);
    }
    expect((await c.uncategorized()).items, hasLength(items.length));
  });

  test('covering last week and the tidy-up can be undone from the list of changes', () async {
    final d = await load();
    final c = d.client, before = await week(c);
    final log = d.history.value!.length;
    await c.applyWrap(d.wrap.value!, d.wrap.value!.suggested);
    var wrap = await c.wrap();
    expect(wrap.over, isEmpty);
    expect(wrap.decision!.moved, isTrue);
    await c.applyBalancing(await c.balancingProposal());
    await c.applyRebalance(await c.rebalanceProposal(includeSavings: false));
    await c.applyRebalance(await c.rebalanceProposal(includeSavings: true));
    await d.loadTidy();
    expect(d.tidy.value!.questions, 0);
    expect(d.tidy.value!.recovery.overspentNow, 0);
    final entries = await c.balancingLog();
    expect(entries, hasLength(log + 4));
    for (final e in entries) {
      await c.revertBalancing(e.id);
    }
    await d.loadTidy();
    wrap = await c.wrap();
    expect(d.tidy.value!.questions, 2);
    expect(wrap.waiting, isTrue);
    expect((await week(c))['eating-out']!.carry, before['eating-out']!.carry);
    expect(await c.balancingLog(), isEmpty);
    d.dispose();
  });

  test('the month before can be closed, and a new month has nothing to wrap up', () async {
    clock = () => DateTime(2027, 1, 1, 9);
    final d = await load();
    expect(d.months.single.month, '2026-12');
    expect(d.months.single.due, isTrue);
    expect(d.wrap.value!.freshMonth, isTrue);
    expect(d.week.value!.budgets.every((b) => b.carry == 0), isTrue);
    await d.client.closeMonth('2026-12');
    await d.loadTidy();
    expect(d.tidy.value!.closing!.closed, isTrue);
    await d.client.closeMonth('2026-12', again: true);
    await d.loadTidy();
    expect(d.months.single.due, isTrue);
    d.dispose();
  });

  test('money in, bills by the month, moving money and asking the banks all work', () async {
    final d = await load();
    final c = d.client, before = await week(c);
    final gift = d.deposits.value!.first;
    await c.reallocate(gift, [DepositPart(categoryId: 'coffee', name: 'Coffee', amount: gift.amount)]);
    expect((await c.deposits()).first.parts.single.name, 'Coffee');
    expect((await week(c))['coffee']!.remainingThisWeek, before['coffee']!.remainingThisWeek + gift.amount);
    await c.setPace('gas', monthly: true);
    expect((await week(c))['gas']!.monthRemaining, before['gas']!.monthRemaining);
    await c.setPace('gas', monthly: false);
    expect((await week(c))['gas']!.remainingThisWeek, before['gas']!.remainingThisWeek);
    expect(await d.movedIt(), isNull);
    expect(d.checkingAlert, isFalse);
    expect(await d.sync(), isNull);
    d.sorter.update(d.inbox.value!.items);
    d.sorter.pick(const Choice.category('coffee', 'Coffee'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(d.sorter.problem, isNull);
    d.dispose();
  });

  test('the purchases of a budget add up to what it spent, and can be moved and covered', () async {
    for (var i = 0; i < 40; i++) {
      final day = DateTime(2027, 1, 20 + i, 9);
      clock = () => day;
      final c = demoClient();
      Future<void> addsUp() async {
        for (final b in (await week(c)).values) {
          final list = await c.purchases(b.id);
          expect(list.earlier, isEmpty);
          if (!b.monthly) expect(-list.thisWeek.fold(0, (s, p) => s + p.here), b.spentThisWeek, reason: '${b.name} on $day');
        }
      }

      await addsUp();
      final box = (await c.uncategorized()).items.firstWhere((t) => t.splitSuggestion != null);
      await c.split(box.id, box.splitSuggestion!.parts);
      await addsUp();
      for (final p in (await c.purchases('groceries')).items) {
        await c.movePurchase(p.id, was: p.parts, to: [DepositPart(categoryId: 'gifts', name: 'Gifts', amount: p.amount)]);
      }
      expect((await c.purchases('groceries')).items, isEmpty);
      await addsUp();
      final before = await week(c);
      final log = await c.moveBudget(from: 'gas', to: 'coffee', amount: 500);
      expect((await week(c))['coffee']!.remainingThisWeek, before['coffee']!.remainingThisWeek + 500);
      expect((await c.balancingLog()).last.names, ['Gas', 'Coffee']);
      await c.revertBalancing(log!);
      expect((await week(c))['gas']!.remainingThisWeek, before['gas']!.remainingThisWeek);
    }
  });

  test('what it does not know is an error, never a call to the outside', () async {
    await expectLater(DemoBridge().get(Uri.parse('https://example.com/other')).then((r) => r.statusCode), completion(404));
  });

  for (final (name, size, text) in const [('normal', Size(412, 915), 1.0), ('small phone, large text', Size(360, 640), 2.0)]) {
    testWidgets('every tab and page opens in the demo ($name)', (t) async {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: appTheme(Brightness.light),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: child!),
        home: HomeShell(client: demoClient()),
      ));
      await t.pumpAndSettle();
      for (final tab in ['Sort', 'Coming up', 'More']) {
        await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)));
        await t.pumpAndSettle();
        expect(find.text('Demo with made-up numbers').hitTestable(), findsOneWidget);
      }
      for (final page in ['Weekly wrap-up', 'Close the month', 'Money in', 'Bank accounts', 'Undo a past change', 'Settings']) {
        await t.scrollUntilVisible(find.text(page).hitTestable(), 100, scrollable: find.byType(Scrollable).hitTestable().first);
        await t.tap(find.text(page).hitTestable());
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: page);
        if (page == 'Settings') {
          await t.scrollUntilVisible(find.textContaining('You’re in the demo'), 100, scrollable: find.byType(Scrollable).hitTestable().first);
        }
        await t.pageBack();
        await t.pumpAndSettle();
      }
    });
  }
}
