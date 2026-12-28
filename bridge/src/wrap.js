// The weekly wrap-up: what last week's budgets went over by, covered with what others left. All money is cents.
const SMALL = 100; // less than a dollar is not worth a question

/**
 * @param positions  weekly positions with id and name; `carry` is what last week handed on
 * @param savings    name of the Savings budget: offered as a source, but never suggested
 */
export function wrapUp(positions, { savings = 'savings' } = {}) {
  const weekly = positions.filter((p) => p.pace === 'weekly');
  const pick = (p, amount, extra) => ({ id: p.id, name: p.name, amount, usual: p.usual, ...extra });
  const over = weekly.filter((p) => p.carry <= -SMALL).map((p) => pick(p, -p.carry)).sort((a, b) => b.amount - a.amount);
  const left = weekly.filter((p) => p.carry >= SMALL).map((p) => pick(p, p.carry, { savings: false })).sort((a, b) => b.amount - a.amount);
  const saved = positions.find((p) => p.name.toLowerCase() === savings.toLowerCase() && p.pace === 'monthly' && p.monthRemaining >= SMALL);

  const have = new Map(left.map((l) => [l.id, l.amount]));
  const suggested = [];
  for (const o of over) {
    let want = o.amount;
    for (const l of left) {
      const amount = Math.min(want, have.get(l.id));
      if (amount <= 0) continue;
      suggested.push({ fromId: l.id, toId: o.id, amount });
      have.set(l.id, have.get(l.id) - amount);
      want -= amount;
    }
  }
  return { over, left: saved ? [...left, pick(saved, saved.monthRemaining, { savings: true })] : left, suggested };
}

/** What each budget gains or gives up, or null when the moves do not fit the wrap-up they are meant for. */
export function netMoves({ over, left }, moves) {
  const gets = new Map(), gives = new Map();
  for (const m of moves) {
    if (!Number.isSafeInteger(m?.amount) || m.amount <= 0) return null;
    gets.set(m.toId, (gets.get(m.toId) ?? 0) + m.amount);
    gives.set(m.fromId, (gives.get(m.fromId) ?? 0) + m.amount);
  }
  const fits = (sums, list) => [...sums].every(([id, sum]) => sum <= (list.find((x) => x.id === id)?.amount ?? 0));
  if (!fits(gets, over) || !fits(gives, left)) return null;
  return [...[...gets].map(([id, sum]) => ({ id, change: sum })), ...[...gives].map(([id, sum]) => ({ id, change: -sum }))];
}
