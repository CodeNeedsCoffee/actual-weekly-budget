// Spots money that only went from one account to another: the bank reports it twice, as a purchase in one account
// and as income in the other. The two are offered as a match, never linked by themselves.
const DAY = 86400000;
const WITHIN_DAYS = 7; // a payment can take a few days to show up on the other side

/** Map of transaction id -> the other side ({ id, account, date }), the closest in time first. Each is used once. */
export function matchTransfers(txs) {
  const pairs = [];
  const incoming = new Map();
  for (const t of txs) if (t.amount > 0) incoming.set(t.amount, [...(incoming.get(t.amount) ?? []), t]);
  for (const out of txs) {
    if (out.amount >= 0) continue;
    for (const into of incoming.get(-out.amount) ?? []) {
      const days = Math.abs(Date.parse(out.date) - Date.parse(into.date)) / DAY;
      if (into.accountId !== out.accountId && days <= WITHIN_DAYS) pairs.push({ out, into, days });
    }
  }
  const found = new Map();
  const side = (t) => ({ id: t.id, account: t.account, date: t.date });
  for (const { out, into } of pairs.sort((a, b) => a.days - b.days)) {
    if (found.has(out.id) || found.has(into.id)) continue;
    found.set(out.id, side(into));
    found.set(into.id, side(out));
  }
  return found;
}
