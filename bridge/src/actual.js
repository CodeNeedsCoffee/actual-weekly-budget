import * as api from '@actual-app/api';
import apiCjs from '@actual-app/api';
import { splitActions, addsUp } from './splits.js';
import { createFreshness } from './freshness.js';
import { openBudget } from './open_budget.js';
import { accountSyncStatus } from './sync_status.js';
import { mkdirSync, readFileSync } from 'node:fs';
import { weekInMonth, monthBounds, localDate } from './weekly.js';

const monthList = (from, to) => {
  const out = [];
  let [y, m] = from.split('-').map(Number);
  for (let k = from; k <= to; k = `${y}-${String(m).padStart(2, '0')}`) {
    out.push(k);
    if (++m > 12) { m = 1; y++; }
  }
  return out;
};

// What weeklyPosition needs for every live (not hidden, not income) category, in the order of the budget.
// `since` is the month the weekly budgets began; the finished months from there on are listed in `earlier`.
export async function readCategories(client, today, since = '') {
  const month = today.slice(0, 7);
  const months = monthList(since && since < month ? since : month, month);
  const budgets = [];
  for (const m of months) {
    const bm = await client.getBudgetMonth(m);
    budgets.push(new Map(bm.categoryGroups.flatMap((g) => g.categories.map((c) => [c.id, c]))));
    if (m === month) budgets.groups = bm.categoryGroups;
  }
  const { from, to } = weekInMonth(today);
  const { data } = await client.runQuery(
    client
      .q('transactions')
      .filter({ date: { $gte: monthBounds(today).start, $lte: to }, category: { $ne: null }, 'account.offbudget': false })
      .select(['category', 'amount', 'date']),
  );
  const before = new Map(), thisWeek = new Map();
  for (const t of data) {
    const sums = t.date < from ? before : thisWeek;
    sums.set(t.category, (sums.get(t.category) ?? 0) + t.amount);
  }
  const rolledIn = (c) => c.balance - c.budgeted - c.spent;
  const out = [];
  for (const g of budgets.groups) {
    if (g.is_income || g.hidden) continue;
    for (const c of g.categories) {
      if (c.hidden) continue;
      out.push({
        id: c.id,
        name: c.name,
        group: g.name,
        budgeted: c.budgeted,
        balance: c.balance,
        spent: c.spent,
        before: before.get(c.id) ?? 0,
        thisWeek: thisWeek.get(c.id) ?? 0,
        earlier: budgets
          .slice(0, -1)
          .map((m) => m.get(c.id))
          .filter(Boolean)
          .map((e) => ({ budgeted: e.budgeted, spent: e.spent, rolledIn: rolledIn(e) })),
      });
    }
  }
  return out;
}

// Live, selectable categories (expense and income), keyed by id.
export async function readCategoryList(client) {
  const groups = await client.getCategoryGroups();
  return groups
    .filter((g) => !g.hidden)
    .flatMap((g) =>
      g.categories
        .filter((c) => !c.hidden)
        .map((c) => ({ id: c.id, name: c.name, group: g.name, isIncome: !!g.is_income })),
    );
}

// On-budget, non-transfer, non-split-parent transactions with no category.
export async function readUncategorized(client) {
  const { data } = await client.runQuery(
    client
      .q('transactions')
      .filter({
        category: null,
        is_parent: false,
        'account.offbudget': false,
        'payee.transfer_acct': null,
      })
      .select(['id', 'date', 'amount', 'payee.name', 'imported_payee', 'account', 'account.name', 'notes'])
      .orderBy({ date: 'desc' }),
  );
  return data.map((t) => ({
    id: t.id,
    accountId: t.account,
    date: t.date,
    amount: t.amount,
    payee: t.imported_payee || t['payee.name'] || '',
    account: t['account.name'],
    notes: t.notes ?? '',
  }));
}

// Categorized transactions from the last year, used to learn payee -> category.
export async function readHistory(client, sinceDate) {
  const { data } = await client.runQuery(
    client
      .q('transactions')
      .filter({ category: { $ne: null }, date: { $gte: sinceDate } })
      .select(['imported_payee', 'payee.name', 'category']),
  );
  return data.map((t) => ({ payee: t.imported_payee || t['payee.name'] || '', categoryId: t.category }));
}

// Splits an existing transaction by applying rule-style actions directly (no rule is created).
// Uses the client's internal `rule-apply-actions` handler, which is not a public API, so the
// bridge pins the client version and this is covered by the live checks in docs/DEV.md.
export async function splitExisting(client, internal, id, parts) {
  const { data } = await client.runQuery(
    client.q('transactions').filter({ id }).select(['*']).options({ splits: 'all' }),
  );
  const t = data[0];
  if (!t) return { error: 'not found' };
  if (t.is_parent || t.is_child) return { error: 'already split' };
  if (t.category || t.transfer_id) return { error: 'already sorted', categoryId: t.category };
  if (!addsUp(parts, t.amount)) return { error: 'does not add up' };
  const res = await internal.send('rule-apply-actions', { transactions: [t], actions: splitActions(parts) });
  if (!res || res.errors?.length) return { error: 'split failed' };
  return { ok: true };
}

// Files a transaction under a category, but never over someone else's choice: two people can have the same
// purchase in front of them. Saving the same category again (a retry) is fine.
export async function categorizeExisting(client, id, categoryId) {
  const { data } = await client.runQuery(client.q('transactions').filter({ id }).select(['*']).options({ splits: 'all' }));
  const t = data.find((x) => x.id === id);
  if (!t) return { error: 'not found' };
  if (t.is_parent) return { error: 'already split' };
  if (t.category === categoryId) return { ok: true };
  if (t.category || t.transfer_id) return { error: 'already sorted', categoryId: t.category };
  await client.updateTransaction(id, { category: categoryId });
  return { ok: true };
}

// Puts a transaction back in the inbox: clears its category, or merges its split parts back into one.
// `expected` is what the caller saved ({ categoryId } or { split: true }); anything else means it was changed
// since, so it is left alone. The parts go and the parent is restored in one batch (also not a public API):
// deleting them one by one leaves a half-split transaction, and splitting had moved the payee to the parts.
export async function uncategorizeExisting(client, internal, id, expected) {
  const { data } = await client.runQuery(client.q('transactions').filter({ id }).select(['*']).options({ splits: 'all' }));
  const t = data.find((x) => x.id === id);
  if (!t) return { error: 'not found' };
  if (t.is_child) return { error: 'changed since' };
  if (!t.is_parent) {
    if (expected.split) return t.category ? { error: 'changed since' } : { ok: true };
    if (!t.category) return { ok: true }; // already back
    if (t.category !== expected.categoryId) return { error: 'changed since' };
    await client.updateTransaction(id, { category: null });
    return { ok: true };
  }
  if (!expected.split) return { error: 'changed since' };
  const { data: parts } = await client.runQuery(
    client.q('transactions').filter({ parent_id: id }).select(['id', 'payee']).options({ splits: 'all' }),
  );
  const payees = new Set(parts.map((p) => p.payee));
  if (parts.length === 0 || (!t.payee && payees.size > 1)) return { error: 'changed since' };
  await internal.send('transactions-batch-update', {
    deleted: parts.map((p) => ({ id: p.id })),
    updated: [{ id, is_parent: false, category: null, error: null, payee: t.payee ?? parts[0].payee }],
  });
  return { ok: true };
}

// Money that came in since `since` and is already sorted, newest first, with the categories it went to. Transfers
// are left out, and so are deposits with a transfer among their parts: taking those apart would undo the transfer.
export async function readDeposits(client, since) {
  const { data } = await client.runQuery(
    client
      .q('transactions')
      .filter({ date: { $gte: since }, 'account.offbudget': false })
      .select(['id', 'date', 'amount', 'category', 'category.name', 'is_parent', 'is_child', 'parent_id', 'transfer_id', 'payee.name', 'imported_payee', 'account.name', 'starting_balance_flag'])
      .orderBy({ date: 'desc' })
      .options({ splits: 'all' }),
  );
  const children = new Map();
  for (const t of data) if (t.is_child) children.set(t.parent_id, [...(children.get(t.parent_id) ?? []), t]);
  const out = [];
  for (const t of data) {
    if (t.is_child || t.amount <= 0 || t.transfer_id || t.starting_balance_flag) continue;
    const parts = t.is_parent ? children.get(t.id) ?? [] : [t];
    if (!parts.length || parts.some((p) => p.transfer_id) || (!t.is_parent && !t.category)) continue;
    out.push({
      id: t.id,
      date: t.date,
      amount: t.amount,
      payee: t.imported_payee || t['payee.name'] || parts[0]['payee.name'] || '',
      account: t['account.name'],
      parts: parts.map((p) => ({ categoryId: p.category ?? null, name: p['category.name'] ?? null, amount: p.amount })),
    });
  }
  return out;
}

// What makes up one category's month up to the end of this week, newest first: purchases, and money that came back.
// `here` is the part in this category, `parts` is all of it. `fixed` ones are tied to another account, or are an
// opening balance, so they cannot be moved.
export async function readPurchases(client, categoryId, today) {
  const { data } = await client.runQuery(
    client
      .q('transactions')
      .filter({ date: { $gte: monthBounds(today).start, $lte: weekInMonth(today).to }, 'account.offbudget': false })
      .select(['id', 'date', 'amount', 'category', 'category.name', 'is_parent', 'is_child', 'parent_id', 'transfer_id', 'payee.name', 'imported_payee', 'account.name', 'starting_balance_flag', 'notes'])
      .orderBy({ date: 'desc' })
      .options({ splits: 'all' }),
  );
  const children = new Map();
  for (const t of data) if (t.is_child) children.set(t.parent_id, [...(children.get(t.parent_id) ?? []), t]);
  const out = [];
  for (const t of data) {
    if (t.is_child) continue;
    const parts = t.is_parent ? children.get(t.id) ?? [] : [t];
    const here = parts.filter((p) => p.category === categoryId);
    if (!here.length) continue;
    out.push({
      id: t.id,
      date: t.date,
      amount: t.amount,
      here: here.reduce((s, p) => s + p.amount, 0),
      payee: t.imported_payee || t['payee.name'] || parts[0]['payee.name'] || '',
      account: t['account.name'],
      notes: t.notes ?? '',
      parts: parts.map((p) => ({ categoryId: p.category ?? null, name: p['category.name'] ?? null, amount: p.amount })),
      fixed: !t.amount || !!t.starting_balance_flag || !!t.transfer_id || parts.some((p) => p.transfer_id),
    });
  }
  return out;
}

// Puts a purchase or deposit that is already sorted into other categories: one, or several with an amount each. `was`
// is what the caller saw; when it is no longer like that, someone changed it since and it is left alone.
export async function reallocate(client, internal, id, was, parts) {
  const read = async (f) => (await client.runQuery(client.q('transactions').filter(f).select(['*']).options({ splits: 'all' }))).data;
  const t = (await read({ id })).find((x) => x.id === id);
  if (!t) return { error: 'not found' };
  const now = t.is_parent ? await read({ parent_id: id }) : [t];
  if (t.is_child || !t.amount || t.starting_balance_flag || t.transfer_id || now.some((p) => p.transfer_id)) return { error: 'cannot be moved' };
  const print = (list, category) => list.map((p) => `${p[category] ?? ''}:${p.amount}`).sort().join();
  if (print(now, 'category') !== print(was, 'categoryId')) return { error: 'changed since' };
  if (!addsUp(parts, t.amount)) return { error: 'does not add up' };
  if (print(was, 'categoryId') === print(parts, 'categoryId')) return { ok: true };
  if (t.is_parent || t.category) {
    const cleared = await uncategorizeExisting(client, internal, id, t.is_parent ? { split: true } : { categoryId: t.category });
    if (cleared.error) return cleared;
  }
  return parts.length === 1 ? categorizeExisting(client, id, parts[0].categoryId) : splitExisting(client, internal, id, parts);
}

// Money that went from one account to the other, as Actual stores it: both sides point at each other and carry the
// other account's own payee, and neither has a category. `other` is the matching transaction ({ otherId }), or the
// account where Actual should make the missing side ({ accountId }). Returns what linking replaced, for the undo.
// Linking two existing transactions uses the same internal batch update as Actual's own "Make transfer".
export async function linkTransfer(client, internal, id, { otherId, accountId }) {
  const wanted = otherId ? [id, otherId] : [id];
  const { data } = await client.runQuery(client.q('transactions').filter({ id: { $oneof: wanted } }).select(['*']).options({ splits: 'all' }));
  const t = data.find((x) => x.id === id);
  const other = otherId && data.find((x) => x.id === otherId);
  if (!t || (otherId && !other)) return { error: 'not found' };
  for (const x of other ? [t, other] : [t]) {
    if (x.is_parent || x.is_child) return { error: 'already split' };
    if (x.category || x.transfer_id) return { error: 'already sorted', categoryId: x.category };
  }
  if (other ? other.account === t.account || other.amount !== -t.amount : accountId === t.account) return { error: 'does not match' };
  const accounts = (await client.getAccounts()).filter((a) => !a.offbudget && !a.closed);
  const target = other ? other.account : accountId;
  if (![t.account, target].every((a) => accounts.some((x) => x.id === a))) return { error: 'does not match' };
  const payees = new Map((await client.getPayees()).filter((p) => p.transfer_acct).map((p) => [p.transfer_acct, p.id]));
  if (!payees.has(target) || !payees.has(t.account)) return { error: 'does not match' };
  if (other) {
    await internal.send('transactions-batch-update', {
      updated: [
        { id, payee: payees.get(target), transfer_id: otherId, category: null },
        { id: otherId, payee: payees.get(t.account), transfer_id: id, category: null },
      ],
      runTransfers: false,
    });
    return { ok: true, undo: { otherId, payee: t.payee ?? null, otherPayee: other.payee ?? null } };
  }
  await internal.send('transactions-batch-update', { updated: [{ id, payee: payees.get(target), category: null }] });
  return { ok: true, undo: { made: true, payee: t.payee ?? null } };
}

// Takes a linked transfer apart again, with the payees it had. A side that Actual made for it goes away, unless the
// bank has sent the real one in the meantime.
export async function unlinkTransfer(client, internal, id, undo) {
  const read = async (x) => (await client.runQuery(client.q('transactions').filter({ id: x }).select(['*']).options({ splits: 'all' }))).data[0];
  const t = await read(id);
  if (!t) return { error: 'not found' };
  if (!t.transfer_id) return t.category ? { error: 'changed since' } : { ok: true };
  if (!undo || (undo.otherId && undo.otherId !== t.transfer_id)) return { error: 'changed since' };
  const other = await read(t.transfer_id);
  if (undo.made && other && !other.imported_id && !other.reconciled) {
    await internal.send('transactions-batch-update', { updated: [{ id, payee: undo.payee }] });
    return { ok: true };
  }
  await internal.send('transactions-batch-update', {
    updated: [{ id, payee: undo.payee, transfer_id: null }, ...(other ? [{ id: other.id, payee: undo.otherPayee ?? null, transfer_id: null }] : [])],
    runTransfers: false,
  });
  return { ok: true };
}

// Open, on-budget accounts that use a bank sync source, with freshness info.
export async function readSyncStatus(client, nowMs) {
  const { data: accounts } = await client.runQuery(
    client
      .q('accounts')
      .filter({ closed: false, offbudget: false })
      .select(['id', 'name', 'last_sync', 'account_sync_source']),
  );
  const out = [];
  for (const a of accounts) {
    if (!a.account_sync_source) continue;
    const { data } = await client.runQuery(
      client
        .q('transactions')
        .filter({ account: a.id, is_child: false })
        .orderBy({ date: 'desc' })
        .limit(1)
        .select(['date']),
    );
    out.push({
      id: a.id,
      name: a.name,
      ...accountSyncStatus({ lastSync: a.last_sync, latestTransaction: data[0]?.date }, nowMs),
    });
  }
  return out;
}

// Everything the forecast needs: account balances and normalized schedules.
export async function readForecastInputs(client) {
  const accounts = [];
  for (const a of await client.getAccounts()) {
    if (a.closed || a.offbudget) continue;
    accounts.push({ id: a.id, name: a.name, balance: await client.getAccountBalance(a.id) });
  }
  const { data } = await client.runQuery(
    client
      .q('schedules')
      .select(['id', 'name', 'next_date', '_account', '_amount', '_amountOp', '_date', 'completed', '_payee']),
  );
  const schedules = data.map((s) => ({
    id: s.id,
    name: s.name || '(unnamed)',
    accountId: s._account,
    amount: s._amount,
    op: s._amountOp,
    dateCfg: s._date,
    nextDate: s.next_date,
    completed: !!s.completed,
  }));
  const since = new Date(Date.now() - 21 * 86400000).toISOString().slice(0, 10);
  const { data: rows } = await client.runQuery(
    client
      .q('transactions')
      .filter({ date: { $gte: since }, amount: { $gt: 0 } })
      .select(['date', 'amount', 'account', 'is_child', 'transfer_id', 'payee.name', 'imported_payee'])
      .options({ splits: 'all' }),
  );
  const deposits = rows
    .filter((t) => !t.is_child && !t.transfer_id)
    .map((t) => ({ date: t.date, amount: t.amount, accountId: t.account, payee: `${t['payee.name'] ?? ''} ${t.imported_payee ?? ''}` }));
  return { accounts, schedules, deposits };
}

// Per-month inputs for the extra-income planner. Income categories report balance = budgeted - received,
// so received = budgeted - balance. `baseIncome` ({ name: cents }) overrides the budgeted base.
export async function readBalancingMonths(client, months, { baseIncome = {}, baseIncomeUntil = '', excludeIncome = ['starting balances'] } = {}) {
  const out = [];
  for (const month of months) {
    const bm = await client.getBudgetMonth(month);
    const base = baseIncomeUntil && month > baseIncomeUntil ? {} : baseIncome;
    let surplus = 0;
    const cats = [];
    for (const g of bm.categoryGroups) {
      for (const c of g.categories) {
        if (g.is_income) {
          if (excludeIncome.includes(c.name.toLowerCase())) continue;
          const received = c.budgeted - c.balance;
          surplus += received - (base[c.name] ?? c.budgeted);
        } else {
          cats.push({ id: c.id, name: c.name, budgeted: c.budgeted, balance: c.balance, carryover: !!c.carryover });
        }
      }
    }
    out.push({ month, surplus, cats });
  }
  return out;
}

// Thin adapter over @actual-app/api. The client version must match the server.
export async function createActual(cfg) {
  mkdirSync(cfg.workDir, { recursive: true });
  await api.init({
    dataDir: cfg.workDir,
    verbose: false, // it would log every purchase the banks send
    serverURL: cfg.actualUrl,
    password: cfg.actualPassword,
  });
  await openBudget(api, cfg.budgetId, {
    onRetry: (e) => console.error(`could not open the budget yet, trying again: ${e?.message ?? e}`),
  });
  const pkg = JSON.parse(
    readFileSync(new URL('../node_modules/@actual-app/api/package.json', import.meta.url)),
  );
  const adapter = {
    clientVersion: () => pkg.version,
    summary: async () => {
      const accounts = await api.getAccounts();
      return { accounts: accounts.length };
    },
    today: () => localDate(Date.now(), cfg.timeZone),
    categories: (today, since) => readCategories(api, today, since),
    accounts: async () => (await api.getAccounts()).filter((a) => !a.offbudget && !a.closed).map((a) => ({ id: a.id, name: a.name })),
    listCategories: () => readCategoryList(api),
    uncategorized: () => readUncategorized(api),
    history: (since) => readHistory(api, since),
    setCategory: (id, categoryId) => categorizeExisting(api, id, categoryId),
    uncategorize: (id, expected) => uncategorizeExisting(api, apiCjs.internal, id, expected),
    splitTransaction: (id, parts) => splitExisting(api, apiCjs.internal, id, parts),
    deposits: (since) => readDeposits(api, since),
    purchases: (categoryId, today) => readPurchases(api, categoryId, today),
    reallocate: (id, was, parts) => reallocate(api, apiCjs.internal, id, was, parts),
    linkTransfer: (id, other) => linkTransfer(api, apiCjs.internal, id, other),
    unlinkTransfer: (id, undo) => unlinkTransfer(api, apiCjs.internal, id, undo),
    syncStatus: () => readSyncStatus(api, Date.now()),
    runSync: async (accountId) => {
      try {
        await api.runBankSync(accountId ? { accountId } : undefined);
        return { ok: true };
      } catch (e) {
        return { ok: false, error: String(e?.message ?? e) };
      }
    },
    forecastInputs: () => readForecastInputs(api),
    balancingMonths: (months, opts) => readBalancingMonths(api, months, opts),
    setBudget: (month, categoryId, cents) => api.setBudgetAmount(month, categoryId, cents),
  };
  // The bridge keeps a local copy of the budget and pulls changes made elsewhere (the Actual app, another
  // client): before reads, and every few minutes so the first read after a quiet spell is quick too.
  const freshness = createFreshness({
    pull: () => api.sync(),
    onError: (e) => console.error(`could not pull from the Actual server: ${e?.message ?? e}`),
  });
  adapter.refresh = () => freshness.strict();
  adapter.knownCategories = adapter.listCategories; // local copy only, for checking an id
  const keepWarm = setInterval(() => freshness.read(), 5 * 60_000);
  keepWarm.unref();
  adapter.close = () => {
    clearInterval(keepWarm);
    return api.shutdown();
  };
  for (const name of ['summary', 'categories', 'accounts', 'listCategories', 'uncategorized', 'history', 'syncStatus', 'forecastInputs', 'balancingMonths']) {
    const original = adapter[name];
    adapter[name] = async (...args) => {
      await freshness.read();
      return original(...args);
    };
  }
  return adapter;
}
