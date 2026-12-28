// Weekly budget math. Weeks run Sunday to Saturday. All money is integer cents,
// spent is a positive number, balance includes carryover from earlier months.

const DAY = 86400000;
const utc = (y, m, d) => Date.UTC(y, m, d);

function parse(date) {
  const [y, m, d] = date.split('-').map(Number);
  return utc(y, m - 1, d);
}

export function iso(ms) {
  const d = new Date(ms);
  return d.toISOString().slice(0, 10);
}

/** The calendar date (YYYY-MM-DD) at `ms` in a time zone, so late evening is not already tomorrow (UTC). */
export function localDate(ms, timeZone) {
  const p = Object.fromEntries(
    new Intl.DateTimeFormat('en-US', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' })
      .formatToParts(new Date(ms))
      .map((x) => [x.type, x.value]),
  );
  return `${p.year}-${p.month}-${p.day}`;
}

export function weekBounds(date) {
  const ms = parse(date);
  const start = ms - new Date(ms).getUTCDay() * DAY; // Sunday
  return { start: iso(start), end: iso(start + 6 * DAY) };
}

export function monthBounds(date) {
  const ms = parse(date);
  const d = new Date(ms);
  const first = utc(d.getUTCFullYear(), d.getUTCMonth(), 1);
  const last = utc(d.getUTCFullYear(), d.getUTCMonth() + 1, 0);
  return { start: iso(first), end: iso(last) };
}

export const dayBefore = (date) => iso(parse(date) - DAY);

/** The part of the week around `date` that lies in its month: each month has its own budget, so a week is cut there. */
export function weekInMonth(date) {
  const week = weekBounds(date);
  const month = monthBounds(date);
  return { from: week.start > month.start ? week.start : month.start, to: week.end < month.end ? week.end : month.end };
}

// The share of a month's budget that belongs to its days up to and including `date`. Taking differences of this
// (instead of rounding each week) makes the weeks add up to the month exactly.
function shareUntil(budget, date) {
  const days = Number(monthBounds(date).end.slice(8));
  return Math.round((budget * Number(date.slice(8))) / days);
}

const between = (x, a, b) => Math.min(Math.max(x, Math.min(a, b)), Math.max(a, b)) + 0; // + 0: no negative zero

/**
 * Where a budget stands this week. All amounts are cents; `spent`, `before` and `thisWeek` are signed as in
 * Actual (spending is negative).
 *
 * A week starts from the budget's usual share of the month. What earlier weeks left or went over by is carried
 * in full into the next one, unless a weekly wrap-up settled it (`moved`: what those added to this month's budget).
 *
 * `earlier` lists the finished months since the weekly budgets began, oldest first. What they left over is carried
 * too, but never more than what Actual itself rolled into the next month: that is how money moved by the monthly
 * tidy-up counts. Whatever is older than that is returned as `older` and stays out of the week.
 *
 * @param {'weekly'|'monthly'} pace  monthly: a bill or savings, where only the month's money matters
 */
export function weeklyPosition({ today, budgeted, balance, spent, before, thisWeek, moved = 0, earlier = [], pace = 'weekly' }) {
  const week = weekInMonth(today);
  const month = monthBounds(today);
  const rolledIn = balance - budgeted - spent;
  let carried = 0;
  earlier.forEach((m, i) => {
    const intoNext = i + 1 < earlier.length ? earlier[i + 1].rolledIn : rolledIn;
    carried = between(carried + m.budgeted + m.spent, intoNext, 0);
  });
  const older = rolledIn - carried;
  const usualMonth = budgeted - moved;
  const untilWeek = week.from === month.start ? 0 : shareUntil(usualMonth, dayBefore(week.from));
  const usual = shareUntil(usualMonth, week.to) - untilWeek;
  const carry = carried + untilWeek + moved + before;
  // Overspending from before the weekly budgets began does not block this month; money saved up does help it.
  const monthRemaining = older < 0 ? balance - older : balance;
  const remainingThisWeek = pace === 'monthly' ? monthRemaining : usual + carry + thisWeek;
  const spentThisWeek = Math.max(0, -thisWeek);
  return {
    week,
    pace,
    usual: pace === 'monthly' ? 0 : usual,
    carry: pace === 'monthly' ? 0 : carry,
    allowance: remainingThisWeek + spentThisWeek,
    spentThisWeek,
    remainingThisWeek,
    monthRemaining,
    overspent: monthRemaining < 0 ? -monthRemaining : 0,
    older,
  };
}
