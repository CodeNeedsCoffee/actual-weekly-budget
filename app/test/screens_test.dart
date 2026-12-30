import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:weekly_budget/data/app_data.dart';
import 'package:weekly_budget/data/cache.dart';
import 'package:weekly_budget/data/format.dart';
import 'package:weekly_budget/data/models.dart';
import 'package:weekly_budget/data/reminders.dart';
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
    for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
      await t.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, -150));
      await t.pumpAndSettle();
    }
    await t.tap(target.first);
    await t.pumpAndSettle();
  }

  Finder seen(String text) => find.textContaining(text).hitTestable();

  testWidgets('this week leads with what needs doing, then the budgets under their headings', (t) async {
    await start(t);
    expect(seen('Money left in 5 of 7 budgets'), findsOneWidget); // bills are not part of the week
    expect(seen(r'Wrap up last week: $45 over in 1 budget'), findsOneWidget);
    expect(seen('3 purchases to sort'), findsOneWidget);
    expect(seen('Checking by Dec 31'), findsOneWidget);
    expect(t.getTopLeft(find.text('Home')).dy, lessThan(t.getTopLeft(find.text('Rent')).dy));
    expect(seen('this month'), findsWidgets);
  });

  testWidgets('a heading folds its budgets away, still says what is over, and stays folded', (t) async {
    final cache = _Memory();
    await start(t, with_: FakeBridge(cache: cache));
    await tap(t, 'Home');
    expect(find.text('Rent'), findsNothing);
    expect(seen('1 over'), findsOneWidget);
    await tap(t, 'Food');
    expect(find.text('Groceries'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await start(t, with_: FakeBridge(cache: cache));
    expect(find.text('Rent'), findsNothing);
    await tap(t, 'Home');
    expect(find.text('Rent'), findsOneWidget);
  });

  testWidgets('the wrap-up covers it all, and can be undone', (t) async {
    await start(t);
    await tap(t, r'Wrap up last week: $45 over in 1 budget');
    expect(seen(r'Eating out was $45 over at the end of last week'), findsOneWidget);
    expect(seen(r'Starts this week with $105, as usual'), findsOneWidget);
    await tap(t, 'Yes, cover it all');
    expect(bridge.sent.single, '/wrap/apply {"to":"2026-12-19","moves":[{"fromId":"Groceries","toId":"Eating out","amount":4500}]}');
    expect(seen('Last week is covered'), findsOneWidget);
    await tap(t, 'Remind me every week');
    expect(reminders.repeating[Repeating.wrap]?.$1, DateTime(2026, 12, 27, 10));
    await tap(t, 'Undo');
    expect(bridge.sent.last, '/balancing/revert {"id":"wrap"}');
    expect(seen('Cover it?'), findsOneWidget);
  });

  testWidgets('only part of it can be covered, from any budget', (t) async {
    await start(t);
    await tap(t, r'Wrap up last week: $45 over in 1 budget');
    await tap(t, 'Change where it comes from');
    await t.enterText(find.byType(TextField).at(0), '15');
    await t.pumpAndSettle();
    expect(seen(r'Starts this week with $75, $30 less than usual'), findsOneWidget);
    await t.enterText(find.byType(TextField).at(1), '25');
    await t.pumpAndSettle();
    expect(seen('doesn’t have that much left'), findsOneWidget);
    await t.enterText(find.byType(TextField).at(1), '');
    await t.enterText(find.byType(TextField).at(0), '50');
    await t.pumpAndSettle();
    expect(seen(r'$5.00 more than it went over'), findsOneWidget);
    await t.enterText(find.byType(TextField).at(0), '15');
    await t.pumpAndSettle();
    await tap(t, 'Use these amounts');
    expect(seen(r'Starts this week with $127, $30 more than usual'), findsOneWidget);
    await tap(t, r'Yes, cover $15');
    expect(bridge.sent.single, contains('"amount":1500'));
    expect(seen(r'The other $30 comes off this week'), findsOneWidget);
    await tap(t, 'Cover more');
    expect(seen(r'was $30 over at the end of last week'), findsOneWidget);
  });

  testWidgets('leaving it carries both sides over', (t) async {
    await start(t);
    await tap(t, 'More');
    await tap(t, 'Weekly wrap-up');
    await tap(t, 'No, carry it all over');
    expect(bridge.sent.single, '/wrap/leave {"to":"2026-12-19"}');
    expect(seen('Eating out starts this week with less. Groceries and Gas start with more.'), findsOneWidget);
    await tap(t, 'Done');
    expect(seen('Last week was carried over'), findsOneWidget);
  });

  testWidgets('a failed wrap-up stays on the question and says so', (t) async {
    await start(t);
    await tap(t, r'Wrap up last week: $45 over in 1 budget');
    bridge.failWrites = true;
    await tap(t, 'Yes, cover it all');
    expect(seen('Can’t connect right now'), findsOneWidget);
    expect(seen('Cover it?'), findsOneWidget);
  });

  testWidgets('unsorted purchases of last week are pointed out first, and nothing over is no question', (t) async {
    await start(t, with_: FakeBridge()..unsorted = 2);
    await tap(t, r'Wrap up last week: $45 over in 1 budget');
    expect(seen('2 purchases from last week aren’t sorted yet'), findsOneWidget);
    await tap(t, 'Sort first');
    expect(seen('What was this for?'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await start(t, with_: FakeBridge()..nothingOver = true);
    expect(find.textContaining('Wrap up last week'), findsNothing);
    await tap(t, 'More');
    await tap(t, 'Weekly wrap-up');
    expect(seen(r'$45 more in Groceries and $20 more in Gas'), findsOneWidget);
  });

  testWidgets('a budget shows how its week came about, and can be counted by the month', (t) async {
    await start(t);
    await tap(t, 'Eating out');
    for (final line in ['A usual week', 'Over from earlier weeks', r'It is also $200 over from before']) {
      expect(seen(line), findsOneWidget, reason: line);
    }
    await tap(t, 'Count it by the month');
    expect(bridge.sent.single, '/budgets/Eating%20out/pace {"pace":"monthly"}');
  });

  testWidgets('both sides of a transfer are settled in one tap, and come back with undo', (t) async {
    await start(t, with_: FakeBridge()..transfers = true);
    await tap(t, '5 purchases to sort');
    expect(seen('looks like your own money moving'), findsOneWidget);
    await tap(t, 'Transfer to Rewards card');
    expect(bridge.sent.single, '/transactions/out/transfer {"otherId":"into"}');
    expect(seen('Saved as a transfer'), findsOneWidget);
    expect(seen('Corner Market'), findsOneWidget); // the other side is not asked about
    await tap(t, 'Undo');
    expect(bridge.sent.last, '/transactions/out/uncategorize {"transfer":true}');
    expect(seen('Card payment'), findsOneWidget);
    await tap(t, 'Skip for now');
    expect(seen('Payment received'), findsOneWidget);
    await tap(t, 'Transfer from Checking'); // its other side was skipped before
    expect(seen('Corner Market'), findsOneWidget);
    await tap(t, 'Skip for now');
    await tap(t, 'Skip for now');
    await tap(t, 'Skip for now');
    expect(seen('1 of 4 sorted'), findsOneWidget);
  });

  testWidgets('a payment whose statement has not come suggests waiting, and can still be filed', (t) async {
    await start(t, text: 1.6, size: const Size(360, 740), with_: FakeBridge()..rent = {'statement': {'state': 'waiting'}});
    await tap(t, '4 purchases to sort');
    await tap(t, 'Wait for the email');
    expect(bridge.sent, isEmpty);
    expect(seen('Corner Market'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await start(t, with_: FakeBridge()..rent = {'statement': {'state': 'waiting'}});
    await tap(t, '4 purchases to sort');
    expect(seen('hasn’t come yet'), findsOneWidget);
    await tap(t, 'Rent');
    expect(bridge.sent.single, startsWith('/transactions/rent/category'));
  });

  testWidgets('once the statement is here its split comes first, and another total is told', (t) async {
    final parts = [
      {'categoryId': 'Rent', 'amount': -200500},
      {'categoryId': 'Groceries', 'amount': -5500},
      {'categoryId': 'Shopping', 'amount': -4000},
    ];
    const label = r'Split Rent $2,005.00 + Groceries $55.00 + Shopping $40.00';
    await start(t, with_: FakeBridge()..rent = {'splitSuggestion': {'label': label, 'statement': true, 'parts': parts}});
    await tap(t, '4 purchases to sort');
    expect(find.text('Wait for the email'), findsNothing);
    expect(t.getTopLeft(find.text(label)).dy, lessThan(t.getTopLeft(find.text('Rent')).dy));
    await tap(t, label);
    expect(bridge.sent.single, contains('"amount":-200500'));
    expect(seen('Saved to 3 budgets'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await start(t, with_: FakeBridge()..rent = {'statement': {'state': 'differs', 'total': 211000}});
    await tap(t, '4 purchases to sort');
    expect(seen(r'The emailed statement says $2,110'), findsOneWidget);
    expect(find.text('Wait for the email'), findsNothing);
  });

  testWidgets('a transfer whose other side is missing asks for the account', (t) async {
    await start(t);
    await tap(t, '3 purchases to sort');
    await tap(t, 'It’s a transfer');
    expect(seen('Which account did it go to?'), findsOneWidget);
    expect(find.text('Checking'), findsNothing); // where it came from
    await tap(t, 'Rewards card');
    expect(bridge.sent.single, '/transactions/1/transfer {"accountId":"card"}');
  });

  testWidgets('the full list of budgets has the same headings', (t) async {
    await start(t);
    await tap(t, '3 purchases to sort');
    await tap(t, 'Something else');
    expect(seen('Food'), findsWidgets);
    await tap(t, 'Everyday');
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

  testWidgets('a deposit goes into several budgets with exact amounts, and comes back with undo', (t) async {
    await start(t);
    await tap(t, '3 purchases to sort');
    await tap(t, 'Skip for now');
    await tap(t, 'Skip for now');
    await tap(t, 'Split it');
    expect(seen(r'$18.99 still needs a place'), findsOneWidget);
    await tap(t, 'Add a budget');
    await tap(t, 'Groceries');
    await t.enterText(find.byType(TextField), '20');
    await t.pumpAndSettle();
    expect(seen(r'$1.01 more than came in'), findsOneWidget);
    await tap(t, 'Save'); // does nothing yet
    await t.enterText(find.byType(TextField), '10');
    await t.pumpAndSettle();
    await tap(t, 'Add a budget');
    expect(find.text('Groceries').hitTestable(), findsNothing); // each budget once
    await tap(t, 'Gas');
    await tap(t, 'Add a budget');
    await tap(t, 'Coffee'); // left empty: not used
    await t.tap(find.text('The rest').at(1));
    await t.pumpAndSettle();
    expect(seen('All of it has a place'), findsOneWidget);
    await tap(t, 'Save');
    expect(bridge.sent, ['/transactions/3/split {"parts":[{"categoryId":"Groceries","amount":1000},{"categoryId":"Gas","amount":899}]}']);
    expect(seen('Saved to Groceries and Gas'), findsOneWidget);
    await tap(t, 'Undo');
    expect(bridge.sent.last, '/transactions/3/uncategorize {"split":true}');
  });

  testWidgets('a sorted deposit can be split later, covering what a budget is over', (t) async {
    await start(t);
    await tap(t, 'More');
    await tap(t, 'Money in');
    expect(seen('Electric'), findsOneWidget);
    await tap(t, 'Transfer from friends');
    expect(seen('All of it has a place'), findsOneWidget);
    await t.enterText(find.byType(TextField), '100');
    await t.pumpAndSettle();
    await tap(t, 'Add a budget');
    await tap(t, 'Shopping');
    expect(seen(r'$382.15 over this month'), findsOneWidget);
    await t.tap(find.text('The rest').at(1)); // not enough to cover it
    await t.pumpAndSettle();
    await tap(t, 'Save');
    expect(bridge.sent, ['/deposits/v {"was":[{"categoryId":"Electric","amount":30000}],"parts":[{"categoryId":"Electric","amount":10000},{"categoryId":"Shopping","amount":20000}]}']);
    expect(seen(r'Electric $100.00, Shopping $200.00'), findsOneWidget);
    bridge.failWrites = true;
    await tap(t, 'Transfer from friends');
    await tap(t, 'Save');
    expect(seen('Can’t connect right now'), findsWidgets);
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
    await tap(t, 'Close the month');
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
    await tap(t, 'Close the month');
    await tap(t, 'Not now');
    await tap(t, 'Not now');
    expect(seen('Nothing changed'), findsOneWidget);
    expect(bridge.sent, isEmpty);
  });

  Map month(String m, {bool ended = true, bool due = true, int unsorted = 0}) => {'month': m, 'ended': ended, 'closed': null, 'due': due, 'unsorted': unsorted};

  testWidgets('on its last day the month can be closed, and opened again', (t) async {
    clock = () => DateTime(2026, 12, 31, 18);
    await start(t, with_: FakeBridge()
      ..date = '2026-12-31'
      ..months = [month('2026-12', ended: false), month('2026-11', due: false)]);
    expect(seen('Last day of December. January starts fresh tomorrow'), findsOneWidget);
    await tap(t, 'December ends today. Close it?');
    expect(find.text('Close December'), findsOneWidget);
    expect(seen('What you buy today still counts for December'), findsOneWidget);
    await tap(t, 'Not now');
    await tap(t, 'Not now');
    expect(seen('Ready to close December'), findsOneWidget);
    expect(bridge.sent, isEmpty);
    await t.tap(find.widgetWithText(FilledButton, 'Close December'));
    await t.pumpAndSettle();
    expect(bridge.sent, ['/months/close {"month":"2026-12"}']);
    expect(seen('December is closed'), findsOneWidget);
    expect(seen('January starts fresh tomorrow'), findsWidgets);
    await tap(t, 'Open it again');
    expect(bridge.sent.last, '/months/close {"month":"2026-12","again":true}');
    expect(seen('Question 1 of 2'), findsOneWidget);
    await tap(t, 'Yes, put it on Shopping');
    await tap(t, 'Not now');
    await t.tap(find.widgetWithText(FilledButton, 'Close December'));
    await t.pumpAndSettle();
    await tap(t, 'Undo');
    expect(bridge.sent.sublist(bridge.sent.length - 2), ['/months/close {"month":"2026-12","again":true}', '/balancing/revert {"id":"balancing"}']);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(seen('December ends today. Close it?'), findsOneWidget);
  });

  testWidgets('a month nobody closed waits in the next one, whose budgets start fresh', (t) async {
    clock = () => DateTime(2027, 1, 1, 9);
    await start(t, with_: FakeBridge()
      ..date = '2027-01-01'
      ..freshMonth = true
      ..nothingOver = true
      ..months = [month('2026-12', unsorted: 2)]);
    expect(seen('January started fresh. 1 day to go this week'), findsOneWidget);
    expect(seen('Wrap up last week'), findsNothing);
    await tap(t, 'Coffee');
    expect(seen('This week’s share, for 2 days'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, 'More');
    expect(seen('December: 2 quick questions'), findsOneWidget);
    await tap(t, 'Weekly wrap-up');
    expect(seen('Closing December, under More, settles that'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, 'This week');
    await t.drag(find.byType(Scrollable).hitTestable().first, const Offset(0, 2000));
    await t.pumpAndSettle();
    await tap(t, 'Close December when you’re ready');
    expect(seen('2 purchases from December aren’t sorted yet'), findsOneWidget);
    await tap(t, 'Sort first');
    expect(seen('What was this for?'), findsOneWidget);
  });

  testWidgets('a failed tidy-up step stays on the question and says so', (t) async {
    await start(t);
    await tap(t, 'More');
    await tap(t, 'Close the month');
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
    expect(seen('Money left in 5 of 7 budgets'), findsOneWidget);
    offline.down = false;
    await tap(t, 'Try again');
    expect(seen('These numbers are from'), findsNothing);
  });

  testWidgets('a budget lists its purchases, and a wrong one can be moved, split and put back', (t) async {
    await start(t);
    await tap(t, 'Eating out');
    await tap(t, 'See what it went to');
    expect(seen('Noodle House'), findsOneWidget);
    expect(seen('Lunch with Kim'), findsOneWidget);
    expect(seen(r'$23.75 spent'), findsOneWidget);
    expect(seen('Earlier this month'), findsOneWidget);
    await tap(t, 'Loan'); // tied to another account
    expect(seen('change it in Actual'), findsOneWidget);
    await tap(t, 'Noodle House');
    expect(seen('Now in Eating out.'), findsOneWidget);
    await tap(t, 'Coffee');
    expect(bridge.sent.last, '/purchases/p {"was":[{"categoryId":"Eating out","amount":-2375}],"parts":[{"categoryId":"Coffee","amount":-2375}]}');
    expect(seen('Moved to Coffee'), findsOneWidget);
    expect(seen('Noodle House'), findsNothing);
    await tap(t, 'Undo');
    expect(bridge.sent.last, '/purchases/p {"was":[{"categoryId":"Coffee","amount":-2375}],"parts":[{"categoryId":"Eating out","amount":-2375}]}');
    await tap(t, 'Noodle House');
    await tap(t, 'Split it');
    expect(seen(r'What was the $23.75 for?'), findsOneWidget);
    await t.enterText(find.byType(TextField), '20');
    await t.pumpAndSettle();
    await tap(t, 'Add a budget');
    await tap(t, 'Coffee');
    await t.tap(find.text('The rest').at(1));
    await t.pumpAndSettle();
    await tap(t, 'Save');
    expect(bridge.sent.last, endsWith('"parts":[{"categoryId":"Eating out","amount":-2000},{"categoryId":"Coffee","amount":-375}]}'));
    expect(seen(r'Part of $23.75'), findsOneWidget);
  });

  testWidgets('a move that fails says so and leaves the purchase', (t) async {
    await start(t);
    await tap(t, 'Eating out');
    await tap(t, 'See what it went to');
    await tap(t, 'Noodle House');
    bridge.failWrites = true;
    await tap(t, 'Coffee');
    expect(seen('Moved'), findsNothing);
    expect(find.text('Undo').hitTestable(), findsNothing);
    expect(seen('Noodle House'), findsOneWidget);
  });

  testWidgets('any purchase can be split while sorting', (t) async {
    await start(t);
    await tap(t, 'Sort');
    await tap(t, 'Split it');
    await t.enterText(find.byType(TextField), '60');
    await t.pumpAndSettle();
    await tap(t, 'Add a budget');
    await tap(t, 'Gas');
    await t.tap(find.text('The rest').at(1));
    await t.pumpAndSettle();
    await tap(t, 'Save');
    expect(bridge.sent, ['/transactions/1/split {"parts":[{"categoryId":"Groceries","amount":-6000},{"categoryId":"Gas","amount":-418}]}']);
  });

  testWidgets('others from the same shop follow in one tap, and one undo brings them back', (t) async {
    await start(t, with_: FakeBridge()..again = 2);
    await tap(t, 'Sort');
    expect(seen('Note:'), findsNothing);
    await tap(t, 'Groceries');
    expect(seen('Note: Party snacks'), findsOneWidget);
    await tap(t, 'Do the same for 2 more from Corner Market');
    expect([for (final s in bridge.sent) s.split(' ').first], ['/transactions/1/category', '/transactions/again0/category', '/transactions/again1/category']);
    expect(seen('Saved 2 to Groceries'), findsOneWidget);
    expect(seen('Big Box Store'), findsOneWidget);
    await tap(t, 'Undo');
    expect(bridge.sent.where((s) => s.contains('uncategorize')).length, 2);
    expect(seen('Note: Party snacks'), findsOneWidget);
    expect(seen('Saved to Groceries'), findsOneWidget);
  });

  testWidgets('what a price is missing can come from another budget', (t) async {
    await start(t);
    await tap(t, 'Can I afford it?');
    await t.enterText(find.byType(TextField), '10');
    await t.pumpAndSettle();
    await tap(t, 'Coffee');
    expect(seen('Yes, but'), findsOneWidget);
    await tap(t, r'Cover the missing $6.50');
    expect(find.text('Rent'), findsNothing);
    expect(find.text('Electric'), findsNothing); // bills are not asked
    await tap(t, 'Groceries');
    expect(seen(r'Groceries keeps $49 until Saturday'), findsOneWidget);
    await tap(t, r'Move $6.50');
    expect(bridge.sent.last, '/budgets/move {"fromId":"Groceries","toId":"Coffee","amount":650}');
    expect(seen(r'Moved $6.50 to Coffee'), findsOneWidget);
    await tap(t, 'Undo');
    expect(bridge.sent.last, '/balancing/revert {"id":"move"}');
    await t.enterText(find.byType(TextField), '900000');
    await t.pumpAndSettle();
    expect(seen('Cover the missing'), findsNothing); // nobody has that
  });

  testWidgets('reminders can be set for another day, and are kept', (t) async {
    final cache = _Memory();
    await start(t, with_: FakeBridge(cache: cache));
    await tap(t, 'More');
    await tap(t, 'Settings');
    await tap(t, 'Sort new purchases');
    expect(reminders.repeating[Repeating.sort], (DateTime(2026, 12, 23, 19), true));
    await tap(t, 'Every day');
    await t.tap(find.text('Tuesday').last);
    await t.pumpAndSettle();
    expect(reminders.repeating[Repeating.sort], (DateTime(2026, 12, 29, 19), false));
    await t.pumpWidget(const SizedBox());
    await start(t, with_: FakeBridge(cache: cache));
    expect(reminders.repeating[Repeating.sort], (DateTime(2026, 12, 29, 19), false));
    expect(reminders.repeating[Repeating.wrap], isNull);
    await tap(t, 'More');
    await tap(t, 'Settings');
    await tap(t, 'Sort new purchases');
    expect(reminders.repeating, isEmpty);
  });

  test('the reminder for the month comes on its last day, whatever its length', () {
    const p = ReminderPlan(on: true, day: ReminderPlan.monthEnd, minutes: 18 * 60);
    expect(p.next(DateTime(2026, 12, 30, 9)), DateTime(2026, 12, 31, 18));
    expect(p.next(DateTime(2026, 12, 31, 18, 1)), DateTime(2027, 1, 31, 18));
    expect(p.next(DateTime(2027, 1, 31, 19)), DateTime(2027, 2, 28, 18));
    expect(planWhen(p), 'The last day of the month around 6:00 PM');
  });

  test('what was saved before counts once the month has run out', () {
    final b = CategoryWeek(id: 'g', name: 'Gifts', group: 'x', allowance: 2000, spentThisWeek: 0, remainingThisWeek: 2000, monthRemaining: 5000, overspent: 0, usual: 2000, older: 9000, saved: 9000);
    expect([for (final c in [2000, 5000, 14000, 14001]) afford(c, b)], [Verdict.yes, Verdict.tight, Verdict.tight, Verdict.no]);
  });

  test('a Sunday reminder from an older version stays on, and the next time is right', () async {
    const sunday = ReminderPlan(day: 7, minutes: 600), daily = ReminderPlan(day: 0, minutes: 420);
    expect(sunday.next(DateTime(2026, 12, 27, 9)), DateTime(2026, 12, 27, 10));
    expect(sunday.next(DateTime(2026, 12, 27, 10)), DateTime(2027, 1, 3, 10));
    expect(daily.next(DateTime(2026, 12, 31, 8)), DateTime(2027, 1, 1, 7));
    final cache = _Memory(), b = FakeBridge(cache: cache), r = FakeReminders();
    await cache.put('${b.client.baseUrl}#phone', '{"closed":["Home"],"sundays":true}');
    final d = AppData(b.client, reminders: r);
    await d.loadAll();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.repeating[Repeating.wrap], (DateTime(2026, 12, 27, 10), false));
    expect(d.closed, {'Home'});
    d.dispose();
  });

  testWidgets('everything fits with very large text on a small phone', (t) async {
    await start(t, text: 2, size: const Size(360, 640));
    for (final tab in ['Sort', 'Coming up', 'More']) {
      await tap(t, tab);
    }
    await tap(t, 'Weekly wrap-up'); // an overflow anywhere fails the test
    await tap(t, 'Change where it comes from');
    await tap(t, 'Use these amounts');
    await tap(t, 'Yes, cover it all');
    await tap(t, 'Done');
    await tap(t, 'Close the month');
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, 'Money in');
    await tap(t, 'Transfer from friends');
    await tap(t, 'Add a budget');
    await tap(t, 'Shopping');
    for (var i = 0; i < 2; i++) {
      await t.pageBack();
      await t.pumpAndSettle();
    }
    await tap(t, 'Settings');
    await tap(t, 'Sort new purchases');
    await t.pageBack();
    await t.pumpAndSettle();
    await tap(t, 'This week');
    await tap(t, 'Eating out');
    await tap(t, 'See what it went to');
    await tap(t, 'Noodle House');
    await tap(t, 'Split it');
    for (var i = 0; i < 4; i++) {
      await t.pageBack();
      await t.pumpAndSettle();
    }
    await tap(t, 'Can I afford it?');
    await t.enterText(find.byType(TextField), '10');
    await t.pumpAndSettle();
    await tap(t, 'Coffee');
    await t.ensureVisible(find.text(r'Cover the missing $6.50')); // the answer scrolls by itself
    await t.pumpAndSettle();
    await tap(t, r'Cover the missing $6.50');
    await tap(t, 'Groceries');
    await tap(t, r'Move $6.50');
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

  testWidgets('money the other person moved shows their name and drops this phone’s reminder', (t) async {
    await start(t);
    await tap(t, 'Coming up');
    await tap(t, 'Remind me');
    expect(reminders.at, isNotNull);
    bridge.moved = {'amount': 9000000, 'at': '2026-12-23T07:00:00', 'by': 'Ben'};
    clock = () => DateTime(2026, 12, 23, 8, 2);
    await tap(t, 'This week'); // two minutes later, so everything is read again
    await tap(t, 'Coming up');
    expect(find.textContaining('Ben moved'), findsOneWidget);
    expect(find.text('I moved it'), findsNothing);
    expect(reminders.at, isNull);
  });

  testWidgets('saying it was moved needs the server, so the other person hears about it', (t) async {
    await start(t);
    await tap(t, 'Coming up');
    bridge.failWrites = true;
    await tap(t, 'I moved it');
    expect(find.textContaining('Nice, you moved'), findsNothing);
    expect(find.textContaining('Can’t connect'), findsOneWidget);
  });

  testWidgets('every page can be refreshed, by pulling and with a button', (t) async {
    await start(t);
    Future<void> check(String page) async {
      expect(find.byTooltip('Refresh').hitTestable(), findsOneWidget, reason: page);
      if (page == 'Can I afford it?') return;
      final before = bridge.reads;
      await t.fling(find.byType(Scrollable).hitTestable().first, const Offset(0, 400), 1200);
      await t.pumpAndSettle();
      expect(bridge.reads, greaterThan(before), reason: page);
    }

    await check('This week');
    await tap(t, 'Can I afford it?');
    await check('Can I afford it?');
    await t.pageBack();
    await t.pumpAndSettle();
    for (final page in ['Sort', 'Coming up', 'More']) {
      await tap(t, page);
      await check(page);
    }
    for (final page in ['Weekly wrap-up', 'Close the month', 'Bank accounts', 'Undo a past change']) {
      await tap(t, page);
      await check(page);
      await t.pageBack();
      await t.pumpAndSettle();
    }
  });

  testWidgets('an open app picks up the other person’s changes by itself, and rests in the background', (t) async {
    await start(t);
    final before = bridge.reads;
    clock = () => DateTime(2026, 12, 23, 8, 1);
    await t.pump(const Duration(minutes: 1));
    expect(find.text('Checking for changes…'), findsNothing);
    await t.pumpAndSettle();
    final after = bridge.reads;
    expect(after, greaterThan(before));
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    clock = () => DateTime(2026, 12, 23, 9);
    await t.pump(const Duration(minutes: 5));
    expect(bridge.reads, after);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await t.pumpAndSettle();
    expect(bridge.reads, greaterThan(after));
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
