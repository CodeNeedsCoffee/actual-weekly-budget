import { test } from 'node:test';
import assert from 'node:assert/strict';
import { forecast, payoffAdvice, worstCase } from '../src/forecast.js';

const monthly = (start) => ({ start, frequency: 'monthly', patterns: [], endMode: 'never' });

test('worst case: approx widens outflows, between takes the larger bill', () => {
  assert.equal(worstCase(-10000, 'isapprox'), -10750);
  assert.equal(worstCase(10000, 'isapprox'), 9250);
  assert.equal(worstCase({ num1: -1500, num2: -5400 }, 'isbetween'), -5400);
  assert.equal(worstCase(-2500, 'is'), -2500);
});

const base = {
  today: '2026-11-24',
  days: 14,
  checkingBalance: 800000,
  savingsBalance: 200000,
  checkingId: 'chk',
  buffer: 100000,
};

test('bills on checking reduce the balance; card schedules are reported separately', () => {
  const fc = forecast({
    ...base,
    schedules: [
      { id: 's1', name: 'Rent', accountId: 'chk', amount: -330000, op: 'is', dateCfg: monthly('2026-12-01'), nextDate: '2026-12-01' },
      { id: 's2', name: 'Streaming', accountId: 'card', amount: -1400, op: 'is', dateCfg: monthly('2026-12-08'), nextDate: '2026-12-08' },
    ],
  });
  assert.equal(fc.path.at(-1).balanceWithout, 800000 - 330000);
  assert.equal(fc.cardTotal, -1400);
  assert.equal(fc.cardItems.length, 1);
  assert.equal(fc.status, 'ok');
});

test('income is excluded from the without-income line, and a bounce is flagged with a savings fix', () => {
  const fc = forecast({
    ...base,
    checkingBalance: 400000,
    schedules: [
      { id: 's1', name: 'Rent', accountId: 'chk', amount: -330000, op: 'is', dateCfg: monthly('2026-12-01'), nextDate: '2026-12-01' },
      { id: 's2', name: 'Car', accountId: 'chk', amount: -90000, op: 'is', dateCfg: monthly('2026-12-06'), nextDate: '2026-12-06' },
    ],
    adjustments: { items: [{ name: 'Payroll', amount: 360000, dayOfMonth: [28] }] },
  });
  assert.equal(fc.status, 'bounce');
  assert.equal(fc.lowWithoutIncome.amount, 400000 - 330000 - 90000);
  assert.ok(fc.lowWithIncome.amount > fc.lowWithoutIncome.amount);
  assert.equal(fc.fix.moveFromSavings, 100000 + 20000);
  assert.equal(fc.fix.before, '2026-12-01'); // rent already leaves less than the buffer
  assert.equal(fc.fix.stillShort, 0);
});

test('an overdue schedule lands on today and already-posted occurrences are skipped', () => {
  const fc = forecast({
    ...base,
    schedules: [{ id: 's', name: 'Weekly', accountId: 'chk', amount: -5000, op: 'is', dateCfg: { start: '2026-11-17', frequency: 'weekly', interval: 1, patterns: [], endMode: 'never' }, nextDate: '2026-11-24' }],
  });
  assert.equal(fc.path[0].items.length, 1); // today
  assert.equal(fc.path.filter((p) => p.items.length).length, 3); // 11-24, 12-01, 12-08
});

test('variable daily spending and unsupported patterns', () => {
  const fc = forecast({
    ...base,
    days: 2,
    schedules: [{ id: 'w', name: 'Odd', accountId: 'chk', amount: -100, op: 'is', dateCfg: { start: '2026-11-01', frequency: 'monthly', patterns: [{ value: 'MO', type: 'MO' }], endMode: 'never' }, nextDate: '2026-12-01' }],
    adjustments: { variablePerDay: 5000 },
  });
  assert.equal(fc.path.at(-1).balanceWithout, 800000 - 2 * 5000);
  assert.equal(fc.warnings.length, 1);
});

test('expected mode uses stated amounts and range midpoints', () => {
  assert.equal(worstCase(-10000, 'isapprox', 'expected'), -10000);
  assert.equal(worstCase({ num1: -1500, num2: -5500 }, 'isbetween', 'expected'), -3500);
});

test('payoff advice: safeNow survives a late paycheck, safeTotal assumes it arrives', () => {
  const input = {
    ...base,
    schedules: [{ id: 's1', name: 'Rent', accountId: 'chk', amount: -330000, op: 'is', dateCfg: monthly('2026-12-01'), nextDate: '2026-12-01' }],
    adjustments: { items: [{ name: 'Payroll', amount: 360000, dayOfMonth: [28] }] },
    amountMode: 'expected',
  };
  const onTime = forecast(input);
  const late = forecast({ ...input, incomeDelayDays: 7 });
  const a = payoffAdvice(onTime, late, 5000000);
  // late payroll lands 12-05, after rent on 12-01: low = 800000 - 330000 = 470000 -> room 370000
  assert.equal(a.safeNow, 370000);
  assert.ok(a.safeTotal >= a.safeNow);
  assert.equal(a.afterIncome, a.safeTotal - a.safeNow);
  assert.equal(payoffAdvice(onTime, late, 20000).safeNow, 20000); // capped at what is owed
  assert.equal(payoffAdvice(onTime, late, 5000000).horizonDays, 14);
});

test('a bill with no account counts against Checking; income with no account is left out; both warn', () => {
  const s = (name, amount) => ({ id: name, name, accountId: null, amount, op: 'is', dateCfg: '2026-12-01', nextDate: '2026-12-01' });
  const fc = forecast({ ...base, checkingBalance: 200000, schedules: [s('Rent', -180000), s('Bonus', 500000)] });
  assert.equal(fc.status, 'tight');
  assert.equal(fc.lowWithoutIncome.amount, 20000);
  assert.equal(fc.path.at(-1).balanceWith, 20000);
  assert.equal(fc.cardTotal, 0);
  assert.equal(fc.warnings.length, 2);
});

test('the savings move is due before the first day under the buffer, not the lowest one', () => {
  const bill = (id, day, amount) => ({ id, name: id, accountId: 'chk', amount, op: 'is', dateCfg: day, nextDate: day, completed: false });
  const fc = forecast({ today: '2026-12-01', checkingBalance: 150000, savingsBalance: 900000, checkingId: 'chk', schedules: [bill('a', '2026-12-03', -100000), bill('b', '2026-12-10', -20000)] });
  assert.equal(fc.lowWithoutIncome.date, '2026-12-10');
  assert.equal(fc.fix.before, '2026-12-03');
  assert.equal(fc.fix.moveFromSavings, 70000);
});

test('an estimate can repeat every two weeks, and an old pay day can end', () => {
  const items = [
    { name: 'Old pay', amount: 210000, dayOfMonth: [13, 30], until: '2026-12-31' },
    { name: 'New pay', amount: 180000, everyDays: 14, from: '2027-01-06' },
  ];
  const paid = (today, days) => forecast({ ...base, today, days, schedules: [], adjustments: { items } }).path.flatMap((d) => d.items.map((i) => `${d.date} ${i.name}`));
  assert.deepEqual(paid('2026-12-28', 31), ['2026-12-30 Old pay', '2027-01-06 New pay', '2027-01-20 New pay']);
  assert.deepEqual(paid('2027-03-30', 31), ['2027-03-31 New pay', '2027-04-14 New pay', '2027-04-28 New pay']); // over the clock change
  assert.throws(() => forecast({ ...base, schedules: [], adjustments: { items: [{ name: 'x', amount: 1, everyDays: 14 }] } }));
});

test('the careful line has pay a week late, so a warning means a late paycheck really hurts', () => {
  const rent = { id: 's1', name: 'Rent', accountId: 'chk', amount: -330000, op: 'is', dateCfg: monthly('2026-12-01'), nextDate: '2026-12-01' };
  const car = { ...rent, id: 's2', name: 'Car', amount: -90000, dateCfg: monthly('2026-12-06'), nextDate: '2026-12-06' };
  const input = { ...base, lateDays: 7, schedules: [rent, car], adjustments: { items: [{ name: 'Pay', amount: 300000, dayOfMonth: [28] }] } };
  const fine = forecast({ ...input, checkingBalance: 450000 }); // 1,200 after rent, and pay is there by Dec 5
  assert.deepEqual([fine.status, fine.fix, fine.lowWithoutIncome], ['ok', null, { date: '2026-12-01', amount: 120000 }]);
  assert.equal(fine.path.at(-1).balanceWithout, fine.path.at(-1).balanceWith);
  const short = forecast({ ...input, checkingBalance: 400000 });
  assert.deepEqual([short.status, short.fix.moveFromSavings, short.fix.before], ['tight', 30000, '2026-12-01']);
  // Pay that would come after the last day, when late, is not counted.
  assert.equal(forecast({ ...input, checkingBalance: 450000, adjustments: { items: [{ name: 'Pay', amount: 300000, dayOfMonth: [5] }] } }).status, 'tight');
});

test('a paycheck stays expected until it lands, and is not counted twice', () => {
  const pay = { name: 'Pay', amount: 300000, dayOfMonth: [28], payee: 'Acme' };
  const got = (today, deposits = [], more = {}) => {
    const fc = forecast({ ...base, today, days: 10, lateDays: 7, schedules: [], deposits, adjustments: { items: [{ ...pay, ...more }] } });
    return fc.path.flatMap((d) => d.items.map((i) => d.date));
  };
  const dep = (date, amount = 310000, payee = 'ACME INC PAYROLL', accountId = 'chk') => ({ date, amount, payee, accountId });
  assert.deepEqual(got('2026-11-28'), ['2026-11-29']); // payday, nothing yet
  assert.deepEqual(got('2026-12-05'), ['2026-12-06']); // a week late
  assert.deepEqual(got('2026-12-06'), []); // not coming any more
  assert.deepEqual(got('2026-11-28', [dep('2026-11-28')]), []);
  assert.deepEqual(got('2026-11-26', [dep('2026-11-26')]), []); // early
  for (const other of [dep('2026-11-28', 5000), dep('2026-11-28', 310000, 'Someone'), dep('2026-11-28', 310000, 'Acme', 'sav'), dep('2026-11-14')]) assert.deepEqual(got('2026-11-28', [other]), ['2026-11-29']);
  assert.deepEqual(got('2026-11-28', [], { payee: undefined }), []); // without a payee it is as before
});
