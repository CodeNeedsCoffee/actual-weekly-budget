import { test } from 'node:test';
import assert from 'node:assert/strict';
import { matchTransfers } from '../src/transfers.js';

const t = (id, amount, date, accountId) => ({ id, amount, date, accountId, account: accountId.toUpperCase() });

test('two sides of a transfer find each other, the nearest in time first, each once', () => {
  const found = matchTransfers([t('out', -6400, '2026-12-21', 'chk'), t('far', 6400, '2026-12-15', 'card'), t('in', 6400, '2026-12-19', 'card'), t('shop', -500, '2026-12-19', 'chk')]);
  assert.deepEqual(Object.fromEntries(found), { out: { id: 'in', account: 'CARD', date: '2026-12-19' }, in: { id: 'out', account: 'CHK', date: '2026-12-21' } });
});

test('the same account, another amount or weeks apart is no transfer', () => {
  assert.equal(matchTransfers([t('a', -100, '2026-12-01', 'chk'), t('b', 100, '2026-12-01', 'chk'), t('c', 101, '2026-12-01', 'card'), t('d', 100, '2026-12-20', 'card')]).size, 0);
});
