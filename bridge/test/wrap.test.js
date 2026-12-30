import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { buildApp } from '../src/app.js';
import { createLog } from '../src/balancing_log.js';
import { createHousehold } from '../src/household.js';

// A small budget that behaves like Actual. Everyday budgets are $310 for December: $10 a day, $70 a week.
function household({ today = '2026-12-07', log } = {}) {
  const budgets = {
    '2026-12': { food: 31000, out: 31000, fun: 31000, sav: 20000, rent: 100000 },
    '2027-01': { food: 31000, out: 31000, fun: 31000, sav: 20000, rent: 100000 },
  };
  const names = { food: ['Groceries', 'Food'], out: ['Eating out', 'Food'], fun: ['Fun', 'Free'], sav: ['Savings', 'Goals'], rent: ['Rent', 'Bills'] };
  const spending = []; // [date, id, cents]
  const spent = (id, from, to) => -spending.filter(([d, c]) => c === id && d >= from && d <= to).reduce((s, x) => s + x[2], 0);
  const world = { today, failOn: null };
  const month = (m, id) => {
    const rolledIn = m === '2027-01' ? month('2026-12', id).balance : 0;
    const s = spent(id, `${m}-01`, `${m}-31`);
    return { budgeted: budgets[m][id], spent: s, rolledIn, balance: rolledIn + budgets[m][id] + s };
  };
  const actual = {
    today: () => world.today,
    listCategories: async () => Object.entries(names).map(([id, [name, group]]) => ({ id, name, group, isIncome: false })),
    uncategorized: async () => [{ id: 't', date: '2026-12-04', amount: -100, payee: 'x', account: 'a' }],
    categories: async (day) => {
      const m = day.slice(0, 7);
      const sunday = new Date(Date.parse(day) - new Date(day).getUTCDay() * 86400000).toISOString().slice(0, 10);
      const from = sunday > `${m}-01` ? sunday : `${m}-01`;
      return Object.entries(names).map(([id, [name, group]]) => {
        const week = spent(id, from, day);
        return { id, name, group, ...month(m, id), before: month(m, id).spent - week, thisWeek: week };
      });
    },
    balancingMonths: async (months) => months.map((m) => ({ month: m, surplus: 0, cats: Object.keys(names).map((id) => ({ id, name: names[id][0], carryover: true, ...month(m, id) })) })),
    setBudget: async (m, id, cents) => {
      if (world.failOn === id) { world.failOn = null; throw new Error('no'); }
      budgets[m][id] = cents;
    },
  };
  const home = createHousehold();
  const app = buildApp({ token: 'tok', actual, household: home, balancingLog: log ?? createLog(join(mkdtempSync(join(tmpdir(), 'wrap-')), 'log.json')) });
  const call = async (method, url, payload) => {
    const r = await app.inject({ method, url, headers: { authorization: 'Bearer tok' }, payload });
    return { status: r.statusCode, ...r.json() };
  };
  const week = async () => Object.fromEntries((await call('GET', '/weekly')).categories.map((c) => [c.id, c.allowance]));
  return { world, budgets, spending, call, week, home };
}

// Last week (Dec 1 to 5, $50 each): Eating out $45 over, Groceries $45 left.
const example = (h) => h.spending.push(['2026-12-03', 'out', 9500], ['2026-12-03', 'food', 500], ['2026-12-03', 'fun', 5000]);

test('covering it all puts both budgets back on their usual week', async () => {
  const h = household();
  example(h);
  const wrap = await h.call('GET', '/wrap');
  assert.deepEqual([wrap.from, wrap.to, wrap.unsorted, wrap.decision], ['2026-12-01', '2026-12-05', 1, null]);
  assert.deepEqual(wrap.over, [{ id: 'out', name: 'Eating out', amount: 4500, usual: 7000 }]);
  assert.deepEqual(wrap.left.map((l) => [l.id, l.amount, l.savings]), [['food', 4500, false], ['sav', 20000, true]]);
  assert.deepEqual(wrap.suggested, [{ fromId: 'food', toId: 'out', amount: 4500 }]);
  const r = await h.call('POST', '/wrap/apply', { to: wrap.to, moves: wrap.suggested });
  assert.equal(r.status, 200);
  const w = await h.week();
  assert.deepEqual([w.out, w.food, w.fun], [7000, 7000, 7000]);
  assert.equal((await h.call('GET', '/wrap')).decision.how, 'moved');
  // The next week still counts from the usual amount.
  h.spending.push(['2026-12-08', 'out', 7000]);
  h.world.today = '2026-12-14';
  assert.equal((await h.week()).out, 7000);
  assert.equal((await h.call('GET', '/wrap')).decision, null);
});

test('leaving it takes it off the next week, in full', async () => {
  const h = household();
  example(h);
  assert.equal((await h.call('POST', '/wrap/leave', { to: '2026-12-05' })).status, 200);
  const w = await h.week();
  assert.deepEqual([w.out, w.food], [2500, 11500]);
  assert.equal((await h.call('GET', '/wrap')).decision.how, 'left');
  await h.call('POST', '/wrap/leave', { to: '2026-12-05', again: true });
  assert.equal((await h.call('GET', '/wrap')).decision, null);
});

test('covering $15 of the $45 leaves $30 less in one and $30 more in the other', async () => {
  const h = household();
  example(h);
  await h.call('POST', '/wrap/apply', { to: '2026-12-05', moves: [{ fromId: 'food', toId: 'out', amount: 1500 }] });
  const w = await h.week();
  assert.deepEqual([w.out, w.food], [4000, 10000]);
});

test('two sources can share it, and Savings only when it is picked', async () => {
  const h = household();
  example(h);
  await h.call('POST', '/wrap/apply', { to: '2026-12-05', moves: [{ fromId: 'food', toId: 'out', amount: 1500 }, { fromId: 'sav', toId: 'out', amount: 3000 }] });
  const w = await h.week();
  assert.deepEqual([w.out, w.food, w.sav], [7000, 10000, 17000]);
});

test('undo gives back what was moved, also after a later change', async () => {
  const h = household();
  example(h);
  const before = structuredClone(h.budgets);
  const { logId } = await h.call('POST', '/wrap/apply', { to: '2026-12-05', moves: [{ fromId: 'food', toId: 'out', amount: 4500 }] });
  h.budgets['2026-12'].food += 1000; // someone raised it in Actual
  assert.equal((await h.call('POST', '/balancing/revert', { id: logId })).ok, true);
  assert.deepEqual([h.budgets['2026-12'].food, h.budgets['2026-12'].out], [before['2026-12'].food + 1000, before['2026-12'].out]);
  assert.equal((await h.call('GET', '/wrap')).decision, null);
});

test('moves that no longer fit are refused, and a failed one changes nothing', async () => {
  const h = household();
  example(h);
  const apply = (moves, to = '2026-12-05') => h.call('POST', '/wrap/apply', { to, moves });
  const before = structuredClone(h.budgets);
  assert.equal((await apply([{ fromId: 'food', toId: 'out', amount: 4501 }])).status, 409);
  assert.equal((await apply([{ fromId: 'fun', toId: 'out', amount: 100 }])).status, 409);
  assert.equal((await apply([{ fromId: 'rent', toId: 'out', amount: 100 }])).status, 409);
  assert.equal((await apply([{ fromId: 'food', toId: 'out', amount: -5 }])).status, 409);
  assert.equal((await apply([{ fromId: 'food', toId: 'out', amount: 100 }], '2026-11-28')).status, 409);
  assert.equal((await apply([])).status, 400);
  h.world.failOn = 'food';
  assert.equal((await apply([{ fromId: 'food', toId: 'out', amount: 4500 }])).status, 500);
  assert.deepEqual(h.budgets, before);
  assert.equal((await h.call('GET', '/wrap')).decision, null);
});

test('a new month starts fresh, with nothing to wrap up in its first week', async () => {
  const h = household({ today: '2027-01-01' });
  h.spending.push(['2026-12-30', 'out', 35500], ['2026-12-30', 'food', 26500], ['2026-12-30', 'rent', 90000]);
  const w = await h.week();
  assert.deepEqual([w.out, w.food, w.fun, w.rent], [2000, 2000, 2000, 100000]);
  const wrap = await h.call('GET', '/wrap');
  assert.deepEqual([wrap.freshMonth, wrap.over, wrap.left, wrap.decision], [true, [], [], null]);
  h.world.today = '2027-01-04'; // the first whole week has January's short one behind it
  h.spending.push(['2027-01-02', 'out', 2500]);
  assert.deepEqual((await h.call('GET', '/wrap')).over.map((o) => [o.id, o.amount]), [['out', 500]]);
});

test('a month can be closed on its last day and all through the next month', async () => {
  const h = household({ today: '2026-12-30' });
  const months = async () => (await h.call('GET', '/months')).months;
  const close = (month, more) => h.call('POST', '/months/close', { month, ...more });
  // Used for the first time in December, so nobody is asked about November.
  assert.deepEqual((await months()).map((m) => [m.month, m.ended, m.due]), [['2026-11', true, false]]);
  assert.equal((await close('2026-12')).status, 409);

  h.world.today = '2026-12-31';
  assert.deepEqual((await months()).map((m) => [m.month, m.ended, m.due, m.unsorted]), [['2026-12', false, true, 1], ['2026-11', true, false, 0]]);
  for (const day of ['2027-01-01', '2027-01-18']) {
    h.world.today = day;
    assert.deepEqual((await months()).map((m) => [m.month, m.ended, m.due]), [['2026-12', true, true]]);
  }
  h.world.today = '2027-01-31';
  assert.deepEqual((await months()).map((m) => [m.month, m.due]), [['2027-01', true], ['2026-12', true]]);

  assert.equal((await close('2026-12')).status, 200);
  assert.deepEqual((await months()).map((m) => [m.month, m.due, !!m.closed]), [['2027-01', true, false], ['2026-12', false, true]]);
  await close('2026-12', { again: true });
  assert.equal((await months())[1].closed, null);
  assert.equal((await close('2026-10')).status, 409);
  assert.equal((await close()).status, 409);
});

test('on the last day the plans settle the month that is ending', async () => {
  const h = household({ today: '2026-12-31' });
  h.spending.push(['2026-12-30', 'out', 35500], ['2026-12-30', 'food', 26500], ['2026-12-30', 'fun', 31000]);
  const plan = await h.call('GET', '/rebalance/proposal?from=2026-12&to=2026-12');
  assert.equal(plan.total, 4500);
  assert.equal((await h.call('POST', '/rebalance/apply', { id: plan.id, from: '2026-12', to: '2026-12' })).status, 200);
  assert.equal(h.budgets['2026-12'].out, 35500);
  h.world.today = '2027-01-01';
  const w = await h.week();
  assert.deepEqual([w.out, w.food], [2000, 2000]);
});

test('a budget can be switched between by the week and by the month', async () => {
  const h = household();
  example(h);
  assert.equal((await h.call('POST', '/budgets/out/pace', { pace: 'monthly' })).status, 200);
  assert.equal((await h.week()).out, 21500);
  assert.deepEqual((await h.call('GET', '/wrap')).over, []);
  assert.equal((await h.call('POST', '/budgets/out/pace', { pace: 'daily' })).status, 400);
  assert.equal((await h.call('POST', '/budgets/nope/pace', { pace: 'weekly' })).status, 404);
});
