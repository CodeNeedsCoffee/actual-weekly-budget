import 'package:flutter_test/flutter_test.dart';
import 'package:weekly_budget/data/format.dart';
import 'package:weekly_budget/data/models.dart';

CategoryWeek budget({int allowance = 0, int spent = 0, int month = 0}) => CategoryWeek(
    id: 'b', name: 'B', group: 'G', allowance: allowance, spentThisWeek: spent, remainingThisWeek: allowance - spent, monthRemaining: month, overspent: month < 0 ? -month : 0, usual: 0);

void main() {
  setUp(() => clock = () => DateTime(2026, 12, 23, 8));
  tearDown(() => clock = DateTime.now);

  test('money formats cents with separators and sign', () {
    expect(money(123456), '\$1,234.56');
    expect(money(-5), '-\$0.05');
    expect(money(0), '\$0.00');
  });

  test('whole dollars never promise more than there is, or hide what is over', () {
    expect(dollars(1199), '\$11');
    expect(dollarsUp(-6401), '\$65');
    expect(dollarsUp(6400), '\$64');
    expect(dollarsUp(123456700), '\$1,234,567');
  });

  test('parseCents accepts common inputs and rejects junk', () {
    expect(parseCents('12.5'), 1250);
    expect(parseCents('\$1,200'), 120000);
    expect(parseCents('0.07'), 7);
    expect(parseCents('12.'), 1200); // half way through typing 12.50
    expect(parseCents('.5'), 50);
    for (final bad in ['abc', '1.234', '', '.', '1.2.3']) {
      expect(parseCents(bad), isNull, reason: bad);
    }
  });

  test('days are named the way people say them', () {
    DateTime d(int month, int day, [int year = 2026]) => DateTime(year, month, day);
    expect([for (final x in [d(12, 23), d(12, 24), d(12, 26), d(12, 30), d(1, 1, 2027)]) shortDay(x)], ['Today', 'Tomorrow', 'Sat', 'Wed, Dec 30', 'Fri, Jan 1']);
    expect([for (final x in [d(12, 23), d(12, 22), d(12, 21), d(12, 12)]) pastDay(x)], ['Today', 'Yesterday', 'Monday', 'Dec 12']);
    expect(savedWhen(DateTime(2026, 12, 23, 7, 10)), '7:10 AM today');
    expect(savedWhen(DateTime(2026, 12, 22, 12, 5)), 'yesterday at 12:05 PM');
  });

  test('shop names lose the bank noise', () {
    expect(shopName('SQ *CORNER MARKET #0412'), 'Corner Market');
    expect(shopName('TST* BLUE-DOOR CAFE'), 'Blue-Door Cafe');
    expect(shopName("Joe's Diner"), "Joe's Diner");
    expect(shopName('POSTAL SERVICE'), 'Postal Service'); // starts with a prefix, but is not one
    expect(shopName('#1234'), '#1234');
    expect(shopName(' '), 'Unknown shop');
  });

  test('afford gives the same answers as the bridge', () {
    final b = budget(allowance: 7000, spent: 1000, month: 8000);
    expect([for (final c in [6000, 6001, 8000, 8001]) afford(c, b)], [Verdict.yes, Verdict.tight, Verdict.tight, Verdict.no]);
    expect(afford(1, budget(month: -500)), Verdict.no);
  });

  test('a week ends on Saturday, or with the month', () {
    WeekView w(String date) => WeekView.fromJson({'date': date, 'categories': <dynamic>[]});
    expect(w('2026-12-23').end, DateTime(2026, 12, 26));
    expect(w('2026-12-26').end, DateTime(2026, 12, 26));
    expect(w('2026-12-20').end, DateTime(2026, 12, 26)); // Sunday starts it
    expect(w('2026-12-29').end, DateTime(2026, 12, 31));
    expect([w('2026-12-23').endsMonth, w('2026-12-29').endsMonth], [false, true]);
  });

  test('a note is shown only when it says more than the shop', () {
    expect(usefulNote('', 'SHOP'), isNull);
    expect(usefulNote('SQ CORNER MARKET 0412', 'SQ *CORNER MARKET #0412'), isNull);
    expect(usefulNote('  Movie\n tickets ', 'PAYMENT APP 4471'), 'Movie tickets');
  });
}
