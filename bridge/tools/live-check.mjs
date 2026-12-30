// Runs the real bridge against a real, throwaway Actual server with made-up data, for what the unit tests cannot
// see: whether the pinned Actual client still works, including the calls that are not public API (split, transfer and undo).
// Needs @actual-app/sync-server installed somewhere:  node tools/live-check.mjs <folder with its node_modules>
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtempSync, mkdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { randomUUID } from 'node:crypto';
import { join, resolve } from 'node:path';
import assert from 'node:assert/strict';

const bridgeDir = resolve(import.meta.dirname, '..');
const bin = join(resolve(process.argv[2] ?? '.'), 'node_modules/.bin/actual-server');
const work = mkdtempSync(join(tmpdir(), 'live-check-'));
const dir = (n) => { const d = join(work, n); mkdirSync(d, { recursive: true }); return d; };
const ports = { server: 5916, proxy: 5917, bridge: 8917 };
const url = (p) => `http://127.0.0.1:${ports[p]}`;
const made = randomUUID(); // the throwaway server's password
const logs = {};
const running = [];

function start(name, cmd, args, opts) {
  const p = spawn(cmd, args, { ...opts, stdio: ['ignore', 'pipe', 'pipe'] });
  logs[name] = '';
  for (const s of [p.stdout, p.stderr]) s.on('data', (d) => (logs[name] += d));
  running.push(p);
  return p;
}
async function until(name, what, p) {
  for (let i = 0; i < 120; i++) {
    if (p?.exitCode != null) throw new Error(`${name} stopped`);
    try { if ((await fetch(what)).ok) return; } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`${name} did not start`);
}

// Stands in front of the server and can hang up on the next pull, as the real one does after a slow start.
let hangUp = false, hungUp = 0;
const proxy = createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  if (hangUp && req.url === '/sync/sync') { hangUp = false; hungUp++; return req.socket.destroy(); }
  const { host, connection, 'content-length': _l, ...headers } = req.headers;
  const r = await fetch(url('server') + req.url, { method: req.method, headers, body: chunks.length ? Buffer.concat(chunks) : undefined });
  const body = Buffer.from(await r.arrayBuffer());
  const out = Object.fromEntries(r.headers);
  for (const k of ['content-encoding', 'content-length', 'transfer-encoding', 'connection']) delete out[k];
  res.writeHead(r.status, out).end(body);
});

const tokens = { Ann: 'a'.repeat(32), Ben: 'b'.repeat(32) };
const call = async (who, method, path, body) => {
  const r = await fetch(url('bridge') + path, {
    method,
    headers: { authorization: `Bearer ${tokens[who]}`, ...(body && { 'content-type': 'application/json' }) },
    body: body && JSON.stringify(body),
  });
  return { status: r.status, body: await r.json() };
};

try {
  const server = start('server', bin, [], { env: { ...process.env, ACTUAL_DATA_DIR: dir('server'), ACTUAL_PORT: ports.server, ACTUAL_HOSTNAME: '127.0.0.1' } });
  await until('server', `${url('server')}/info`, server);
  const serverVersion = (await (await fetch(`${url('server')}/info`)).json()).build.version;
  await fetch(`${url('server')}/account/bootstrap`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ password: made }) });
  await new Promise((r) => proxy.listen(ports.proxy, '127.0.0.1', r));

  // A made-up budget.
  const api = await import('@actual-app/api');
  await api.init({ dataDir: dir('seed'), serverURL: url('server'), password: made });
  await api.runImport('live check', async () => {});
  const group = await api.createCategoryGroup({ name: 'Everyday' });
  const food = await api.createCategory({ name: 'Food', group_id: group });
  const home = await api.createCategory({ name: 'Home', group_id: group });
  const account = await api.createAccount({ name: 'Checking' }, 100000);
  const today = new Date().toLocaleDateString('en-CA');
  await api.setBudgetAmount(today.slice(0, 7), food, 40000);
  await api.addTransactions(account, [{ date: today, amount: -8241, payee_name: 'Shop', imported_payee: 'SHOP' }]);
  // A card payment as the bank reports it, twice; one whose other side never came; and last week's spending.
  const card = await api.createAccount({ name: 'Card' }, 0);
  await api.addTransactions(account, [
    { date: today, amount: -6400, payee_name: 'Card payment', imported_payee: 'CARD PAYMENT' },
    { date: today, amount: -5000, payee_name: 'To the card', imported_payee: 'TO THE CARD' },
  ]);
  await api.addTransactions(account, [{ date: today, amount: 30000, payee_name: 'Friends', imported_payee: 'FRIENDS' }]);
  await api.addTransactions(card, [{ date: today, amount: 6400, payee_name: 'Payment', imported_payee: 'PAYMENT' }]);
  const sunday = new Date(Date.parse(today) - new Date(today).getUTCDay() * 86400000);
  const lastWeek = new Date(sunday - 86400000).toISOString().slice(0, 10);
  const wrapable = lastWeek.slice(0, 7) === today.slice(0, 7); // the week before is in this month
  if (wrapable) await api.addTransactions(account, [{ date: lastWeek, amount: -4500, payee_name: 'Shop', category: home }]);
  await api.sync();
  const budgetId = (await api.getBudgets()).find((b) => b.groupId).groupId;
  await api.shutdown();

  const bridge = async () => {
    const p = start('bridge', process.execPath, ['src/main.js'], {
      cwd: bridgeDir,
      env: {
        ...process.env, ACTUAL_URL: url('proxy'), ACTUAL_PASSWORD: made, ACTUAL_BUDGET_ID: budgetId, DATA_DIR: dir('bridge'), WORK_DIR: dir('copy'),
        PORT: ports.bridge, HOST: '127.0.0.1', BANK_SYNC_HOURS: '0', BRIDGE_TOKEN: tokens.Ann, BRIDGE_NAME: 'Ann', BRIDGE_TOKEN_2: tokens.Ben, BRIDGE_NAME_2: 'Ben',
      },
    });
    await until('bridge', `${url('bridge')}/health`, p);
    return p;
  };

  const first = await bridge();
  const health = (await call('Ann', 'GET', '/health')).body;
  assert.equal(health.apiClientVersion, serverVersion, 'client and server versions differ');
  for (const p of ['/summary', '/weekly', '/forecast', '/categories', '/balancing/log', '/sync/status', `/recovery?from=${today.slice(0, 7)}`]) {
    assert.equal((await call('Ben', 'GET', p)).status, 200, p);
  }

  const inbox = async (who) => (await call(who, 'GET', '/transactions/uncategorized')).body.transactions;
  const before = await inbox('Ann');
  const shop = before.find((t) => t.amount === -8241);
  assert.deepEqual(await inbox('Ben'), before);
  const at = `/transactions/${shop.id}`;

  // Both sort the same purchase at once: one wins, the other is told, nothing is overwritten.
  const both = await Promise.all([call('Ann', 'POST', `${at}/category`, { categoryId: food }), call('Ben', 'POST', `${at}/category`, { categoryId: home })]);
  assert.deepEqual(both.map((r) => r.status).sort(), [200, 409]);
  const won = both[0].status === 200 ? food : home;
  assert.equal(both.find((r) => r.status === 409).body.now, won === food ? 'Food' : 'Home');
  assert.equal((await call('Ann', 'POST', `${at}/uncategorize`, { categoryId: won })).status, 200);
  assert.deepEqual(await inbox('Ben'), before);

  // Split and undo, which rest on calls that are not public API.
  assert.equal((await call('Ben', 'POST', `${at}/split`, { parts: [{ categoryId: food, percent: 50 }, { categoryId: home }] })).status, 200);
  assert.equal((await call('Ann', 'POST', `${at}/category`, { categoryId: food })).status, 409);
  assert.equal((await inbox('Ann')).length, before.length - 1);
  assert.equal((await call('Ben', 'POST', `${at}/uncategorize`, { split: true })).status, 200);
  assert.deepEqual(await inbox('Ann'), before);

  // A sorted purchase shows in its budget, and can be moved and split from there.
  const listed = async (id) => (await call('Ann', 'GET', `/purchases?category=${id}`)).body.purchases.filter((p) => p.id === shop.id).map((p) => [p.here, p.parts.length, p.fixed]);
  const one = (categoryId) => [{ categoryId, amount: -8241 }], halves = [{ categoryId: food, amount: -8000 }, { categoryId: home, amount: -241 }];
  assert.equal((await call('Ann', 'POST', `${at}/category`, { categoryId: food })).status, 200);
  assert.deepEqual([await listed(food), await listed(home)], [[[-8241, 1, false]], []]);
  assert.equal((await call('Ben', 'POST', `/purchases/${shop.id}`, { was: one(food), parts: halves })).status, 200);
  assert.deepEqual([await listed(food), await listed(home)], [[[-8000, 2, false]], [[-241, 2, false]]]);
  assert.equal((await call('Ann', 'POST', `/purchases/${shop.id}`, { was: one(food), parts: one(home) })).status, 409);
  assert.equal((await call('Ann', 'POST', `/purchases/${shop.id}`, { was: halves, parts: one(home) })).status, 200);
  assert.deepEqual([await listed(food), await listed(home)], [[], [[-8241, 1, false]]]);
  assert.equal((await call('Ann', 'POST', `${at}/uncategorize`, { categoryId: home })).status, 200);
  assert.deepEqual(await inbox('Ann'), before);

  // Money for this week from one budget to another, and back.
  {
    const week = async () => (await call('Ann', 'GET', '/weekly')).body.categories.map((c) => [c.id, c.remainingThisWeek, c.usual]);
    const start = await week();
    const room = start.find(([id]) => id === food)[1];
    const moved = await call('Ann', 'POST', '/budgets/move', { fromId: food, toId: home, amount: 500 });
    assert.equal(moved.status, room >= 500 ? 200 : 409);
    if (moved.status === 200) {
      assert.deepEqual(await week(), start.map(([id, left, usual]) => [id, left + (id === food ? -500 : 500), usual]));
      assert.equal((await call('Ben', 'POST', '/balancing/revert', { id: moved.body.logId })).status, 200);
      assert.deepEqual(await week(), start);
    }
  }

  // A deposit over several budgets by exact amounts, then differently, then all in one, then back in the inbox.
  const paid = before.find((t) => t.amount === 30000);
  const amounts = (a, b) => [{ categoryId: food, amount: a }, { categoryId: home, amount: b }];
  const deposits = async () => (await call('Ann', 'GET', '/deposits')).body.deposits.map((d) => [d.id, d.payee, d.parts.map((p) => [p.name, p.amount]).sort()]);
  assert.deepEqual(await deposits(), []);
  const spentBefore = (await call('Ann', 'GET', '/weekly')).body.categories.find((c) => c.id === home).monthRemaining;
  assert.equal((await call('Ann', 'POST', `/transactions/${paid.id}/split`, { parts: amounts(17500, 10000) })).status, 400);
  assert.equal((await call('Ann', 'POST', `/transactions/${paid.id}/split`, { parts: amounts(17500, 12500) })).status, 200);
  assert.deepEqual(await deposits(), [[paid.id, 'FRIENDS', [['Food', 17500], ['Home', 12500]]]]);
  assert.equal((await call('Ann', 'GET', '/weekly')).body.categories.find((c) => c.id === home).monthRemaining, spentBefore + 12500);
  assert.equal((await call('Ben', 'POST', `/deposits/${paid.id}`, { was: amounts(17500, 12500), parts: amounts(25000, 5000) })).status, 200);
  assert.equal((await call('Ann', 'POST', `/deposits/${paid.id}`, { was: amounts(17500, 12500), parts: amounts(1, 29999) })).status, 409);
  assert.deepEqual(await deposits(), [[paid.id, 'FRIENDS', [['Food', 25000], ['Home', 5000]]]]);
  assert.equal((await call('Ann', 'POST', `/deposits/${paid.id}`, { was: amounts(25000, 5000), parts: [{ categoryId: home, amount: 30000 }] })).status, 200);
  assert.deepEqual(await deposits(), [[paid.id, 'FRIENDS', [['Home', 30000]]]]);
  assert.equal((await call('Ann', 'POST', `/transactions/${paid.id}/uncategorize`, { categoryId: home })).status, 200);
  assert.deepEqual(await inbox('Ann'), before);

  // Transfers: link the two sides and undo it, then let Actual make a missing side and undo that.
  const out = before.find((t) => t.amount === -6400), into = before.find((t) => t.amount === 6400), alone = before.find((t) => t.amount === -5000);
  assert.equal(out.transfer.id, into.id);
  assert.equal(into.transfer.id, out.id);
  const linked = await Promise.all([call('Ann', 'POST', `/transactions/${out.id}/transfer`, { otherId: into.id }), call('Ben', 'POST', `/transactions/${into.id}/category`, { categoryId: food })]);
  assert.deepEqual(linked.map((r) => r.status), [200, 409]);
  assert.equal((await inbox('Ann')).length, before.length - 2);
  assert.equal((await call('Ben', 'POST', `/transactions/${out.id}/uncategorize`, { transfer: true })).status, 200);
  assert.deepEqual(await inbox('Ann'), before);
  const cardId = (await call('Ann', 'GET', '/transactions/uncategorized')).body.accounts.find((a) => a.name === 'Card').id;
  assert.equal((await call('Ann', 'POST', `/transactions/${alone.id}/transfer`, { accountId: cardId })).status, 200);
  assert.equal((await inbox('Ann')).length, before.length - 1);
  assert.equal((await call('Ann', 'POST', `/transactions/${alone.id}/uncategorize`, { transfer: true })).status, 200);
  assert.deepEqual(await inbox('Ann'), before);

  // The weekly wrap-up: cover part of it, and take it back.
  if (wrapable) {
    const week = async () => Object.fromEntries((await call('Ann', 'GET', '/weekly')).body.categories.map((c) => [c.id, c]));
    const start = await week();
    const wrap = (await call('Ann', 'GET', '/wrap')).body;
    assert.equal(wrap.over.find((o) => o.id === home).amount, 4500);
    const applied = await call('Ann', 'POST', '/wrap/apply', { to: wrap.to, moves: [{ fromId: food, toId: home, amount: 1500 }] });
    assert.equal(applied.status, 200);
    const part = await week();
    assert.deepEqual([part[home].carry, part[food].carry], [-3000, start[food].carry - 1500]);
    assert.deepEqual([part[home].usual, part[food].usual], [start[home].usual, start[food].usual]);
    assert.equal((await call('Ben', 'POST', '/balancing/revert', { id: applied.body.logId })).status, 200);
    assert.deepEqual(await week(), start);
  } else console.log('the weekly wrap-up was not tried: last week was in another month');

  // Closing a month: always the one before, and on its last day the month itself. Both people see it.
  {
    const months = async (who) => (await call(who, 'GET', '/months')).body.months;
    const { month } = (await months('Ann'))[0];
    assert.equal((await call('Ann', 'POST', '/months/close', { month })).status, 200);
    assert.equal((await months('Ben'))[0].closed.by, 'Ann');
    assert.equal((await call('Ben', 'POST', '/months/close', { month, again: true })).status, 200);
    assert.equal((await months('Ann'))[0].closed, null);
    assert.equal((await call('Ann', 'GET', `/rebalance/proposal?from=${month}&to=${month}`)).status, 200);
  }

  // A connection dropped while the budget is opening must not take the bridge down.
  first.kill();
  await new Promise((r) => first.once('exit', r));
  hangUp = true;
  await bridge();
  assert.equal(hungUp, 1, 'the dropped connection was not exercised');
  assert.match(logs.bridge, /trying again/);
  assert.deepEqual(await inbox('Ann'), before);
  console.log(`live check passed with Actual ${serverVersion}`);
} catch (e) {
  for (const [n, l] of Object.entries(logs)) console.error(`--- ${n}\n${l.slice(-3000)}`);
  console.error(e);
  process.exitCode = 1;
} finally {
  proxy.close();
  proxy.closeAllConnections();
  for (const p of running) p.kill();
  await new Promise((r) => setTimeout(r, 500));
  rmSync(work, { recursive: true, force: true });
}
process.exit();
