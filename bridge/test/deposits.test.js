import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readDeposits, readPurchases, reallocate, splitExisting } from '../src/actual.js';
import { splitActions } from '../src/splits.js';

// Enough of Actual to sort, split and merge transactions kept in a list.
function fakeActual(rows) {
  const client = {
    q: () => {
      const c = { filter: (f) => ((c.f = f), c), select: () => c, options: () => c, orderBy: () => c };
      return c;
    },
    runQuery: async ({ f }) => ({ data: rows.filter((r) => ['id', 'parent_id'].every((k) => f[k] === undefined || r[k] === f[k])) }),
    updateTransaction: async (id, fields) => Object.assign(rows.find((r) => r.id === id), fields),
  };
  const internal = {
    send: async (name, a) => {
      if (name === 'transactions-batch-update') {
        for (const d of a.deleted) rows.splice(rows.findIndex((r) => r.id === d.id), 1);
        for (const u of a.updated) Object.assign(rows.find((r) => r.id === u.id), u);
        return {};
      }
      const t = rows.find((r) => r.id === a.transactions[0].id);
      Object.assign(t, { is_parent: true, category: null });
      a.actions.forEach((x) => {
        const i = x.options.splitIndex;
        let part = rows.find((r) => r.id === `${t.id}/${i}`);
        if (!part) rows.push((part = { id: `${t.id}/${i}`, parent_id: t.id, is_child: true, payee: t.payee }));
        part[x.op === 'set' ? 'category' : 'amount'] = x.value;
      });
      return { errors: [] };
    },
  };
  return { client, internal, rows };
}
const deposit = (o) => ({ id: 'd', date: '2026-12-18', amount: 30000, category: 'phone', payee: 'v', imported_payee: 'Venmo', 'account.name': 'Checking', ...o });
const two = [{ categoryId: 'phone', amount: 17500 }, { categoryId: 'food', amount: 12500 }];
const whole = (categoryId) => [{ categoryId, amount: 30000 }];

test('exact amounts must be whole cents, one way, one per category, and add up', async () => {
  assert.deepEqual(splitActions(two)[2], { op: 'set-split-amount', value: 12500, options: { method: 'fixed-amount', splitIndex: 2 } });
  for (const bad of [[two[0]], [two[0], two[0]], [two[0], { categoryId: 'food' }], [two[0], { categoryId: 'food', amount: -1 }], [two[0], { categoryId: 'food', amount: 1.5 }], [two[0], { categoryId: 'food', amount: 0 }]]) {
    assert.throws(() => splitActions(bad));
  }
  const f = fakeActual([deposit({ category: null })]);
  assert.deepEqual(await splitExisting(f.client, f.internal, 'd', [two[0], { categoryId: 'food', amount: 1 }]), { error: 'does not add up' });
  assert.deepEqual(await splitExisting(f.client, f.internal, 'd', two), { ok: true });
});

test('lists sorted money that came in, with its parts, and leaves transfers out', async () => {
  const { client } = fakeActual([
    deposit({ 'category.name': 'Phone' }),
    deposit({ id: 'open', category: null }),
    deposit({ id: 'spent', amount: -100 }),
    deposit({ id: 'moved', transfer_id: 'x' }),
    deposit({ id: 'first', starting_balance_flag: true }),
    deposit({ id: 's', is_parent: true, category: null }),
    { id: 's1', parent_id: 's', is_child: true, category: 'phone', amount: 20000 },
    { id: 's2', parent_id: 's', is_child: true, category: null, amount: 10000 },
    deposit({ id: 'm', is_parent: true, category: null }),
    { id: 'm1', parent_id: 'm', is_child: true, transfer_id: 'y', amount: 30000 },
  ]);
  const got = await readDeposits(client, '2026-10-01');
  assert.deepEqual(got.map((d) => [d.id, d.parts.map((p) => [p.categoryId, p.amount])]), [['d', [['phone', 30000]]], ['s', [['phone', 20000], [null, 10000]]]]);
});

test('a sorted deposit can be split, split differently, and put back in one budget', async () => {
  const f = fakeActual([deposit()]);
  const go = (was, parts) => reallocate(f.client, f.internal, 'd', was, parts);
  const now = () => f.rows.filter((r) => r.is_child).map((r) => [r.category, r.amount]);
  assert.deepEqual(await go(whole('phone'), two), { ok: true });
  assert.deepEqual(now(), [['phone', 17500], ['food', 12500]]);
  const other = [{ categoryId: 'food', amount: 20000 }, { categoryId: 'phone', amount: 10000 }];
  assert.deepEqual(await go(two, other), { ok: true });
  assert.deepEqual(now(), [['food', 20000], ['phone', 10000]]);
  assert.deepEqual(await go(other, whole('food')), { ok: true });
  assert.deepEqual([now(), f.rows[0].category, f.rows[0].is_parent], [[], 'food', false]);
});

test('nothing is touched when it changed since, does not add up, or is tied to another account', async () => {
  const f = fakeActual([deposit(), deposit({ id: 'out', starting_balance_flag: true }), deposit({ id: 'tr', transfer_id: 'x' })]);
  const before = structuredClone(f.rows);
  const go = async (id, was, parts) => (await reallocate(f.client, f.internal, id, was, parts)).error;
  assert.equal(await go('d', whole('food'), two), 'changed since');
  assert.equal(await go('d', whole('phone'), [two[0], { categoryId: 'food', amount: 5 }]), 'does not add up');
  assert.equal(await go('out', whole('phone'), two), 'cannot be moved');
  assert.equal(await go('tr', whole('phone'), two), 'cannot be moved');
  assert.equal(await go('none', whole('phone'), two), 'not found');
  assert.deepEqual(f.rows, before);
});

test('a budget lists what went into it this month, with only its own part of a split', async () => {
  const row = (o) => ({ date: '2026-12-22', amount: -5000, category: 'food', 'category.name': 'Food', imported_payee: 'SHOP', 'account.name': 'Card', ...o });
  const { client } = fakeActual([
    row({ id: 'a', notes: 'lunch' }),
    row({ id: 'other', category: 'home' }),
    row({ id: 'open', category: null }),
    row({ id: 'back', amount: 700 }),
    row({ id: 's', is_parent: true, category: null, amount: -900 }),
    { id: 's1', parent_id: 's', is_child: true, category: 'food', 'category.name': 'Food', amount: -600 },
    { id: 's2', parent_id: 's', is_child: true, category: 'home', 'category.name': 'Home', amount: -300 },
    row({ id: 'loan', transfer_id: 'x' }),
  ]);
  const got = await readPurchases(client, 'food', '2026-12-23');
  assert.deepEqual(got.map((p) => [p.id, p.here, p.amount, p.parts.length, p.fixed]), [['a', -5000, -5000, 1, false], ['back', 700, 700, 1, false], ['s', -600, -900, 2, false], ['loan', -5000, -5000, 1, true]]);
  assert.equal(got[0].notes, 'lunch');
});

test('a sorted purchase can be moved and split too', async () => {
  const f = fakeActual([deposit({ amount: -30000 })]);
  const minus = (list) => list.map((p) => ({ ...p, amount: -p.amount }));
  assert.deepEqual(await reallocate(f.client, f.internal, 'd', minus(whole('phone')), minus(two)), { ok: true });
  assert.deepEqual(f.rows.filter((r) => r.is_child).map((r) => [r.category, r.amount]), [['phone', -17500], ['food', -12500]]);
  assert.deepEqual(await reallocate(f.client, f.internal, 'd', minus(two), minus(whole('food'))), { ok: true });
  assert.equal(f.rows[0].category, 'food');
});
