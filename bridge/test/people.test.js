import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readPeople, whoHas } from '../src/people.js';
import { createTurns } from '../src/turns.js';
import { createMoveNote } from '../src/move_note.js';
import { createLog } from '../src/balancing_log.js';
import { createGuard } from '../src/security.js';
import { categorizeExisting, splitExisting } from '../src/actual.js';
import { buildApp } from '../src/app.js';

const A = 'a'.repeat(32), B = 'b'.repeat(32);
const people = readPeople({ BRIDGE_TOKEN: A, BRIDGE_NAME: 'Ann', BRIDGE_TOKEN_2: B, BRIDGE_NAME_2: 'Ben' });
const cats = [{ id: 'c1', name: 'Groceries' }, { id: 'c2', name: 'Shopping' }];
const as = (token) => ({ authorization: `Bearer ${token}` });
const post = (app, token, url, payload) => app.inject({ method: 'POST', url, headers: as(token), payload });

test('each token is one person; short, repeated or missing tokens are refused at startup', () => {
  assert.equal(whoHas(people, B).name, 'Ben');
  assert.equal(whoHas(people, 'nope'), null);
  assert.equal(whoHas(people, ''), null);
  assert.equal(readPeople({ BRIDGE_TOKEN: A }).length, 1); // the setup from before still works
  assert.throws(() => readPeople({}), /missing env var BRIDGE_TOKEN/);
  assert.throws(() => readPeople({ BRIDGE_TOKEN: A, BRIDGE_TOKEN_2: 'short' }), /BRIDGE_TOKEN_2 must be at least 32/);
  assert.throws(() => readPeople({ BRIDGE_TOKEN: A, BRIDGE_TOKEN_2: A }), /same as another/);
  assert.throws(() => readPeople({ BRIDGE_TOKEN: A, BRIDGE_NAME_2: 'Ben' }), /BRIDGE_TOKEN_2 is not/);
});

test('one phone with a wrong token does not lock out the other, and each has its own rate limit', async () => {
  const app = buildApp({ people, actual: { clientVersion: () => '1' }, guard: createGuard({ maxFailures: 2, perMinute: 3 }) });
  const health = (h) => app.inject({ method: 'GET', url: '/health', headers: h });
  for (let i = 0; i < 2; i++) assert.equal((await health(as('wrong'))).statusCode, 401);
  assert.equal((await health(as('wrong'))).statusCode, 429);
  for (let i = 0; i < 3; i++) assert.equal((await health(as(A))).json().name, 'Ann');
  assert.equal((await health(as(A))).statusCode, 429);
  assert.equal((await health(as(B))).json().name, 'Ben');
});

test('turns run one at a time, in order, and a failure does not stop the next', async () => {
  const turn = createTurns();
  const seen = [];
  const job = (n, fail) => () => new Promise((ok, no) => { seen.push(`start ${n}`); setTimeout(() => { seen.push(`end ${n}`); fail ? no(new Error('x')) : ok(n); }, 5); });
  const r = await Promise.allSettled([turn(job(1)), turn(job(2, true)), turn(job(3))]);
  assert.deepEqual(r.map((x) => x.status), ['fulfilled', 'rejected', 'fulfilled']);
  assert.deepEqual(seen, ['start 1', 'end 1', 'start 2', 'end 2', 'start 3', 'end 3']);
});

function oneTransaction(row) {
  return {
    q: () => { const c = { filter: () => c, select: () => c, options: () => c }; return c; },
    runQuery: async () => ({ data: row ? [{ ...row }] : [] }),
    updateTransaction: async (id, f) => { await new Promise((r) => setTimeout(r, 5)); Object.assign(row, f); },
  };
}

test('a category is never saved over someone else’s choice, but saving the same one again is fine', async () => {
  const row = { id: 't', category: null };
  const c = oneTransaction(row);
  assert.deepEqual(await categorizeExisting(c, 't', 'c1'), { ok: true });
  assert.deepEqual(await categorizeExisting(c, 't', 'c1'), { ok: true });
  assert.deepEqual(await categorizeExisting(c, 't', 'c2'), { error: 'already sorted', categoryId: 'c1' });
  assert.equal(row.category, 'c1');
  assert.deepEqual(await splitExisting(c, null, 't', []), { error: 'already sorted', categoryId: 'c1' });
  assert.deepEqual(await categorizeExisting(oneTransaction({ id: 't', is_parent: true }), 't', 'c1'), { error: 'already split' });
  assert.deepEqual(await categorizeExisting(oneTransaction(null), 't', 'c1'), { error: 'not found' });
});

test('two people sorting the same purchase at the same moment: the first wins and the second hears where it went', async () => {
  const row = { id: 't', category: null };
  const client = oneTransaction(row);
  const app = buildApp({ people, actual: { listCategories: async () => cats, setCategory: (id, c) => categorizeExisting(client, id, c) } });
  const [a, b] = await Promise.all([
    post(app, A, '/transactions/t/category', { categoryId: 'c1' }),
    post(app, B, '/transactions/t/category', { categoryId: 'c2' }),
  ]);
  assert.equal(a.statusCode, 200);
  assert.equal(b.statusCode, 409);
  assert.deepEqual(b.json(), { error: 'already sorted', now: 'Groceries' });
  assert.equal(row.category, 'c1');
});

test('two people applying the same plan at the same moment: it is applied once, with a name on it', async () => {
  const budget = { over: 0 };
  const actual = {
    today: () => '2026-11-24',
    balancingMonths: async () => [{ month: '2026-10', surplus: 5000, cats: [{ id: 'over', name: 'Over', budgeted: budget.over, balance: budget.over - 4000, carryover: false }] }],
    setBudget: async (_m, id, cents) => { await new Promise((r) => setTimeout(r, 5)); budget[id] = cents; },
  };
  const log = createLog(join(mkdtempSync(join(tmpdir(), 'two-')), 'log.json'));
  const app = buildApp({ people, actual, balancingLog: log, forecastConfig: { balancingFrom: '2026-10' } });
  const plan = (await app.inject({ method: 'GET', url: '/balancing/proposal', headers: as(A) })).json();
  assert.equal(plan.totalAllocated, 4000);
  const both = await Promise.all([A, B].map((t) => post(app, t, '/balancing/apply', { id: plan.id, from: plan.from, to: plan.to })));
  assert.deepEqual(both.map((r) => r.statusCode), [200, 409]);
  assert.equal(budget.over, 4000);
  const { entries } = (await app.inject({ method: 'GET', url: '/balancing/log', headers: as(B) })).json();
  assert.deepEqual(entries.map((e) => e.by), ['Ann']);
});

test('money moved to Checking is known to both, survives a restart, and can be taken back', async () => {
  const path = join(mkdtempSync(join(tmpdir(), 'move-')), 'move-note.json');
  const forecastInputs = async () => ({ accounts: [{ id: 'chk', name: 'Checking', balance: 1000 }], schedules: [] });
  const start = () => buildApp({ people, actual: { today: () => '2026-11-24', forecastInputs }, moveNote: createMoveNote(path) });
  const moved = async (app) => (await app.inject({ method: 'GET', url: '/forecast', headers: as(B) })).json().moved;
  assert.equal(await moved(start()), null);
  assert.equal((await post(start(), A, '/forecast/moved', { amount: 25000 })).statusCode, 200);
  const m = await moved(start());
  assert.deepEqual([m.amount, m.by], [25000, 'Ann']);
  for (const amount of [undefined, 0, -5, 1.5, 'x']) assert.equal((await post(start(), A, '/forecast/moved', { amount })).statusCode, 400);
  await post(start(), B, '/forecast/moved', { amount: null });
  assert.equal(await moved(start()), null);
});
