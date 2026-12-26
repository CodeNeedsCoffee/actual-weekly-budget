import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createBankSync } from '../src/bank_sync.js';
import { loadConfig } from '../src/config.js';

const HOUR = 3_600_000;
function setup({ hoursAgo = [30], result = { ok: true }, everyHours = 6 } = {}) {
  const s = { t: 1e12, runs: 0, result, hoursAgo };
  const quiet = { log() {}, error() {} };
  const actual = { syncStatus: async () => s.hoursAgo.map((h) => ({ hoursAgo: h })), runSync: async () => { s.runs++; await new Promise((r) => setTimeout(r, 5)); return s.result; } };
  s.bank = createBankSync({ actual, everyHours, now: () => s.t, log: quiet });
  return s;
}

test('runs when any account is due, and not when all are fresh or none are linked', async () => {
  const s = setup({ hoursAgo: [1, 7] });
  assert.equal(await s.bank.tick(), true);
  assert.equal(s.runs, 1);
  for (const hoursAgo of [[1, 2], []]) assert.equal(await setup({ hoursAgo }).bank.tick(), false);
  assert.equal(await setup({ hoursAgo: [null] }).bank.tick(), true);
  assert.equal(await setup({ everyHours: 0 }).bank.tick(), false);
});

test('a failed run waits as long as a good one, so the daily limit is safe', async () => {
  const s = setup({ result: { ok: false, error: 'x' } });
  await s.bank.tick();
  assert.equal(s.bank.status().failing, true);
  s.t += 5 * HOUR;
  assert.equal(await s.bank.tick(), false);
  s.t += HOUR;
  s.result = { ok: true };
  assert.equal(await s.bank.tick(), true);
  assert.deepEqual(s.bank.status(), { everyHours: 6, failing: false });
});

test('never two runs at once, whoever asks', async () => {
  const s = setup();
  const [a, b, c] = await Promise.all([s.bank.run(), s.bank.run(), s.bank.tick()]);
  assert.deepEqual([a, b, c], [{ ok: true }, null, false]);
  assert.equal(s.runs, 1);
});

test('config: every 12 hours unless set, and never often enough to hit the limit', () => {
  const env = { BRIDGE_TOKEN: 'x'.repeat(32), ACTUAL_URL: 'u', ACTUAL_PASSWORD: 'p', ACTUAL_BUDGET_ID: 'b' };
  assert.equal(loadConfig(env).bankSyncHours, 12);
  assert.equal(loadConfig({ ...env, BANK_SYNC_HOURS: '0' }).bankSyncHours, 0);
  assert.throws(() => loadConfig({ ...env, BANK_SYNC_HOURS: '2' }), /6 or more/);
});
