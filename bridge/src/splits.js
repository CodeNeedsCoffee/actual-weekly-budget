// Build rule-style actions that split one transaction across categories.
// parts: [{ categoryId, percent? }]. Parts with a percent take that share of the total;
// exactly one part may omit percent and takes the remainder (default: the last part).
// Or [{ categoryId, amount }] with exact cents for every part, signed like the transaction (see addsUp).
export function splitActions(parts) {
  if (!Array.isArray(parts) || parts.length < 2) throw new Error('need at least two parts');
  if (parts.some((p) => p?.amount !== undefined)) return amountActions(parts);
  const open = parts.filter((p) => p.percent == null);
  if (open.length > 1) throw new Error('only one part may omit percent');
  const fixed = parts.reduce((s, p) => s + (p.percent ?? 0), 0);
  if (fixed > 100 || (open.length === 0 && Math.abs(fixed - 100) > 1e-9)) {
    throw new Error('percents must add up to 100');
  }
  const remainderIdx = open.length ? parts.indexOf(open[0]) : parts.length - 1;
  const actions = [];
  parts.forEach((p, i) => {
    if (!p.categoryId) throw new Error('every part needs a categoryId');
    const splitIndex = i + 1;
    const isRemainder = i === remainderIdx;
    actions.push({
      op: 'set-split-amount',
      value: isRemainder ? 1 : p.percent,
      options: { method: isRemainder ? 'remainder' : 'fixed-percent', splitIndex },
    });
    actions.push({ op: 'set', field: 'category', value: p.categoryId, options: { splitIndex } });
  });
  return actions;
}

function amountActions(parts) {
  checkAmounts(parts);
  return parts.flatMap((p, i) => [
    { op: 'set-split-amount', value: p.amount, options: { method: 'fixed-amount', splitIndex: i + 1 } },
    { op: 'set', field: 'category', value: p.categoryId, options: { splitIndex: i + 1 } },
  ]);
}

export function checkAmounts(parts) {
  if (!Array.isArray(parts) || parts.length < 1 || parts.length > 20) throw new Error('need 1 to 20 parts');
  for (const p of parts) {
    if (typeof p?.categoryId !== 'string' || !p.categoryId) throw new Error('every part needs a categoryId');
    if (!Number.isSafeInteger(p.amount) || p.amount === 0) throw new Error('every part needs an amount in whole cents');
    if (p.percent != null) throw new Error('use amounts or percents, not both');
    if (Math.sign(p.amount) !== Math.sign(parts[0].amount)) throw new Error('amounts must all go the same way');
  }
  if (new Set(parts.map((p) => p.categoryId)).size < parts.length) throw new Error('each category can be used once');
}

/** Parts given as amounts have to make up the whole transaction; percents always do. */
export const addsUp = (parts, amount) => parts.every((p) => p.amount === undefined) || parts.reduce((s, p) => s + p.amount, 0) === amount;
