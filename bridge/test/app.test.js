import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createGuard } from '../src/security.js';
import { buildApp } from '../src/app.js';
import { createLog } from '../src/balancing_log.js';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const fake = {
  clientVersion: () => '0.0.0',
  summary: async () => ({ accounts: 2 }),
  today: () => '2026-11-24',
  listCategories: async () => [
    { id: 'c1', name: 'Groceries', group: 'Food', isIncome: false },
    { id: 'c2', name: 'Shopping', group: 'Misc', isIncome: false },
  ],
  uncategorized: async () => [
    { id: 't1', date: '2026-11-20', amount: -4200, payee: 'GREENFIELD #55', account: 'Checking', notes: '' },
    { id: 't2', date: '2026-11-19', amount: -900, payee: 'Unknown Shop', account: 'Checking', notes: '' },
  ],
  history: async () => [
    { payee: 'Greenfield #1', categoryId: 'c1' },
    { payee: 'Greenfield #2', categoryId: 'c1' },
  ],
  splitTransaction: async (id, parts) => (id === 'gone' ? { error: 'not found' } : id === 'done' ? { error: 'already split' } : (fake.split = [id, parts], { ok: true })),
  uncategorize: async (id, expected) => (id === 'gone' ? { error: 'not found' } : id === 'moved' ? { error: 'changed since' } : (fake.undone = [id, expected], { ok: true })),
  syncStatus: async () => [{ id: 'a1', name: 'Checking', lastSync: '2026-11-24T00:00:00.000Z', hoursAgo: 3, latestTransaction: '2026-11-23', stale: false }],
  runSync: async (accountId) => (accountId === 'bad' ? { ok: false, error: 'bank unreachable' } : { ok: true }),
  forecastInputs: async () => ({
    accounts: [
      { id: 'chk', name: 'Everyday Checking', balance: 800000 },
      { id: 'sav', name: 'Rainy Day Savings', balance: 200000 },
      { id: 'card', name: 'Big Card', balance: -500000 },
    ],
    schedules: [
      { id: 's1', name: 'Rent', accountId: 'chk', amount: -330000, op: 'is', dateCfg: { start: '2026-12-01', frequency: 'monthly', patterns: [], endMode: 'never' }, nextDate: '2026-12-01', completed: false },
    ],
  }),
  balancingMonths: async () => [
    { month: '2026-08', surplus: 5000, cats: [{ id: 'c1', name: 'Groceries', budgeted: 10000, balance: -3000, carryover: true }, { id: 'c2', name: 'Shopping', budgeted: 5000, balance: -9000, carryover: true }] },
  ],
  setBudget: async (month, id, cents) => { (fake.budgetWrites ??= []).push([month, id, cents]); },
  setCategory: async (id, categoryId) => (id === 'taken' ? { error: 'already sorted', categoryId: 'c1' } : (fake.last = [id, categoryId], { ok: true })),
  // Nov 22 to 28 is $70 of a $300 month; $210 went before it.
  categories: async () => [{ id: 'c1', name: 'Groceries', group: 'Food', budgeted: 30000, balance: 8000, spent: -22000, before: -21000, thisWeek: -1000, earlier: [] }],
  accounts: async () => [{ id: 'chk', name: 'Checking' }, { id: 'sav', name: 'Savings' }],
  purchases: async (id, today) => (fake.listed = [id, today], []),
  deposits: async (since) => (fake.since = since, []),
  reallocate: async (id, was, parts) => (id === 'moved' ? { error: 'changed since' } : id === 'off' ? { error: 'does not add up' } : (fake.reallocated = [id, was, parts], { ok: true })),
  linkTransfer: async (id, other) => (id === 'taken' ? { error: 'already sorted', categoryId: null } : other.otherId === 'odd' ? { error: 'does not match' } : (fake.linked = [id, other], { ok: true, undo: { otherId: other.otherId, payee: 'p' } })),
  unlinkTransfer: async (id, undo) => (undo ? (fake.unlinked = [id, undo], { ok: true }) : { error: 'changed since' }),
};
const app = () => buildApp({ token: 'tok1', actual: fake });

test('health says only "up" without credentials, and reports the client version with the token', async () => {
  const open = await app().inject({ method: 'GET', url: '/health' });
  assert.equal(open.statusCode, 200);
  assert.deepEqual(open.json(), { ok: true });
  const authed = await app().inject({ method: 'GET', url: '/health', headers: auth });
  assert.deepEqual(authed.json(), { ok: true, apiClientVersion: '0.0.0', name: '' });
  const wrong = await app().inject({ method: 'GET', url: '/health', headers: { authorization: 'Bearer nope' } });
  assert.equal(wrong.statusCode, 401); // a wrong token is never answered as if it were fine
});

test('protected routes reject missing or wrong token', async () => {
  const a = app();
  assert.equal((await a.inject({ method: 'GET', url: '/summary' })).statusCode, 401);
  const bad = await a.inject({ method: 'GET', url: '/summary', headers: { authorization: 'Bearer nope' } });
  assert.equal(bad.statusCode, 401);
});

test('protected routes accept the right token', async () => {
  const res = await app().inject({ method: 'GET', url: '/summary', headers: { authorization: 'Bearer tok1' } });
  assert.equal(res.statusCode, 200);
  assert.deepEqual(res.json(), { accounts: 2 });
});

const auth = { authorization: 'Bearer tok1' };

test('weekly returns a position per category', async () => {
  const res = await app().inject({ method: 'GET', url: '/weekly?date=2026-11-24', headers: auth });
  assert.equal(res.statusCode, 200);
  const c = res.json().categories[0];
  assert.equal(c.name, 'Groceries');
  assert.equal(c.allowance, 7000);
  assert.equal(c.remainingThisWeek, 6000);
});

test('weekly rejects a bad date', async () => {
  const res = await app().inject({ method: 'GET', url: '/weekly?date=tomorrow', headers: auth });
  assert.equal(res.statusCode, 400);
});

test('afford answers yes/tight/no and validates input', async () => {
  const a = app();
  const post = (body) => a.inject({ method: 'POST', url: '/afford', headers: auth, payload: body });
  assert.equal((await post({ amount: 2000, categoryId: 'c1' })).json().verdict, 'yes');
  assert.equal((await post({ amount: 7000, categoryId: 'c1' })).json().verdict, 'tight');
  assert.equal((await post({ amount: 9000, categoryId: 'c1' })).json().verdict, 'no');
  assert.equal((await post({ amount: 1.5, categoryId: 'c1' })).statusCode, 400);
  assert.equal((await post({ amount: 100, categoryId: 'zzz' })).statusCode, 404);
});

test('uncategorized inbox suggests from history with a reason, and null when unknown', async () => {
  const res = await app().inject({ method: 'GET', url: '/transactions/uncategorized', headers: auth });
  const [a, b] = res.json().transactions;
  assert.equal(a.suggestion.categoryName, 'Groceries');
  assert.match(a.suggestion.reason, /2 of 2 past "GREENFIELD #55" charges were Groceries/);
  assert.equal(b.suggestion, null);
});

test('categorizing validates the category and writes it', async () => {
  const a = app();
  const post = (body) => a.inject({ method: 'POST', url: '/transactions/t1/category', headers: auth, payload: body });
  assert.equal((await post({ categoryId: 'nope' })).statusCode, 400);
  assert.equal((await post({ categoryId: 'c2' })).statusCode, 200);
  assert.deepEqual(fake.last, ['t1', 'c2']);
});

test('undoing a category or a split passes on what was saved, and refuses anything unclear', async () => {
  const a = app();
  const post = (id, body) => a.inject({ method: 'POST', url: `/transactions/${id}/uncategorize`, headers: auth, payload: body });
  assert.equal((await post('t1', { categoryId: 'c2' })).statusCode, 200);
  assert.deepEqual(fake.undone, ['t1', { categoryId: 'c2' }]);
  assert.equal((await post('t1', { split: true })).statusCode, 200);
  assert.deepEqual(fake.undone, ['t1', { split: true }]);
  assert.equal((await post('t1', {})).statusCode, 400);
  assert.equal((await post('t1', { split: true, categoryId: 'c1' })).statusCode, 400);
  assert.equal((await post('gone', { split: true })).statusCode, 404);
  assert.equal((await post('moved', { categoryId: 'c1' })).statusCode, 409);
});

test('the inbox lists the most used categories first', async () => {
  const history = async () => ['c2', 'c1', 'c2', 'deleted', 'deleted', 'deleted'].map((categoryId) => ({ payee: 'x', categoryId }));
  const res = await buildApp({ token: 'tok1', actual: { ...fake, history } }).inject({ method: 'GET', url: '/transactions/uncategorized', headers: auth });
  assert.deepEqual(res.json().frequent, ['c2', 'c1']);
});

test('split validates parts and maps adapter errors', async () => {
  const a = app();
  const post = (id, body) => a.inject({ method: 'POST', url: `/transactions/${id}/split`, headers: auth, payload: body });
  const ok = { parts: [{ categoryId: 'c1', percent: 50 }, { categoryId: 'c2' }] };
  assert.equal((await post('t1', ok)).statusCode, 200);
  assert.equal(fake.split[0], 't1');
  assert.equal((await post('t1', { parts: [{ categoryId: 'c1' }] })).statusCode, 400);
  assert.equal((await post('t1', { parts: [{ categoryId: 'zz', percent: 50 }, { categoryId: 'c2' }] })).statusCode, 400);
  assert.equal((await post('gone', ok)).statusCode, 404);
  assert.equal((await post('done', ok)).statusCode, 409);
});

test('inbox offers a split suggestion when a split rule matches', async () => {
  const withRules = buildApp({
    token: 'tok1',
    actual: fake,
    splitRules: [{ match: 'unknown', parts: [{ category: 'Groceries', percent: 50 }, { category: 'Shopping' }] }],
  });
  const res = await withRules.inject({ method: 'GET', url: '/transactions/uncategorized', headers: auth });
  const [a, b] = res.json().transactions;
  assert.equal(a.splitSuggestion, null);
  assert.deepEqual(b.splitSuggestion.parts, [{ categoryId: 'c1', percent: 50 }, { categoryId: 'c2' }]);
});

test('sync status and a sync run return per-account freshness', async () => {
  const a = app();
  const status = await a.inject({ method: 'GET', url: '/sync/status', headers: auth });
  assert.equal(status.json().accounts[0].stale, false);
  const run = await a.inject({ method: 'POST', url: '/sync', headers: auth, payload: {} });
  assert.equal(run.json().ok, true);
  assert.equal(run.json().accounts.length, 1);
  const bad = await a.inject({ method: 'POST', url: '/sync', headers: auth, payload: { accountId: 'bad' } });
  assert.equal(bad.json().ok, false);
  assert.match(bad.json().error, /unreachable/);
});

test('forecast and payoff endpoints use the configured account names', async () => {
  const a = buildApp({ token: 'tok1', actual: fake, forecastConfig: { payoffCard: 'big card', buffer: 100000 } });
  const f = await a.inject({ method: 'GET', url: '/forecast', headers: auth });
  assert.equal(f.statusCode, 200);
  assert.equal(f.json().startBalance, 800000);
  assert.equal(f.json().path.length, 15);
  assert.equal(f.json().lowWithoutIncome.amount, 470000);
  const p = await a.inject({ method: 'GET', url: '/payoff', headers: auth });
  assert.equal(p.json().cardOwed, 500000);
  assert.equal(p.json().safeNow, 370000);
  assert.equal(p.json().incomeLateDays, 7);
  const noCard = await app().inject({ method: 'GET', url: '/payoff', headers: auth });
  assert.equal(noCard.statusCode, 422);
});

test('balancing: preview, apply once, replay is empty, revert leaves later edits alone', async (t) => {
  const log = createLog(join(mkdtempSync(join(tmpdir(), 'app-')), 'log.json'));
  const a = buildApp({ token: 'tok1', actual: fake, balancingLog: log, forecastConfig: { balancingFrom: '2026-08' } });
  const get = (url) => a.inject({ method: 'GET', url, headers: auth });
  const post = (url, payload) => a.inject({ method: 'POST', url, headers: auth, payload });

  const prev = (await get('/balancing/proposal?from=2026-08&to=2026-08')).json();
  assert.equal(prev.totalAllocated, 5000);
  assert.deepEqual(prev.months[0].moves.map((m) => [m.categoryId, m.add]), [['c2', 5000]]);

  assert.equal((await post('/balancing/apply', { from: '2026-08', to: '2026-08', id: 'stale' })).statusCode, 409);
  const done = await post('/balancing/apply', { from: '2026-08', to: '2026-08', id: prev.id });
  assert.equal(done.json().applied, 1);
  assert.deepEqual(fake.budgetWrites.at(-1), ['2026-08', 'c2', 10000]);

  // The fake budget does not change, but the log now marks the extra income as spent.
  const again = (await get('/balancing/proposal?from=2026-08&to=2026-08')).json();
  assert.equal(again.totalAllocated, 0);

  // Revert: someone set another amount since, so that budget is left alone and the entry is kept.
  const original = fake.balancingMonths;
  fake.balancingMonths = async () => (await original()).map((m) => ({ ...m, cats: m.cats.map((c) => ({ ...c, budgeted: 7777 })) }));
  t.after(() => { fake.balancingMonths = original; });
  const rev = await post('/balancing/revert', { id: done.json().logId });
  assert.equal(rev.json().ok, false);
  assert.equal(rev.json().conflicts.length, 1);
  fake.balancingMonths = original;
  assert.equal((await post('/balancing/revert', { id: 'nope' })).statusCode, 404);

  assert.equal((await post('/balancing/record', { month: '2026-08', amount: 100 })).statusCode, 200);
  assert.equal((await post('/balancing/record', { month: 'x', amount: 100 })).statusCode, 400);
  assert.equal((await get('/balancing/proposal')).statusCode, 200); // uses balancingFrom
});

test('balancing is off without a log', async () => {
  const res = await app().inject({ method: 'GET', url: '/balancing/proposal?from=2026-08&to=2026-08', headers: auth });
  assert.equal(res.statusCode, 501);
});

test('rebalance: preview, stale id refused, apply logs a reversible entry', async () => {
  const log = createLog(join(mkdtempSync(join(tmpdir(), 'rb-')), 'log.json'));
  const fakeRb = {
    ...fake,
    today: () => '2026-11-24',
    balancingMonths: async () => [
      { month: '2026-10', surplus: 0, cats: [
        { id: 'c1', name: 'Groceries', budgeted: 10000, balance: -3000, carryover: false },
        { id: 'c2', name: 'Spare', budgeted: 10000, balance: 8000, carryover: false },
        { id: 'c3', name: 'Rent', budgeted: 10000, balance: 9000, carryover: false },
        { id: 'c4', name: 'Savings', budgeted: 0, balance: 5000, carryover: false },
      ] },
    ],
  };
  const a = buildApp({ token: 'tok1', actual: fakeRb, balancingLog: log, forecastConfig: { protect: ['rent'] } });
  const get = (url) => a.inject({ method: 'GET', url, headers: auth });
  const post = (url, payload) => a.inject({ method: 'POST', url, headers: auth, payload });

  const prev = (await get('/rebalance/proposal')).json(); // defaults to the month that just ended
  assert.equal(prev.from, '2026-10');
  assert.deepEqual(prev.moves.map((m) => [m.from, m.to, m.amount]), [['Spare', 'Groceries', 3000]]);

  assert.equal((await post('/rebalance/apply', { id: 'stale' })).statusCode, 409);
  const done = await post('/rebalance/apply', { id: prev.id });
  assert.equal(done.json().applied, 2);
  assert.deepEqual(fake.budgetWrites.slice(-2).map((w) => w[2]).sort((x, y) => x - y), [7000, 13000]);
  assert.equal((await get('/balancing/log')).json().entries[0].moved, 3000);
  assert.equal((await get('/rebalance/proposal?from=bad')).statusCode, 400);

  const withSav = (await get('/rebalance/proposal?includeSavings=1')).json();
  assert.equal(withSav.includeSavings, true);
});

test('sweep: previews free money with a cash check, applies once, and is reversible via the log', async () => {
  const log = createLog(join(mkdtempSync(join(tmpdir(), 'sw-')), 'log.json'));
  const fakeSw = {
    ...fake,
    today: () => '2026-11-24',
    balancingMonths: async () => [
      { month: '2026-10', surplus: 0, cats: [
        { id: 'c1', name: 'Groceries', budgeted: 10000, balance: 6000, carryover: false },
        { id: 'c2', name: 'Rent', budgeted: 10000, balance: 9000, carryover: false },
        { id: 'c4', name: 'Savings', budgeted: 0, balance: 0, carryover: false },
      ] },
    ],
  };
  const a = buildApp({ token: 'tok1', actual: fakeSw, balancingLog: log, forecastConfig: { protect: ['rent'], payoffCard: 'big card' } });
  const get = (url) => a.inject({ method: 'GET', url, headers: auth });
  const post = (url, payload) => a.inject({ method: 'POST', url, headers: auth, payload });

  const prev = (await get('/sweep/proposal')).json();
  assert.equal(prev.month, '2026-10');
  assert.equal(prev.free, 6000);
  assert.equal(prev.total, 6000);
  assert.equal(prev.cash.safe, true); // 470000 low after rent in the fake forecast, minus 6000, vs 100000 buffer
  const part = (await get('/sweep/proposal?amount=2500')).json();
  assert.equal(part.total, 2500);

  assert.equal((await post('/sweep/apply', { id: 'stale' })).statusCode, 409);
  const done = await post('/sweep/apply', { id: prev.id });
  assert.equal(done.json().applied, 2);
  assert.equal((await get('/balancing/log')).json().entries[0].kind, 'sweep');
  assert.equal((await get('/sweep/proposal?amount=-5')).statusCode, 400);
});

test('recovery: running overspend per month and what is left to recover', async () => {
  const log = createLog(join(mkdtempSync(join(tmpdir(), 'rc-')), 'log.json'));
  log.add({ id: 'manual-1', at: 'x', kind: 'manual', used: { '2026-10': 1000 }, cells: [] });
  const a = buildApp({
    token: 'tok1',
    balancingLog: log,
    forecastConfig: { balancingFrom: '2026-10' },
    actual: {
      ...fake,
      today: () => '2026-11-24',
      balancingMonths: async (months) => months.map((mo, i) => ({ month: mo, surplus: i === 0 ? 5000 : 0, cats: [{ id: 'c1', name: 'Groceries', budgeted: 1, balance: -4000, carryover: true }] })),
    },
  });
  const r = (await a.inject({ method: 'GET', url: '/recovery', headers: auth })).json();
  assert.deepEqual(r.months.map((x) => x.month), ['2026-10', '2026-11']);
  assert.equal(r.poolRemaining, 4000);
  assert.equal(r.overspentNow, 4000);
  assert.equal(r.leftToRecover, 0);
  assert.equal((await a.inject({ method: 'GET', url: '/recovery?from=2027-01', headers: auth })).statusCode, 400);
});

test('security: unauthenticated callers learn nothing, wrong tokens get locked out, headers are strict', async () => {
  const guard = createGuard({ maxFailures: 3, lockMs: 60_000 });
  const a = buildApp({ token: 'tok1', actual: fake, guard, clientIpHeader: 'cf-connecting-ip' });
  const get = (url, headers = {}) => a.inject({ method: 'GET', url, headers });

  const open = await get('/health');
  assert.deepEqual(open.json(), { ok: true }); // no client version without the token
  assert.equal((await get('/health', auth)).json().apiClientVersion, '0.0.0');
  assert.equal((await get('/no/such/route')).statusCode, 401); // unknown routes look the same as real ones
  assert.equal((await get('/weekly')).statusCode, 401);

  const h = open.headers;
  assert.equal(h['cache-control'], 'no-store');
  assert.equal(h['x-content-type-options'], 'nosniff');
  assert.match(h['content-security-policy'], /default-src 'none'/);

  const bad = { authorization: 'Bearer nope', 'cf-connecting-ip': '203.0.113.9' };
  for (let i = 0; i < 3; i++) assert.equal((await get('/weekly', bad)).statusCode, 401);
  const locked = await get('/weekly', bad);
  assert.equal(locked.statusCode, 429);
  assert.ok(Number(locked.headers['retry-after']) > 0);
  assert.equal((await get('/weekly', { ...auth, 'cf-connecting-ip': '203.0.113.9' })).statusCode, 200); // the right token still works from there: a household shares one address
});

test('security: internal errors never leak details', async () => {
  const boom = { ...fake, categories: async () => { throw new Error('secret path /srv/budget password=hunter2'); } };
  const a = buildApp({ token: 'tok1', actual: boom });
  const res = await a.inject({ method: 'GET', url: '/weekly', headers: auth });
  assert.equal(res.statusCode, 500);
  assert.deepEqual(res.json(), { error: 'internal error' });
  assert.equal((await a.inject({ method: 'POST', url: '/sync', headers: { ...auth, 'content-type': 'application/json' }, payload: 'x'.repeat(40000) })).statusCode, 413);
});

// A small budget that really stores what is written. `Spare` had 10000 left in October, carried it into
// November and has spent 8000 of it there.
function storedBudget({ failAt = [], refresh } = {}) {
  const budgets = { '2026-10': { spare: 10000, over: 0, sav: 0 }, '2026-11': { spare: 0, over: 0, sav: 0 } };
  const balances = {
    '2026-10': () => ({ spare: budgets['2026-10'].spare, over: budgets['2026-10'].over - 5000, sav: budgets['2026-10'].sav }),
    '2026-11': () => ({ spare: budgets['2026-10'].spare + budgets['2026-11'].spare - 8000, over: 0, sav: 0 }),
  };
  let writes = 0;
  const log = createLog(join(mkdtempSync(join(tmpdir(), 'st-')), 'log.json'));
  const actual = {
    ...fake,
    refresh,
    today: () => '2026-11-24',
    balancingMonths: async (months) => months.map((month) => ({
      month,
      surplus: month === '2026-10' ? 3000 : 0,
      cats: [['spare', 'Spare', true], ['over', 'Over', false], ['sav', 'Savings', false]].map(([id, name, carryover]) => (
        { id, name, carryover, budgeted: budgets[month][id], balance: balances[month]()[id] })),
    })),
    setBudget: async (month, id, cents) => {
      if (failAt.includes(++writes)) throw new Error('write failed');
      budgets[month][id] = cents;
    },
  };
  const a = buildApp({ token: 'tok1', actual, balancingLog: log, forecastConfig: { balancingFrom: '2026-10' } });
  return {
    budgets,
    balances,
    log,
    get: async (url) => (await a.inject({ method: 'GET', url, headers: auth })).json(),
    post: (url, payload) => a.inject({ method: 'POST', url, headers: auth, payload }),
  };
}

test('rebalance and sweep leave alone what a category already spent from carryover this month', async () => {
  const b = storedBudget();
  const prev = await b.get('/rebalance/proposal');
  assert.equal(prev.total, 2000); // not 5000: November has only 2000 of October's money left
  assert.ok(prev.cells.every((c) => c.month === '2026-10'));
  assert.deepEqual(prev.overspentAfter, [{ month: '2026-10', amount: -3000 }]);
  assert.equal((await b.post('/rebalance/apply', { id: prev.id })).json().ok, true);
  assert.equal(b.balances['2026-11']().spare, 0);
  const sweep = await b.get('/sweep/proposal');
  assert.equal(sweep.month, '2026-10');
  assert.equal(sweep.free, 0);
});

test('an apply that fails half way puts the earlier budgets back and leaves no history', async () => {
  const b = storedBudget({ failAt: [2] });
  const prev = await b.get('/rebalance/proposal');
  const res = await b.post('/rebalance/apply', { id: prev.id });
  assert.equal(res.statusCode, 500);
  assert.match(res.json().error, /nothing was changed/);
  assert.deepEqual(b.budgets['2026-10'], { spare: 10000, over: 0, sav: 0 });
  assert.deepEqual(b.log.entries(), []);
});

test('when putting it back fails too, the entry stays, counts as spent and can be undone', async () => {
  const b = storedBudget({ failAt: [2, 3] });
  const prev = await b.get('/rebalance/proposal');
  const res = await b.post('/rebalance/apply', { id: prev.id });
  assert.match(res.json().error, /half way/);
  assert.notDeepEqual(b.budgets['2026-10'], { spare: 10000, over: 0, sav: 0 });
  const undo = await b.post('/balancing/revert', { id: res.json().logId });
  assert.deepEqual(undo.json(), { ok: true, restored: 1, conflicts: [] });
  assert.deepEqual(b.budgets['2026-10'], { spare: 10000, over: 0, sav: 0 });
  assert.deepEqual(b.log.entries(), []);

  const x = storedBudget({ failAt: [1, 2] });
  const extra = await x.get('/balancing/proposal');
  assert.equal(extra.totalAllocated, 3000);
  await x.post('/balancing/apply', { id: extra.id });
  assert.equal((await x.get('/balancing/proposal')).totalAllocated, 0); // never offered twice
});

test('payoff: a paycheck scheduled in Actual is also treated as possibly late', async () => {
  const actual = {
    ...fake,
    today: () => '2026-11-24',
    forecastInputs: async () => ({
      accounts: [{ id: 'chk', name: 'Checking', balance: 400000 }, { id: 'card', name: 'Big Card', balance: -500000 }],
      schedules: [
        { id: 'p', name: 'Pay', accountId: 'chk', amount: 300000, op: 'is', dateCfg: '2026-11-30', nextDate: '2026-11-30' },
        { id: 'r', name: 'Rent', accountId: 'chk', amount: -250000, op: 'is', dateCfg: '2026-12-01', nextDate: '2026-12-01' },
      ],
    }),
  };
  const a = buildApp({ token: 'tok1', actual, forecastConfig: { payoffCard: 'big card', buffer: 100000 } });
  const p = (await a.inject({ method: 'GET', url: '/payoff', headers: auth })).json();
  assert.equal(p.safeNow, 50000); // rent leaves 150000 until the late paycheck, minus the buffer
  assert.equal(p.safeTotal, 300000);
});

test('nothing is applied or undone when the latest numbers cannot be fetched first', async () => {
  const b = storedBudget({ refresh: async () => { throw new Error('server down'); } });
  b.log.add({ id: 'x', at: 'x', kind: 'rebalance', used: {}, cells: [{ month: '2026-10', categoryId: 'spare', name: 'Spare', from: 1, to: 10000 }] });
  const prev = await b.get('/rebalance/proposal');
  for (const [url, body] of [['/rebalance/apply', { id: prev.id }], ['/balancing/apply', { id: 'any' }], ['/sweep/apply', { id: 'any' }], ['/balancing/revert', { id: 'x' }]]) {
    assert.equal((await b.post(url, body)).statusCode, 500, url);
  }
  assert.deepEqual(b.budgets['2026-10'], { spare: 10000, over: 0, sav: 0 });
});

test('the inbox points out transfers, and linking one can be undone', async () => {
  const uncategorized = async () => [
    { id: 't1', date: '2026-11-20', amount: -4200, payee: 'Card payment', accountId: 'chk', account: 'Checking' },
    { id: 't2', date: '2026-11-18', amount: 4200, payee: 'Payment', accountId: 'sav', account: 'Savings' },
  ];
  const a = buildApp({ token: 'tok1', actual: { ...fake, uncategorized } });
  const inbox = (await a.inject({ method: 'GET', url: '/transactions/uncategorized', headers: auth })).json();
  assert.deepEqual(inbox.transactions.map((t) => t.transfer.id), ['t2', 't1']);
  assert.equal(inbox.accounts.length, 2);
  const post = (id, path, body) => a.inject({ method: 'POST', url: `/transactions/${id}/${path}`, headers: auth, payload: body });
  assert.equal((await post('t1', 'transfer', { otherId: 't2' })).statusCode, 200);
  assert.deepEqual(fake.linked, ['t1', { otherId: 't2' }]);
  assert.equal((await post('t1', 'uncategorize', { transfer: true })).statusCode, 200);
  assert.deepEqual(fake.unlinked, ['t1', { otherId: 't2', payee: 'p' }]);
  assert.equal((await post('t1', 'uncategorize', { transfer: true })).statusCode, 409);
  assert.equal((await post('t1', 'transfer', { otherId: 'odd' })).statusCode, 400);
  assert.equal((await post('t1', 'transfer', { otherId: 't2', accountId: 'sav' })).statusCode, 400);
  assert.equal((await post('taken', 'transfer', { otherId: 't2' })).json().now, 'Transfers');
});

test('a deposit can be put into several budgets, and is refused when unclear or changed', async () => {
  const a = app();
  assert.equal((await a.inject({ method: 'GET', url: '/deposits', headers: auth })).statusCode, 200);
  assert.equal(fake.since, '2026-08-26');
  const post = async (id, body) => (await a.inject({ method: 'POST', url: `/deposits/${id}`, headers: auth, payload: body })).statusCode;
  const was = [{ categoryId: 'c1', amount: 30000 }], parts = [{ categoryId: 'c1', amount: 17500 }, { categoryId: 'c2', amount: 12500 }];
  assert.equal(await post('d', { was, parts }), 200);
  assert.deepEqual(fake.reallocated, ['d', was, parts]);
  assert.equal(await post('moved', { was, parts }), 409);
  assert.equal(await post('off', { was, parts }), 400);
  assert.equal(await post('d', { parts }), 400);
  assert.equal(await post('d', { was, parts: [] }), 400);
  assert.equal(await post('d', { was, parts: [{ categoryId: 'zz', amount: 30000 }] }), 400);
});

test('a budget lists its purchases, and one can be moved like a deposit', async () => {
  const a = app();
  const res = await a.inject({ method: 'GET', url: '/purchases?category=c1', headers: auth });
  assert.deepEqual(res.json(), { week: '2026-11-22', purchases: [] });
  assert.deepEqual(fake.listed, ['c1', '2026-11-24']);
  assert.equal((await a.inject({ method: 'GET', url: '/purchases?category=zz', headers: auth })).statusCode, 400);
  const was = [{ categoryId: 'c1', amount: -4200 }], parts = [{ categoryId: 'c2', amount: -4200 }];
  assert.equal((await a.inject({ method: 'POST', url: '/purchases/p', headers: auth, payload: { was, parts } })).statusCode, 200);
  assert.deepEqual(fake.reallocated, ['p', was, parts]);
});

test('money moves between two budgets for this week, and comes back with undo', async () => {
  const cats = [
    { id: 'c1', name: 'Groceries', group: 'Food', budgeted: 30000, spent: -22000, before: -21000, thisWeek: -1000 },
    { id: 'c2', name: 'Shopping', group: 'Misc', budgeted: 30000, spent: -10000, before: -10000, thisWeek: 0 },
    { id: 'c3', name: 'Rent', group: 'Bills', budgeted: 90000, spent: 0, before: 0, thisWeek: 0 },
    { id: 'c4', name: 'Savings', group: 'Misc', budgeted: 90000, spent: 0, before: 0, thisWeek: 0 },
  ];
  const actual = {
    ...fake,
    categories: async () => cats.map((c) => ({ ...c, balance: c.budgeted + c.spent, earlier: [] })),
    balancingMonths: async () => [{ month: '2026-11', surplus: 0, cats }],
    setBudget: async (month, id, cents) => { cats.find((c) => c.id === id).budgeted = cents; },
  };
  const a = buildApp({ token: 'tok1', actual, balancingLog: createLog(join(mkdtempSync(join(tmpdir(), 'move-')), 'log.json')) });
  const post = async (url, payload) => a.inject({ method: 'POST', url, headers: auth, payload });
  const week = async () => Object.fromEntries((await a.inject({ method: 'GET', url: '/weekly', headers: auth })).json().categories.map((c) => [c.id, c]));
  const before = await week();
  const done = await post('/budgets/move', { fromId: 'c2', toId: 'c1', amount: 2500 });
  assert.equal(done.statusCode, 200);
  const after = await week();
  assert.equal(after.c1.remainingThisWeek, before.c1.remainingThisWeek + 2500); // all of it this week, not spread over the month
  assert.equal(after.c2.remainingThisWeek, before.c2.remainingThisWeek - 2500);
  assert.equal(after.c1.usual, before.c1.usual);
  for (const [body, status] of [
    [{ fromId: 'c2', toId: 'c1', amount: 9000000 }, 409],
    [{ fromId: 'c3', toId: 'c1', amount: 100 }, 409], // a bill
    [{ fromId: 'c4', toId: 'c1', amount: 100 }, 409],
    [{ fromId: 'c2', toId: 'c2', amount: 100 }, 400],
    [{ fromId: 'c2', toId: 'c1', amount: 1.5 }, 400],
    [{ fromId: 'zz', toId: 'c1', amount: 100 }, 404],
  ]) assert.equal((await post('/budgets/move', body)).statusCode, status, JSON.stringify(body));
  const { entries } = (await a.inject({ method: 'GET', url: '/balancing/log', headers: auth })).json();
  assert.deepEqual(entries.map((e) => [e.kind, e.moved, e.names]), [['move', 2500, ['Shopping', 'Groceries']]]);
  assert.equal((await post('/balancing/revert', { id: done.json().logId })).statusCode, 200);
  assert.deepEqual(await week(), before);
});
