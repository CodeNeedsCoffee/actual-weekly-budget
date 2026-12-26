import { test } from 'node:test';
import assert from 'node:assert/strict';
import { openBudget } from '../src/open_budget.js';

const dropped = () => Object.assign(new Error('unknown problem opening'), { code: 'network-failure' });
const script = (steps) => {
  const calls = [];
  const step = (name) => async () => { calls.push(name); const e = steps.shift(); if (e) throw e; };
  return { calls, client: { downloadBudget: step('download'), sync: step('sync') } };
};
const open = (s) => openBudget(s.client, 'b', { waitMs: 0 });

test('a clean start downloads once', async () => {
  const s = script([]);
  await open(s);
  assert.deepEqual(s.calls, ['download']);
});

test('a connection dropped while opening is followed by another pull, not a crash', async () => {
  const s = script([dropped()]);
  await open(s);
  assert.deepEqual(s.calls, ['download', 'sync']);
});

test('starts the download again when the budget is not open yet', async () => {
  const s = script([dropped(), new TypeError('no budget open')]);
  await open(s);
  assert.deepEqual(s.calls, ['download', 'sync', 'download']);
});

test('gives up after a few tries with the first error, and at once when trying again cannot help', async () => {
  const first = dropped();
  const s = script([first, ...Array.from({ length: 9 }, dropped)]);
  await assert.rejects(open(s), (e) => e === first);
  assert.equal(s.calls.length, 7);
  const wrong = script([Object.assign(new Error('nope'), { code: 'budget-not-found' })]);
  await assert.rejects(open(wrong), /nope/);
  assert.deepEqual(wrong.calls, ['download']);
});
