import { test } from 'node:test';
import assert from 'node:assert/strict';
import { weekBounds, monthBounds, weeklyPosition, localDate } from '../src/weekly.js';

test('weeks start on Sunday', () => {
  assert.deepEqual(weekBounds('2026-11-23'), { start: '2026-11-22', end: '2026-11-28' }); // a Monday
  assert.deepEqual(weekBounds('2026-11-22'), { start: '2026-11-22', end: '2026-11-28' }); // the Sunday
  assert.deepEqual(weekBounds('2026-11-28'), { start: '2026-11-22', end: '2026-11-28' }); // the Saturday
});

test('month bounds', () => {
  assert.deepEqual(monthBounds('2026-02-10'), { start: '2026-02-01', end: '2026-02-28' });
});

// November 2026 has 30 days, so a budget of $300 is $10 a day. Weeks: Nov 1-7, 8-14, 15-21, 22-28, 29-30.
const nov = (o) => {
  const { before = 0, thisWeek = 0, budgeted = 30000, rolledIn = 0 } = o;
  const spent = before + thisWeek;
  return weeklyPosition({ today: '2026-11-10', budgeted, spent, balance: rolledIn + budgeted + spent, before, thisWeek, ...o });
};

test('a week starts from its usual share, plus or minus all of what earlier weeks left', () => {
  assert.equal(nov({ before: -7000 }).allowance, 7000); // spent exactly the usual first week
  const over = nov({ before: -11500, thisWeek: -1000 });
  assert.deepEqual([over.usual, over.carry, over.allowance, over.remainingThisWeek], [7000, -4500, 2500, 1500]);
  assert.equal(nov({ before: -2500 }).allowance, 11500);
});

test('a wrap-up settles the difference without changing what a usual week is', () => {
  // $45 over, and $45 (or $15) of another budget was moved in: this month's budget is higher by that much.
  const all = nov({ before: -11500, budgeted: 34500, moved: 4500 });
  assert.deepEqual([all.usual, all.carry, all.allowance], [7000, 0, 7000]);
  const some = nov({ before: -11500, budgeted: 31500, moved: 1500 });
  assert.deepEqual([some.usual, some.carry, some.allowance], [7000, -3000, 4000]);
  const giver = nov({ before: -2500, budgeted: 28500, moved: -1500 });
  assert.deepEqual([giver.usual, giver.carry, giver.allowance], [7000, 3000, 10000]);
});

test('the weeks add up to the month, whatever the rounding', () => {
  const days = ['2026-12-01', '2026-12-06', '2026-12-13', '2026-12-20', '2026-12-27'];
  const usual = days.map((today) => weeklyPosition({ today, budgeted: 10001, balance: 10001, spent: 0, before: 0, thisWeek: 0 }).usual);
  assert.equal(usual.reduce((a, b) => a + b), 10001);
});

test('a finished month hands its difference on, but only what Actual rolled over', () => {
  const dec = (rolledIn, earlier) => weeklyPosition({ today: '2026-12-02', budgeted: 31000, balance: rolledIn + 31000, spent: 0, before: 0, thisWeek: 0, earlier });
  const november = { budgeted: 30000, spent: -34500, rolledIn: 0 };
  assert.equal(dec(-4500, [november]).carry, -4500);
  assert.equal(dec(0, [november]).carry, 0); // rolling over is off for this budget
  // Debt from before the weekly budgets stays out of the week, and does not say the month is spent.
  const old = dec(-204500, [{ ...november, rolledIn: -200000 }]);
  assert.deepEqual([old.carry, old.older, old.monthRemaining, old.overspent], [-4500, -200000, 26500, 0]);
  // The monthly tidy-up paid all of it off by raising November: that is no extra money for this week.
  assert.equal(dec(0, [{ budgeted: 234500, spent: -34500, rolledIn: -200000 }]).carry, 0);
});

test('money saved up before counts for the month, not for the week', () => {
  const p = nov({ before: -7000, rolledIn: 50000 });
  assert.deepEqual([p.allowance, p.older, p.monthRemaining], [7000, 50000, 73000]);
});

test('a bill is counted by the month', () => {
  const p = nov({ before: -20000, pace: 'monthly' });
  assert.deepEqual([p.usual, p.carry, p.remainingThisWeek], [0, 0, 10000]);
  assert.equal(nov({ before: -30000, pace: 'monthly' }).allowance, 0);
});

test('a refund this week adds to what is left', () => {
  const p = nov({ before: -7000, thisWeek: 500 });
  assert.deepEqual([p.spentThisWeek, p.remainingThisWeek, p.allowance], [0, 7500, 7500]);
});

test('the local date follows the time zone, not UTC', () => {
  const evening = Date.UTC(2026, 11, 1, 2, 30); // 2026-12-01 02:30 UTC is still 30 November in New York
  assert.equal(localDate(evening, 'America/New_York'), '2026-11-30');
  assert.equal(localDate(evening, 'UTC'), '2026-12-01');
});
