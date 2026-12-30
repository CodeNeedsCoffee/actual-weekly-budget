import Fastify from 'fastify';
import { weeklyPosition, weekInMonth, dayBefore, monthBounds } from './weekly.js';
import { affordCheck } from './afford.js';
import { suggestCategory } from './suggest.js';
import { readStatement, statementSplit, statementState, createStatements } from './statements.js';
import { createMail } from './mail.js';
import { splitActions, checkAmounts } from './splits.js';
import { splitSuggestionFor } from './split_rules.js';
import { forecast, payoffAdvice } from './forecast.js';
import { findAccount } from './forecast_config.js';
import { planExtraIncome, planId } from './balancing.js';
import { planRebalance } from './rebalance.js';
import { planSweep } from './sweep.js';
import { recoverySummary } from './recovery.js';
import { createGuard, securityHeaders } from './security.js';
import { whoHas } from './people.js';
import { createHousehold } from './household.js';
import { matchTransfers } from './transfers.js';
import { wrapUp, netMoves } from './wrap.js';
import { createTurns } from './turns.js';
import { createBankSync } from './bank_sync.js';

// `actual` is an adapter around @actual-app/api so routes can be tested with a fake.
// clientIpHeader: a header the proxy in front sets to the real client address (Cloudflare: cf-connecting-ip).
// Only set it when the bridge is reachable through that proxy alone, otherwise callers could forge it.
export function buildApp({ token, people = [{ id: 'person_1', name: '', token }], actual, splitRules = [], forecastConfig = {}, statementRules = [], statements = createStatements(), mail = createMail({ rules: [], statements }), balancingLog = null, moveNote = null, household = createHousehold(), bankSync = createBankSync({ actual }), logger = false, clientIpHeader = '', guard = createGuard() }) {
  const fcfg = { checking: 'checking', savings: 'saving', payoffCard: '', buffer: 100000, variablePerDay: 0, items: [], ...forecastConfig };
  const app = Fastify({
    logger: logger && { redact: ['req.headers.authorization'] },
    bodyLimit: 32 * 1024,
    requestTimeout: 30_000,
    maxParamLength: 200,
  });
  const clientIp = (req) => (clientIpHeader && String(req.headers[clientIpHeader] ?? '').split(',')[0].trim()) || req.ip;

  app.addHook('onSend', async (req, reply) => {
    for (const [k, v] of Object.entries(securityHeaders)) reply.header(k, v);
  });

  // Details never leave the server: a failure is logged, the caller only sees a generic message.
  app.setErrorHandler((err, req, reply) => {
    if (err.statusCode && err.statusCode < 500) return reply.code(err.statusCode).send({ error: 'bad request' });
    req.log.error(err);
    return reply.code(500).send({ error: 'internal error' });
  });

  // Every route, including unknown ones, needs the token, so callers cannot discover what exists.
  // /health without any credentials only says the service is up (for container health checks).
  app.addHook('onRequest', async (req, reply) => {
    const header = req.headers.authorization ?? '';
    const person = whoHas(people, header.startsWith('Bearer ') ? header.slice(7) : '');
    // A known person is counted by name, not by address: a household shares one address, so a wrong token on one
    // phone must not lock out the other. Tokens are 32+ characters, so skipping the lock helps nobody guess one.
    const caller = person ? `person:${person.id}` : `address:${clientIp(req)}`;
    const limited = guard.check(caller);
    if (limited) return reply.code(429).header('retry-after', limited.retryAfter).send({ error: 'too many requests' });
    if (person) {
      req.person = person;
      return;
    }
    if (!header && req.url.split('?')[0] === '/health') return;
    guard.failure(caller);
    return reply.code(401).send({ error: 'unauthorized' });
  });

  // Every route that changes the budget takes its turn.
  const inTurn = createTurns();
  const write = (path, handler) => app.post(path, (req, reply) => inTurn(() => handler(req, reply)));

  app.get('/health', async (req) => (req.person ? { ok: true, apiClientVersion: actual.clientVersion(), name: req.person.name } : { ok: true }));

  app.get('/summary', async () => actual.summary());

  const dateOk = (d) => /^\d{4}-\d{2}-\d{2}$/.test(d ?? '');

  /** What the weekly wrap-ups of a month, and moves between two budgets, added to (or took from) each budget. */
  function movedIn(month) {
    const moved = new Map();
    for (const e of balancingLog?.entries() ?? []) {
      if (e.kind !== 'wrap' && e.kind !== 'move') continue;
      for (const c of e.cells) if (c.month === month) moved.set(c.categoryId, (moved.get(c.categoryId) ?? 0) + c.to - c.from);
    }
    return moved;
  }

  async function positions(today) {
    const cats = await actual.categories(today);
    const savings = (fcfg.savingsCategory ?? 'Savings').toLowerCase();
    const moved = movedIn(today.slice(0, 7));
    return cats.map((c) => ({
      id: c.id,
      name: c.name,
      group: c.group,
      ...weeklyPosition({ ...c, today, moved: moved.get(c.id) ?? 0, pace: household.pace(c), saves: c.name.toLowerCase() === savings }),
    }));
  }

  // Per-category weekly position, in the order of the budget. See weekly.js for what the numbers mean.
  app.get('/weekly', async (req, reply) => {
    const today = req.query.date ?? actual.today();
    if (!dateOk(today)) return reply.code(400).send({ error: 'date must be YYYY-MM-DD' });
    return { date: today, categories: await positions(today) };
  });

  // Whether a budget is counted by the week or, like a bill, by the month.
  write('/budgets/:id/pace', async (req, reply) => {
    const pace = req.body?.pace;
    if (pace !== 'weekly' && pace !== 'monthly') return reply.code(400).send({ error: 'pace must be weekly or monthly' });
    const cats = await (actual.knownCategories ?? actual.listCategories)();
    if (!cats.some((c) => c.id === req.params.id)) return reply.code(404).send({ error: 'unknown category' });
    household.setPace(req.params.id, pace);
    return { ok: true };
  });

  // Moves money for this week from one budget to another. Body: { fromId, toId, amount } in cents. Only a budget counted
  // by the week can give, and no more than it has left this week and this month. Savings never gives.
  write('/budgets/move', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const { fromId, toId, amount } = req.body ?? {};
    if (!Number.isSafeInteger(amount) || amount <= 0 || !fromId || !toId || fromId === toId) {
      return reply.code(400).send({ error: 'fromId, toId and amount (cents) required' });
    }
    await actual.refresh?.();
    const today = actual.today(), month = today.slice(0, 7);
    const all = await positions(today);
    const from = all.find((c) => c.id === fromId), to = all.find((c) => c.id === toId);
    if (!from || !to) return reply.code(404).send({ error: 'unknown category' });
    const savings = (fcfg.savingsCategory ?? 'Savings').toLowerCase();
    if (from.pace !== 'weekly' || from.name.toLowerCase() === savings || Math.min(from.remainingThisWeek, from.monthRemaining) < amount) {
      return reply.code(409).send({ error: 'it does not have that much left' });
    }
    const [now] = await actual.balancingMonths([month], incomeOpts);
    const cells = [[from, -amount], [to, amount]].map(([c, change]) => {
      const { budgeted } = now.cats.find((x) => x.id === c.id);
      return { month, categoryId: c.id, name: c.name, from: budgeted, to: budgeted + change };
    });
    const entry = { id: `move-${Date.now()}`, at: new Date().toISOString(), by: req.person.name, kind: 'move', used: {}, moved: amount, cells };
    const failed = await applyEntry(entry);
    if (failed) return reply.code(500).send(failed);
    return { ok: true, logId: entry.id };
  });

  app.post('/afford', async (req, reply) => {
    const { amount, categoryId, date } = req.body ?? {};
    const today = date ?? actual.today();
    if (!Number.isInteger(amount) || amount <= 0 || !categoryId || !dateOk(today)) {
      return reply.code(400).send({ error: 'amount (cents), categoryId and optional date required' });
    }
    const position = (await positions(today)).find((c) => c.id === categoryId);
    if (!position) return reply.code(404).send({ error: 'unknown category' });
    return { category: position.name, ...affordCheck({ amount, position }) };
  });

  // ---- Weekly wrap-up: cover what last week went over by with what other budgets had left ----
  // A month's last week is settled by closing the month, and the next one starts fresh: nothing to wrap up in its first week.
  async function buildWrap() {
    const today = actual.today();
    const last = weekInMonth(dayBefore(weekInMonth(today).from));
    if (last.to.slice(0, 7) !== today.slice(0, 7)) return { ...last, freshMonth: true, over: [], left: [], suggested: [] };
    return { ...last, ...wrapUp(await positions(today), { savings: fcfg.savingsCategory ?? 'Savings' }) };
  }
  function wrapDecision(to) {
    const entry = balancingLog.entries().filter((e) => e.kind === 'wrap' && e.week === to).at(-1);
    if (entry) return { how: 'moved', logId: entry.id, total: entry.moved, at: entry.at, by: entry.by };
    const left = household.leftAlone();
    return left?.to === to ? { how: 'left', at: left.at, by: left.by } : null;
  }

  app.get('/wrap', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const [wrap, inbox] = await Promise.all([buildWrap(), actual.uncategorized()]);
    return {
      ...wrap,
      unsorted: inbox.filter((t) => t.date >= wrap.from && t.date <= wrap.to).length,
      decision: wrapDecision(wrap.to),
    };
  });

  // Body: { to, moves: [{ fromId, toId, amount }] }. `to` is the last day of the week that was looked at.
  write('/wrap/apply', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const { to, moves } = req.body ?? {};
    if (!dateOk(to) || !Array.isArray(moves) || moves.length === 0) return reply.code(400).send({ error: 'to and moves required' });
    await actual.refresh?.();
    const wrap = await buildWrap();
    const net = wrap.to === to ? netMoves(wrap, moves) : null;
    if (!net) return reply.code(409).send({ error: 'the budgets changed since' });
    const month = to.slice(0, 7);
    const [now] = await actual.balancingMonths([month], incomeOpts);
    const budgets = new Map(now.cats.map((c) => [c.id, c]));
    const cells = net.map(({ id, change }) => {
      const c = budgets.get(id);
      return { month, categoryId: id, name: c.name, from: c.budgeted, to: c.budgeted + change };
    });
    const total = moves.reduce((s, m) => s + m.amount, 0);
    const entry = { id: `wrap-${Date.now()}`, at: new Date().toISOString(), by: req.person.name, kind: 'wrap', week: to, used: {}, moved: total, cells };
    const failed = await applyEntry(entry);
    if (failed) return reply.code(500).send(failed);
    return { ok: true, applied: cells.length, total, logId: entry.id };
  });

  // Carry last week's differences over as they are ({ to }), or ask again after all ({ to, again: true }).
  write('/wrap/leave', async (req, reply) => {
    const { to, again } = req.body ?? {};
    if (!dateOk(to)) return reply.code(400).send({ error: 'to must be YYYY-MM-DD' });
    household.setLeftAlone(again === true ? null : { to, at: new Date().toISOString(), by: req.person.name });
    return { ok: true };
  });

  // ---- Closing a month: settled with the plans below, then marked as done ----
  // On its last day a month can be closed, and after that until the next one ends. Newest first.
  function closable() {
    const today = actual.today(), month = today.slice(0, 7), before = dayBefore(monthBounds(today).start).slice(0, 7);
    return today === monthBounds(today).end ? [month, before] : [before];
  }

  app.get('/months', async () => {
    const first = household.firstMonth(actual.today());
    const inbox = await actual.uncategorized();
    return {
      months: closable().map((month) => ({
        month,
        ended: month < actual.today().slice(0, 7),
        closed: household.closed(month),
        due: month >= first && !household.closed(month),
        unsorted: inbox.filter((t) => t.date.startsWith(month)).length,
      })),
    };
  });

  // Body: { month }, and { again: true } to open it again.
  write('/months/close', async (req, reply) => {
    const { month, again } = req.body ?? {};
    if (!closable().includes(month)) return reply.code(409).send({ error: 'only the month that ends today and the one before can be closed' });
    household.setClosed(month, again === true ? null : { at: new Date().toISOString(), by: req.person.name });
    return { ok: true };
  });

  app.get('/sync/status', async () => ({ accounts: await actual.syncStatus(), ...bankSync.status() }));

  // Runs the bank sync (all accounts, or one) and returns fresh status. One run at a time.
  app.post('/sync', async (req, reply) => {
    const result = await bankSync.run(req.body?.accountId);
    if (!result) return reply.code(409).send({ error: 'sync already running' });
    return { ...result, accounts: await actual.syncStatus() };
  });

  async function runForecast(days, { amountMode = 'worst', incomeDelayDays = 0 } = {}) {
    const { accounts, schedules, deposits = [] } = await actual.forecastInputs();
    const checking = findAccount(accounts, fcfg.checking);
    if (!checking) return { error: 'checking account not found (set "checking" in the forecast config)' };
    const savings = findAccount(accounts, fcfg.savings);
    const fc = forecast({
      today: actual.today(),
      days,
      checkingBalance: checking.balance,
      savingsBalance: savings?.balance ?? 0,
      checkingId: checking.id,
      schedules,
      adjustments: { variablePerDay: fcfg.variablePerDay, items: fcfg.items },
      buffer: fcfg.buffer,
      amountMode,
      incomeDelayDays,
      lateDays: fcfg.incomeLateDays ?? 7,
      deposits,
    });
    return { fc, accounts };
  }

  // 14-day (default) cash forecast for Checking. `fc.path` has balances with pay on time and with pay late.
  app.get('/forecast', async (req, reply) => {
    const days = Math.min(60, Math.max(1, Number(req.query.days ?? 14)));
    if (!Number.isInteger(days)) return reply.code(400).send({ error: 'days must be a whole number' });
    const r = await runForecast(days);
    if (r.error) return reply.code(422).send({ error: r.error });
    return { ...r.fc, moved: moveNote?.get() ?? null };
  });

  // Someone moved the money the forecast asked for ({ amount } in cents), or did not after all ({ amount: null }).
  write('/forecast/moved', async (req, reply) => {
    if (!moveNote) return reply.code(501).send({ error: 'not enabled' });
    const amount = req.body?.amount;
    if (amount !== null && (!Number.isSafeInteger(amount) || amount <= 0)) {
      return reply.code(400).send({ error: 'amount must be whole cents, or null' });
    }
    const moved = amount === null ? null : { amount, at: new Date().toISOString(), by: req.person.name };
    moveNote.set(moved);
    return { ok: true, moved };
  });

  // How much of the card balance can be paid from Checking now (looks 21 days ahead).
  app.get('/payoff', async (req, reply) => {
    const onTime = await runForecast(21, { amountMode: 'expected' });
    if (onTime.error) return reply.code(422).send({ error: onTime.error });
    const late = await runForecast(21, { amountMode: 'expected', incomeDelayDays: fcfg.incomeLateDays ?? 7 });
    const card = findAccount(onTime.accounts, fcfg.payoffCard);
    if (!card) return reply.code(422).send({ error: 'card account not found (set "payoffCard" in the forecast config)' });
    return {
      card: card.name,
      incomeLateDays: fcfg.incomeLateDays ?? 7,
      ...payoffAdvice(onTime.fc, late.fc, Math.max(0, -card.balance)),
    };
  });

  // ---- Month-end helper: spend extra income (above the income base) on overspent categories ----
  const monthOk = (m) => /^\d{4}-(0[1-9]|1[0-2])$/.test(m ?? '');
  const monthsBetween = (from, to) => {
    const out = [];
    let [y, m] = from.split('-').map(Number);
    while (`${y}-${String(m).padStart(2, '0')}` <= to) {
      out.push(`${y}-${String(m).padStart(2, '0')}`);
      if (++m > 12) { m = 1; y++; }
    }
    return out;
  };
  const lastFullMonth = () => {
    let [y, m] = actual.today().slice(0, 7).split('-').map(Number);
    if (--m < 1) { m = 12; y--; }
    return `${y}-${String(m).padStart(2, '0')}`;
  };
  const incomeOpts = { baseIncome: fcfg.baseIncome ?? {}, baseIncomeUntil: fcfg.baseIncomeUntil ?? '', excludeIncome: fcfg.excludeIncome ?? ['starting balances'] };

  // Writes budgets. When one fails, the ones already made are put back.
  async function writeCells(cells) {
    const tried = [];
    try {
      for (const c of cells) {
        tried.push(c);
        await actual.setBudget(c.month, c.categoryId, c.to);
      }
      return null;
    } catch (err) {
      app.log.error(err);
    }
    try {
      for (const c of tried) await actual.setBudget(c.month, c.categoryId, c.from);
      return 'put back';
    } catch (err) {
      app.log.error(err);
      return 'half way';
    }
  }

  // Writes a plan's budgets. The entry is logged first, so whatever happens half way can still be undone.
  // If a write fails, the ones already made are put back; the entry stays only when that fails too.
  async function applyEntry(entry) {
    balancingLog.add(entry);
    const failed = await writeCells(entry.cells);
    if (failed === 'half way') return { error: 'a write failed half way, undo it from the history', logId: entry.id };
    if (failed) {
      balancingLog.remove(entry.id);
      return { error: 'a write failed, nothing was changed' };
    }
    return null;
  }

  async function buildPlan(from, to) {
    const months = await actual.balancingMonths(monthsBetween(from, to), incomeOpts);
    const plan = planExtraIncome({ months, used: balancingLog.used() });
    return { ...plan, id: planId(plan.cells), from, to };
  }
  const range = (q) => {
    const from = q.from || fcfg.balancingFrom;
    const to = q.to || lastFullMonth();
    return monthOk(from) && monthOk(to) && from <= to ? { from, to } : null;
  };

  // ---- Zero-sum rebalance: move spare budget into overspent categories (Savings only if asked, last) ----
  async function flaggedMonths(from, to) {
    const savings = (fcfg.savingsCategory ?? 'Savings').toLowerCase();
    const protectedNames = new Set((fcfg.protect ?? []).map((n) => n.toLowerCase()));
    // Months after `to`, up to the current one, are read as well: they limit what a category can give up.
    const current = actual.today().slice(0, 7);
    const months = (await actual.balancingMonths(monthsBetween(from, current > to ? current : to), incomeOpts)).map((m) => ({
      month: m.month,
      cats: m.cats.map((c) => ({
        ...c,
        isSavings: c.name.toLowerCase() === savings,
        protected: protectedNames.has(c.name.toLowerCase()),
      })),
    }));
    return { months, lookahead: months.filter((m) => m.month > to).length };
  }

  async function buildRebalance(from, to, includeSavings) {
    const plan = planRebalance({ ...(await flaggedMonths(from, to)), includeSavings });
    return { ...plan, id: planId(plan.cells), from, to, includeSavings };
  }

  const rebalanceRange = (src) => {
    const to = src.to || lastFullMonth();
    const from = src.from || to; // the month that just ended, unless a range is given
    return monthOk(from) && monthOk(to) && from <= to ? { from, to } : null;
  };

  app.get('/rebalance/proposal', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const r = rebalanceRange(req.query);
    if (!r) return reply.code(400).send({ error: 'from/to must be YYYY-MM' });
    return buildRebalance(r.from, r.to, req.query.includeSavings === '1');
  });

  write('/rebalance/apply', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const r = rebalanceRange(req.body ?? {});
    if (!r) return reply.code(400).send({ error: 'from/to must be YYYY-MM' });
    await actual.refresh?.();
    const plan = await buildRebalance(r.from, r.to, req.body?.includeSavings === true);
    if (req.body?.id !== plan.id) return reply.code(409).send({ error: 'plan changed since the preview', id: plan.id });
    if (plan.cells.length === 0) return { ok: true, applied: 0 };
    const entry = { id: `rebalance-${Date.now()}`, at: new Date().toISOString(), by: req.person.name, kind: 'rebalance', used: {}, moved: plan.total, cells: plan.cells };
    const failed = await applyEntry(entry);
    if (failed) return reply.code(500).send(failed);
    return { ok: true, applied: plan.cells.length, total: plan.total, logId: entry.id };
  });

  // ---- Recovery tracker: remaining overspend, extra income applied, what is left to recover ----
  app.get('/recovery', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const from = req.query.from || fcfg.balancingFrom;
    const to = actual.today().slice(0, 7);
    if (!monthOk(from) || from > to) return reply.code(400).send({ error: 'from must be YYYY-MM (set balancingFrom in the config)' });
    const months = await actual.balancingMonths(monthsBetween(from, to), incomeOpts);
    return { from, to, ...recoverySummary({ months, used: balancingLog.used() }) };
  });

  // ---- Savings sweep: move free budget (left after overspent categories are covered) into Savings ----
  async function buildSweep(month, amount) {
    const plan = planSweep({ ...(await flaggedMonths(month, month)), amount });
    if (plan.error) return plan;
    // Moving real cash to the Savings account must not cause a bounce in the next 14 days.
    let cash = null;
    const r = plan.total > 0 ? await runForecast(14) : null;
    if (r && !r.error) {
      const lowAfter = r.fc.lowWithoutIncome.amount - plan.total;
      cash = { lowAfter, lowDate: r.fc.lowWithoutIncome.date, buffer: r.fc.buffer, safe: lowAfter >= r.fc.buffer };
    }
    return { ...plan, id: planId(plan.cells), amountRequested: amount, cash };
  }
  const sweepParams = (src) => {
    const month = src.month || lastFullMonth();
    const raw = src.amount;
    const amount = raw === undefined || raw === null || raw === '' ? null : Number(raw);
    if (!monthOk(month) || (amount !== null && (!Number.isInteger(amount) || amount < 0))) return null;
    return { month, amount };
  };

  app.get('/sweep/proposal', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const p = sweepParams(req.query);
    if (!p) return reply.code(400).send({ error: 'month must be YYYY-MM and amount whole cents' });
    const plan = await buildSweep(p.month, p.amount);
    return plan.error ? reply.code(422).send(plan) : plan;
  });

  write('/sweep/apply', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const p = sweepParams(req.body ?? {});
    if (!p) return reply.code(400).send({ error: 'month must be YYYY-MM and amount whole cents' });
    await actual.refresh?.();
    const plan = await buildSweep(p.month, p.amount);
    if (plan.error) return reply.code(422).send(plan);
    if (req.body?.id !== plan.id) return reply.code(409).send({ error: 'plan changed since the preview', id: plan.id });
    if (plan.cells.length === 0) return { ok: true, applied: 0 };
    const entry = { id: `sweep-${Date.now()}`, at: new Date().toISOString(), by: req.person.name, kind: 'sweep', used: {}, moved: plan.total, cells: plan.cells };
    const failed = await applyEntry(entry);
    if (failed) return reply.code(500).send(failed);
    return { ok: true, applied: plan.cells.length, total: plan.total, logId: entry.id };
  });

  app.get('/balancing/proposal', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const r = range(req.query);
    if (!r) return reply.code(400).send({ error: 'from/to must be YYYY-MM (set balancingFrom in the config)' });
    return buildPlan(r.from, r.to);
  });

  write('/balancing/apply', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const r = range(req.body ?? {});
    if (!r) return reply.code(400).send({ error: 'from/to must be YYYY-MM' });
    await actual.refresh?.();
    const plan = await buildPlan(r.from, r.to);
    if (req.body?.id !== plan.id) return reply.code(409).send({ error: 'plan changed since the preview', id: plan.id });
    if (plan.cells.length === 0) return reply.code(200).send({ ok: true, applied: 0 });
    const used = {};
    for (const c of plan.cells) used[c.month] = (used[c.month] ?? 0) + (c.to - c.from);
    const entry = { id: `apply-${Date.now()}`, at: new Date().toISOString(), by: req.person.name, kind: 'apply', used, cells: plan.cells };
    const failed = await applyEntry(entry);
    if (failed) return reply.code(500).send(failed);
    return { ok: true, applied: plan.cells.length, total: plan.totalAllocated, logId: entry.id };
  });

  // Mark extra income as already spent (for changes made outside the app).
  write('/balancing/record', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const { month, amount } = req.body ?? {};
    if (!monthOk(month) || !Number.isInteger(amount) || amount <= 0) {
      return reply.code(400).send({ error: 'month (YYYY-MM) and amount (cents) required' });
    }
    const entry = { id: `manual-${Date.now()}`, at: new Date().toISOString(), by: req.person.name, kind: 'manual', used: { [month]: amount }, cells: [] };
    balancingLog.add(entry);
    return { ok: true, logId: entry.id };
  });

  app.get('/balancing/log', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    return { entries: balancingLog.entries().map((e) => ({ id: e.id, at: e.at, by: e.by ?? '', kind: e.kind, used: e.used, moved: e.moved ?? 0, cells: e.cells.length, names: e.kind === 'move' ? e.cells.map((c) => c.name) : undefined })) };
  });

  // Restores the previous budget amounts. A cell someone has changed since is left alone and reported.
  write('/balancing/revert', async (req, reply) => {
    if (!balancingLog) return reply.code(501).send({ error: 'balancing is not enabled' });
    const entry = balancingLog.get(req.body?.id);
    if (!entry) return reply.code(404).send({ error: 'no such log entry' });
    await actual.refresh?.();
    // Wrap-ups and moves pass an amount on, so undoing one passes it back. That stays right when the budget changed since,
    // for instance by the next week's wrap-up.
    const byAmount = entry.kind === 'wrap' || entry.kind === 'move';
    const months = [...new Set(entry.cells.map((c) => c.month))];
    const now = months.length ? await actual.balancingMonths(months, incomeOpts) : [];
    const current = new Map(now.flatMap((m) => m.cats.map((c) => [`${m.month}|${c.id}`, c.budgeted])));
    const conflicts = [];
    let restored = 0;
    if (byAmount) {
      const cells = entry.cells.map((c) => {
        const amount = current.get(`${c.month}|${c.categoryId}`) ?? c.to;
        return { ...c, from: amount, to: amount - (c.to - c.from) };
      });
      const failed = await writeCells(cells);
      if (failed) return reply.code(500).send({ error: failed === 'put back' ? 'nothing was changed' : 'internal error' });
      balancingLog.remove(entry.id);
      return { ok: true, restored: cells.length, conflicts };
    }
    for (const c of entry.cells) {
      const amount = current.get(`${c.month}|${c.categoryId}`);
      if (amount === c.from) continue; // already back (a change that stopped half way, or an earlier undo)
      if (amount !== c.to) {
        conflicts.push({ month: c.month, categoryId: c.categoryId, name: c.name });
        continue;
      }
      await actual.setBudget(c.month, c.categoryId, c.from);
      restored++;
    }
    if (conflicts.length === 0) balancingLog.remove(entry.id);
    return { ok: conflicts.length === 0, restored, conflicts };
  });

  app.get('/categories', async () => ({ categories: await actual.listCategories() }));

  // Uncategorized inbox, newest first, each with an optional suggestion (never auto-applied).
  app.get('/transactions/uncategorized', async () => {
    const today = actual.today();
    const since = `${Number(today.slice(0, 4)) - 1}${today.slice(4)}`;
    const [txs, history, cats, accounts] = await Promise.all([
      actual.uncategorized(),
      actual.history(since),
      actual.listCategories(),
      actual.accounts(),
    ]);
    const transfers = matchTransfers(txs);
    const names = new Map(cats.map((c) => [c.id, c.name]));
    const uses = new Map();
    for (const h of history) if (names.has(h.categoryId)) uses.set(h.categoryId, (uses.get(h.categoryId) ?? 0) + 1);
    return {
      // Categories by how often they were used in the last year, so the app can offer the likely ones first.
      frequent: [...uses].sort((a, b) => b[1] - a[1]).map(([id]) => id),
      accounts, // where a transfer can go to or come from
      transactions: txs.map((t) => {
        const s = suggestCategory(t.payee, history);
        const name = s && names.get(s.categoryId);
        return {
          ...t,
          transfer: transfers.get(t.id) ?? null, // the other side, when it looks like money moved between accounts
          splitSuggestion: t.amount < 0 ? statementSplit(t, statements.list(), statementRules, cats) ?? splitSuggestionFor(t.payee, splitRules, cats) : null,
          statement: statementState(t, statements.list(), statementRules, actual.today()),
          suggestion: name
            ? {
                categoryId: s.categoryId,
                categoryName: name,
                reason: `${s.count} of ${s.total} past "${t.payee}" charges ${s.match === 'exact' ? '' : '(similar names) '}were ${name}`.replace('  ', ' '),
              }
            : null,
        };
      }),
    };
  });

  // Someone else got to this purchase first: say where it is now, so the app can too.
  const refuse = (reply, { error, categoryId }, cats) =>
    reply.code(error === 'not found' ? 404 : 409).send({
      error,
      now: categoryId ? cats.find((c) => c.id === categoryId)?.name : error === 'already sorted' ? 'Transfers' : undefined,
    });

  // Money that went between two of your own accounts. Body: { otherId } to link the two sides, or { accountId } when
  // the other side has not shown up, so Actual makes it (the bank's own copy is matched to it when it comes in).
  write('/transactions/:id/transfer', async (req, reply) => {
    const { otherId, accountId } = req.body ?? {};
    const one = [otherId, accountId].filter((x) => typeof x === 'string' && x);
    if (one.length !== 1) return reply.code(400).send({ error: 'otherId or accountId required' });
    await actual.refresh?.();
    const res = await actual.linkTransfer(req.params.id, otherId ? { otherId } : { accountId });
    if (res.error === 'does not match') return reply.code(400).send({ error: 'the two do not match' });
    if (res.error) return refuse(reply, res, await (actual.knownCategories ?? actual.listCategories)());
    household.addTransfer(req.params.id, res.undo);
    return { ok: true };
  });

  write('/transactions/:id/category', async (req, reply) => {
    const { categoryId } = req.body ?? {};
    const cats = await (actual.knownCategories ?? actual.listCategories)();
    if (!categoryId || !cats.some((c) => c.id === categoryId)) {
      return reply.code(400).send({ error: 'unknown categoryId' });
    }
    const res = await actual.setCategory(req.params.id, categoryId);
    if (res.error) return refuse(reply, res, cats);
    return { ok: true };
  });

  // Undo of the routes around this one. Body: what was saved, { categoryId }, { split: true } or { transfer: true }.
  write('/transactions/:id/uncategorize', async (req, reply) => {
    const { categoryId, split, transfer } = req.body ?? {};
    if (transfer === true) {
      await actual.refresh?.();
      const res = await actual.unlinkTransfer(req.params.id, household.transfer(req.params.id));
      if (res.error) return reply.code(res.error === 'not found' ? 404 : 409).send(res);
      household.removeTransfer(req.params.id);
      return { ok: true };
    }
    if (split === true ? categoryId !== undefined : typeof categoryId !== 'string' || !categoryId) {
      return reply.code(400).send({ error: 'categoryId or split: true required' });
    }
    await actual.refresh?.(); // a change made elsewhere since must not be overwritten
    const res = await actual.uncategorize(req.params.id, split === true ? { split: true } : { categoryId });
    if (res.error === 'not found') return reply.code(404).send(res);
    if (res.error) return reply.code(409).send(res);
    return { ok: true };
  });

  // Emailed bills that say how one payment is made up. Reading the mailbox is optional; an email saved as a file can be
  // handed in as { eml } instead.
  app.get('/statements', async () => ({ statements: statements.list(), mail: mail.status() }));
  write('/statements', async (req, reply) => {
    const { eml } = req.body ?? {};
    if (typeof eml !== 'string' || !eml) return reply.code(400).send({ error: 'eml required' });
    const got = await readStatement(eml, statementRules);
    if (got.error) return reply.code(400).send(got);
    statements.add(got);
    return { ok: true, due: got.due, total: got.total, lines: got.lines };
  });

  // Money that came in during the last 90 days and where it went.
  app.get('/deposits', async () => ({ deposits: await actual.deposits(new Date(Date.parse(actual.today()) - 90 * 86400000).toISOString().slice(0, 10)) }));

  // What makes up a budget's month so far, and which of it is this week's.
  app.get('/purchases', async (req, reply) => {
    const { category } = req.query;
    const cats = await (actual.knownCategories ?? actual.listCategories)();
    if (!cats.some((c) => c.id === category)) return reply.code(400).send({ error: 'unknown category' });
    const today = actual.today();
    return { week: weekInMonth(today).from, purchases: await actual.purchases(category, today) };
  });

  // Puts a sorted purchase or deposit into other budgets. Body: { was, parts }, both [{ categoryId, amount }] in cents, signed like the money; `was` is how it was shown.
  const move = async (req, reply) => {
    const { was, parts } = req.body ?? {};
    try {
      checkAmounts(parts);
    } catch (e) {
      return reply.code(400).send({ error: e.message });
    }
    if (!Array.isArray(was) || !was.length || was.some((p) => !Number.isSafeInteger(p?.amount))) return reply.code(400).send({ error: 'was required' });
    const cats = await (actual.knownCategories ?? actual.listCategories)();
    if (!parts.every((p) => cats.some((c) => c.id === p.categoryId))) return reply.code(400).send({ error: 'unknown categoryId' });
    await actual.refresh?.(); // a change made elsewhere since must not be overwritten
    const res = await actual.reallocate(req.params.id, was, parts);
    if (res.error === 'does not add up' || res.error === 'cannot be moved') return reply.code(400).send(res);
    if (res.error) return refuse(reply, res, cats);
    return { ok: true };
  };
  write('/deposits/:id', move);
  write('/purchases/:id', move);

  // Body: { parts: [{ categoryId, percent? }] }; one part may omit percent (takes the remainder). Or
  // { parts: [{ categoryId, amount }] } with exact cents, signed like the transaction and adding up to it.
  write('/transactions/:id/split', async (req, reply) => {
    const parts = req.body?.parts;
    try {
      splitActions(parts);
    } catch (e) {
      return reply.code(400).send({ error: e.message });
    }
    const cats = await (actual.knownCategories ?? actual.listCategories)();
    if (!parts.every((p) => cats.some((c) => c.id === p.categoryId))) {
      return reply.code(400).send({ error: 'unknown categoryId' });
    }
    const res = await actual.splitTransaction(req.params.id, parts);
    if (res.error === 'does not add up') return reply.code(400).send(res);
    if (res.error) return refuse(reply, res, cats);
    return { ok: true };
  });

  return app;
}
