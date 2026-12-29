import { occurrences } from './recurrence.js';

const DAY = 86400000;
const ms = (d) => Date.UTC(+d.slice(0, 4), +d.slice(5, 7) - 1, +d.slice(8, 10));
const iso = (t) => new Date(t).toISOString().slice(0, 10);
export const addDays = (d, n) => iso(ms(d) + n * DAY);
const APPROX = 0.075; // Actual treats "approximately" as +/- 7.5%

/**
 * Cents for a schedule amount. mode 'worst' (default): bigger outflow, smaller inflow, so a bounce is
 * never understated. mode 'expected': the stated amount, or the midpoint of a range.
 */
export function worstCase(amount, op, mode = 'worst') {
  if (op === 'isbetween' && amount && typeof amount === 'object') {
    return mode === 'expected' ? Math.round((amount.num1 + amount.num2) / 2) : Math.min(amount.num1, amount.num2);
  }
  const n = typeof amount === 'object' ? amount.num1 : amount;
  if (mode === 'worst' && op === 'isapprox') return Math.round(n < 0 ? n * (1 + APPROX) : n * (1 - APPROX));
  return n;
}

function adjustmentDates(item, from, to) {
  const out = [];
  if (item.from && item.from > from) from = item.from;
  if (item.until && item.until < to) to = item.until;
  if (item.everyDays && !(item.from && item.everyDays >= 1)) throw new Error(`"${item.name}": everyDays needs a from date`);
  for (let t = ms(from); t <= ms(to); t += DAY) {
    if (item.everyDays) {
      if (Math.round((t - ms(item.from)) / DAY) % item.everyDays === 0) out.push(iso(t));
      continue;
    }
    const d = new Date(t);
    const days = [].concat(item.dayOfMonth);
    const dim = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
    if (days.some((x) => Math.min(x, dim) === d.getUTCDate())) out.push(iso(t));
  }
  return out;
}

/**
 * @param {object} p
 * @param {string} p.today
 * @param {number} p.days
 * @param {number} p.checkingBalance cents
 * @param {number} [p.savingsBalance] cents
 * @param {string} p.checkingId
 * @param {Array}  p.schedules  [{ id, name, accountId, amount, op, dateCfg, nextDate, completed }]
 * @param {{variablePerDay?: number, items?: Array}} [p.adjustments] estimates for things Actual has no schedule for
 * @param {number} [p.buffer] cents to keep in Checking
 * @param {number} [p.lateDays] how late pay is in the careful line (`balanceWithout`); without it that line has no pay at all
 * @param {Array}  [p.deposits] recent money in, [{ date, amount, payee, accountId }], to tell which paychecks have landed
 */
export function forecast({ today, days = 14, checkingBalance, savingsBalance = 0, checkingId, schedules, adjustments = {}, buffer = 100000, amountMode = 'worst', incomeDelayDays = 0, lateDays = null, deposits = [] }) {
  const end = addDays(today, days);
  const lateOn = new Map(); // income event -> the day it comes in the careful line
  const events = []; // { date, name, amount, kind: 'bill' | 'income' | 'estimate' }
  const cardItems = [];
  const warnings = [];

  for (const s of schedules) {
    if (s.completed) continue;
    const { dates, unsupported } = occurrences(s.dateCfg, s.nextDate && s.nextDate < today ? s.nextDate : today, end);
    if (unsupported) warnings.push(`Schedule "${s.name}" uses a repeat pattern the forecast cannot read`);
    const amount = worstCase(s.amount, s.op, amountMode);
    const income = amount > 0;
    if (!s.accountId && dates.length) {
      warnings.push(`Schedule "${s.name}" has no account, so ${income ? 'it is not counted' : 'it is counted against Checking'}`);
      if (income) continue; // never promise money that may not land in Checking
    }
    for (const d of dates) {
      // Occurrences before the schedule's next date were already posted.
      if (s.nextDate && d < s.nextDate) continue;
      const due = d < today ? today : d;
      const date = income && incomeDelayDays ? addDays(due, incomeDelayDays) : due;
      if (date > end) continue;
      const ev = { date, name: s.name, amount, kind: income ? 'income' : 'bill', scheduleId: s.id };
      if (income) lateOn.set(ev, addDays(due, lateDays ?? 7));
      if (!s.accountId || s.accountId === checkingId) events.push(ev);
      else cardItems.push(ev);
    }
  }
  const LATE = lateDays ?? 7;
  const landed = (item, d) =>
    deposits.some(
      (x) =>
        x.accountId === checkingId &&
        x.amount >= item.amount / 2 &&
        String(x.payee ?? '').toLowerCase().includes(item.payee.toLowerCase()) &&
        x.date >= addDays(d, -4) &&
        x.date <= addDays(d, LATE),
    );
  for (const item of adjustments.items ?? []) {
    const income = item.amount > 0, tomorrow = addDays(today, 1);
    // With a payee, a paycheck stays expected from a few days before payday until its deposit shows up.
    const watched = income && item.payee;
    for (const d of adjustmentDates(item, watched ? addDays(today, -LATE) : tomorrow, end)) {
      if (watched && landed(item, d)) continue;
      const due = income && incomeDelayDays ? addDays(d, incomeDelayDays) : d;
      const date = due < tomorrow ? tomorrow : due;
      if (date > end) continue;
      const ev = { date, name: item.name, amount: item.amount, kind: income ? 'income' : 'estimate' };
      events.push(ev);
      if (income) lateOn.set(ev, addDays(d, LATE) < tomorrow ? tomorrow : addDays(d, LATE));
    }
  }

  const path = [];
  let withIncome = checkingBalance;
  let without = checkingBalance;
  for (let i = 0; i <= days; i++) {
    const date = addDays(today, i);
    const items = events.filter((e) => e.date === date);
    for (const e of items) {
      withIncome += e.amount;
      if (e.kind !== 'income') without += e.amount;
    }
    if (lateDays !== null) for (const e of events) if (lateOn.get(e) === date) without += e.amount;
    if (i > 0 && adjustments.variablePerDay) {
      withIncome -= adjustments.variablePerDay;
      without -= adjustments.variablePerDay;
    }
    path.push({ date, items, balanceWith: withIncome, balanceWithout: without });
  }

  const low = (key) => path.reduce((m, p) => (p[key] < m.amount ? { date: p.date, amount: p[key] } : m), { date: today, amount: Infinity });
  const lowWithout = low('balanceWithout');
  const lowWith = low('balanceWith');
  const status = lowWithout.amount < 0 ? 'bounce' : lowWithout.amount < buffer ? 'tight' : 'ok';
  const shortfall = Math.max(0, buffer - lowWithout.amount);
  // The money has to be there before the first day under the buffer, which can be earlier than the lowest day.
  const firstBelow = path.find((p) => p.balanceWithout < buffer)?.date;
  const move = Math.min(shortfall, Math.max(0, savingsBalance));

  return {
    today,
    endDate: end,
    startBalance: checkingBalance,
    buffer,
    status,
    lowWithoutIncome: lowWithout,
    lowWithIncome: lowWith,
    fix: shortfall > 0 ? { moveFromSavings: move, before: firstBelow, stillShort: shortfall - move } : null,
    path,
    cardItems,
    cardTotal: cardItems.reduce((s, e) => s + e.amount, 0),
    warnings,
  };
}

/**
 * How much of a card balance can be paid from Checking now without breaking the buffer.
 * `onTime` is a forecast with income arriving as expected; `late` is the same with income delayed
 * (a late paycheck). safeNow is what survives the late case, so a delayed paycheck is not a bounce;
 * safeTotal is what fits if income arrives on time, so the remainder can follow payday.
 */
export function payoffAdvice(onTime, late, cardOwed) {
  const room = (fc) => Math.max(0, Math.min(...fc.path.map((p) => p.balanceWith)) - fc.buffer);
  const cap = (n) => Math.min(n, cardOwed);
  const round = (n) => Math.floor(n / 5000) * 5000; // down to $50
  const safeNow = round(cap(room(late)));
  const safeTotal = Math.max(safeNow, round(cap(room(onTime))));
  return {
    cardOwed,
    safeNow,
    safeTotal,
    afterIncome: safeTotal - safeNow,
    horizonDays: onTime.path.length - 1,
    buffer: onTime.buffer,
  };
}
