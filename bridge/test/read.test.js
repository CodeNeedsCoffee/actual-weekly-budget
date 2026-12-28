import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readCategories } from '../src/actual.js';

const q = () => {
  const chain = { filter: () => chain, select: () => chain };
  return chain;
};

test('reads each category with what was spent before and in this week, and the months since the start', async () => {
  const month = (m) => ({
    categoryGroups: [
      { name: 'Income', is_income: true, categories: [{ id: 'i', name: 'Pay', balance: 0 }] },
      {
        name: 'Food',
        categories: [
          m === '2026-11' ? { id: 'g', name: 'Groceries', budgeted: 12000, spent: -5000, balance: 9000 } : { id: 'g', name: 'Groceries', budgeted: 10000, spent: -8500, balance: 2000 },
          { id: 'h', name: 'Old', hidden: true, budgeted: 0, spent: 0, balance: 0 },
        ],
      },
      { name: 'Gone', hidden: true, categories: [{ id: 'x', name: 'X', budgeted: 0, spent: 0, balance: 0 }] },
    ],
  });
  const client = {
    q,
    getBudgetMonth: async (m) => month(m),
    runQuery: async () => ({
      data: [
        { category: 'g', amount: -3000, date: '2026-11-02' },
        { category: 'g', amount: -2500, date: '2026-11-22' },
        { category: 'g', amount: 500, date: '2026-11-23' }, // refund
      ],
    }),
  };
  const now = { id: 'g', name: 'Groceries', group: 'Food', budgeted: 12000, balance: 9000, spent: -5000, before: -3000, thisWeek: -2000 };
  assert.deepEqual(await readCategories(client, '2026-11-24', '2026-10'), [{ ...now, earlier: [{ budgeted: 10000, spent: -8500, rolledIn: 500 }] }]);
  assert.deepEqual(await readCategories(client, '2026-11-24', '2026-12'), [{ ...now, earlier: [] }]);
});
