import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createFreshness } from '../src/freshness.js';

const deferred = () => {
  let resolve, reject;
  const promise = new Promise((a, b) => { resolve = a; reject = b; });
  return { promise, resolve, reject };
};

test('reads that arrive together share one pull, and a recent pull is reused', async () => {
  let pulls = 0, t = 0;
  const f = createFreshness({ pull: async () => { pulls++; }, now: () => t });
  await Promise.all([f.read(), f.read(), f.read()]);
  t = 2000;
  await f.read();
  assert.equal(pulls, 1);
  t = 4000;
  await f.read();
  assert.equal(pulls, 2);
});

test('a slow pull does not hold a read up, and keeps going', async () => {
  const d = deferred();
  let pulls = 0;
  const f = createFreshness({ pull: () => { pulls++; return d.promise; }, maxWaitMs: 20 });
  const began = Date.now();
  await f.read();
  assert.ok(Date.now() - began < 1000);
  await f.read();
  assert.equal(pulls, 1); // still the same one
  d.resolve();
  await d.promise;
});

test('a failed pull is reported but does not fail the read, and is tried again', async () => {
  const errors = [];
  let pulls = 0;
  const f = createFreshness({ pull: async () => { pulls++; throw new Error('down'); }, onError: (e) => errors.push(e.message) });
  await f.read();
  await f.read();
  assert.equal(pulls, 2);
  assert.deepEqual(errors, ['down', 'down']);
});

test('strict waits for a pull that starts after the call, and passes on its failure', async () => {
  const first = deferred();
  let pulls = 0;
  const f = createFreshness({ pull: () => (++pulls === 1 ? first.promise : Promise.resolve()), maxWaitMs: 5 });
  await f.read();
  const strict = f.strict();
  first.resolve();
  await strict;
  assert.equal(pulls, 2);
  const bad = createFreshness({ pull: async () => { throw new Error('down'); } });
  await assert.rejects(bad.strict(), /down/);
});

test('strict survives one dropped connection', async () => {
  let pulls = 0;
  const f = createFreshness({ pull: async () => { if (++pulls === 1) throw new Error('other side closed'); } });
  await f.strict();
  assert.equal(pulls, 2);
});
