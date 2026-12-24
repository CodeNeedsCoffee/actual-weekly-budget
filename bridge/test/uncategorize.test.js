import { test } from 'node:test';
import assert from 'node:assert/strict';
import { uncategorizeExisting } from '../src/actual.js';

// Answers transaction lookups by id or by parent_id from a list, and records writes.
function fakeClient(rows) {
  const writes = [];
  const client = {
    q: () => {
      const c = { filter: (f) => ((c.f = f), c), select: () => c, options: () => c };
      return c;
    },
    runQuery: async ({ f }) => ({ data: rows.filter((r) => Object.entries(f).every(([k, v]) => r[k] === v)) }),
    updateTransaction: async (id, fields) => writes.push([id, fields]),
  };
  return { client, internal: { send: async (name, args) => writes.push([name, args]) }, writes };
}
const run = (rows, expected, id = 't') => {
  const f = fakeClient(rows);
  return uncategorizeExisting(f.client, f.internal, id, expected).then((res) => ({ res, writes: f.writes }));
};

test('clears the category only while it is still the one that was saved', async () => {
  assert.deepEqual(await run([{ id: 't', category: 'c1' }], { categoryId: 'c1' }), { res: { ok: true }, writes: [['t', { category: null }]] });
  assert.deepEqual(await run([{ id: 't', category: 'c2' }], { categoryId: 'c1' }), { res: { error: 'changed since' }, writes: [] });
  assert.deepEqual(await run([{ id: 't', category: null }], { categoryId: 'c1' }), { res: { ok: true }, writes: [] });
  assert.deepEqual((await run([], { categoryId: 'c1' })).res, { error: 'not found' });
});

test('merges a split in one batch and gives the payee back', async () => {
  const rows = [
    { id: 't', is_parent: true, category: null, payee: null },
    { id: 'a', is_child: true, parent_id: 't', payee: 'p' },
    { id: 'b', is_child: true, parent_id: 't', payee: 'p' },
  ];
  assert.deepEqual(await run(rows, { split: true }), {
    res: { ok: true },
    writes: [['transactions-batch-update', { deleted: [{ id: 'a' }, { id: 'b' }], updated: [{ id: 't', is_parent: false, category: null, error: null, payee: 'p' }] }]],
  });
  assert.deepEqual((await run(rows, { categoryId: 'c1' })).res, { error: 'changed since' });
  rows[2].payee = 'other';
  assert.deepEqual(await run(rows, { split: true }), { res: { error: 'changed since' }, writes: [] });
});
