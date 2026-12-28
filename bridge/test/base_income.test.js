import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readBalancingMonths } from '../src/actual.js';

test('the income override stops after its last month, then the budgeted income counts', async () => {
  // Received 5,000 each month against 4,000 budgeted.
  const client = { getBudgetMonth: async () => ({ categoryGroups: [{ is_income: true, categories: [{ id: 'p', name: 'Pay', budgeted: 400000, balance: -100000 }] }] }) };
  const surplus = async (o) => (await readBalancingMonths(client, ['2026-12', '2027-01'], { baseIncome: { Pay: 300000 }, ...o })).map((m) => m.surplus);
  assert.deepEqual(await surplus({}), [200000, 200000]);
  assert.deepEqual(await surplus({ baseIncomeUntil: '2026-12' }), [200000, 100000]);
});
