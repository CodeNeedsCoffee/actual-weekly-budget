import { readFileSync, existsSync, writeFileSync, renameSync } from 'node:fs';
import { simpleParser } from 'mailparser';

// Bills that come as one payment but belong to several budgets, such as rent with water and trash in it. The emailed
// statement says how the total is made up; when a purchase has exactly that total, Sort offers the split. Nothing is
// ever split by itself, and only dates, names and amounts are kept, never the email.
//
// Rules (kept out of git): [{ from: "billing.example.com", lines: { "trash": "Trash" }, other: "Rent" }]
// `from` is the sender's domain, `lines` maps a line of the statement to a category, `other` takes the rest.
// Optional: `payees` (words in the payee's name) and `over` (cents) tell which payments have a statement coming, so
// Sort can suggest waiting for it.
export function loadStatementRules(path) {
  if (!path || !existsSync(path)) return [];
  const rules = JSON.parse(readFileSync(path, 'utf8'));
  if (!Array.isArray(rules) || rules.some((r) => !r?.from || !r.other)) throw new Error('statement rules must be a list with from and other');
  return rules;
}

const text = (html) =>
  html
    .replace(/<(style|script)[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<[^>]*>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Math.min(Number(n), 0x10ffff)))
    .replace(/\s+/g, ' ')
    .trim();

/** "$1,250.00" -> 125000, "-$5.00" and "($5.00)" -> -500, anything else null. */
export function cents(s) {
  const m = /^(\()?(-)?\s*\$\s*(-)?(\d{1,3}(?:,\d{3})*|\d+)\.(\d{2})\)?$/.exec(s.trim());
  if (!m) return null;
  const n = Number(m[4].replaceAll(',', '')) * 100 + Number(m[5]);
  return m[1] || m[2] || m[3] ? -n : n;
}

/** The lines of an itemized statement: { due, total, lines: [{ name, amount }] }, or null unless they make up the total. */
export function parseStatement(html) {
  const rows = [...html.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)]
    .map((r) => [...r[1].matchAll(/<td\b[^>]*>([\s\S]*?)<\/td>/gi)].map((c) => text(c[1])))
    .filter((c) => c.length >= 2 && c[0] && cents(c.at(-1)) !== null)
    .map((c) => ({ name: c[0].slice(0, 80), amount: cents(c.at(-1)) }));
  const totals = rows.filter((r) => /^total\b/i.test(r.name));
  const lines = rows.filter((r) => !/^total\b|\bdue\b/i.test(r.name)); // "Current Charges due 01/01" is a subtotal
  const due = /\bdue\s+(?:on\s+)?(\d{1,2})\/(\d{1,2})\/(\d{4})/i.exec(text(html));
  if (totals.length !== 1 || !due || !lines.length || totals[0].amount <= 0) return null;
  if (lines.reduce((s, l) => s + l.amount, 0) !== totals[0].amount) return null;
  const [m, d] = [Number(due[1]), Number(due[2])];
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  return { due: `${due[3]}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`, total: totals[0].amount, lines };
}

const senderFits = (address, from) => {
  const domain = String(address ?? '').toLowerCase().split('@').at(-1);
  return domain === from.toLowerCase() || domain.endsWith(`.${from.toLowerCase()}`);
};

/** Reads one email. Returns the statement with its sender's rule, or { error }. */
export async function readStatement(source, rules) {
  const mail = await simpleParser(source, { skipImageLinks: true, skipTextToHtml: true });
  const from = mail.from?.value?.[0]?.address;
  const rule = rules.find((r) => senderFits(from, r.from));
  if (!rule) return { error: 'not from a sender in the statement rules' };
  const s = mail.html ? parseStatement(mail.html) : null;
  return s ? { from: rule.from, ...s } : { error: 'no itemized total that adds up' };
}

const DAYS = 86400000;
const money = (c) => `$${Math.floor(c / 100).toLocaleString('en-US')}.${String(c % 100).padStart(2, '0')}`;

/** The split for a purchase that pays one of the statements: the same total, within ten days of the due date. */
export function statementSplit(t, statements, rules, categories) {
  if (t.amount >= 0) return null;
  const hits = statements.filter((s) => s.total === -t.amount && Math.abs(Date.parse(s.due) - Date.parse(t.date)) <= 10 * DAYS);
  if (hits.length !== 1) return null;
  const rule = rules.find((r) => r.from === hits[0].from);
  if (!rule) return null;
  const named = Object.entries(rule.lines ?? {}).map(([k, v]) => [k.toLowerCase(), v]);
  const sums = new Map();
  for (const l of hits[0].lines) {
    const name = named.find(([k]) => k === l.name.toLowerCase())?.[1] ?? rule.other;
    sums.set(name, (sums.get(name) ?? 0) + l.amount);
  }
  const parts = [...sums].filter(([, a]) => a !== 0).sort((a, b) => b[1] - a[1]);
  if (parts.length < 2 || parts.some(([, a]) => a < 0)) return null;
  const ids = parts.map(([name]) => categories.find((c) => !c.isIncome && c.name === name)?.id);
  if (ids.some((id) => !id)) return null;
  return {
    label: `Split ${parts.map(([n, a]) => `${n} ${money(a)}`).join(' + ')}`,
    statement: true,
    parts: parts.map(([, a], i) => ({ categoryId: ids[i], amount: -a })),
  };
}

/** For a payment that has a statement coming but no split yet: { state: 'waiting' }, or { state: 'differs', total }. */
export function statementState(t, statements, rules, today) {
  if (t.amount >= 0) return null;
  const payee = String(t.payee ?? '').toLowerCase();
  const rule = rules.find((r) => (r.payees ?? []).some((p) => p && payee.includes(p.toLowerCase())) && -t.amount >= (r.over ?? 0));
  if (!rule) return null;
  const near = statements.filter((s) => s.from === rule.from && Math.abs(Date.parse(s.due) - Date.parse(t.date)) <= 10 * DAYS);
  if (near.length) return near.some((s) => s.total === -t.amount) ? null : { state: 'differs', total: near[0].total };
  return Date.parse(today) - Date.parse(t.date) <= 14 * DAYS ? { state: 'waiting' } : null; // it is not coming any more
}

/** The last statements, in a small file. A newer one for the same due date replaces the older. */
export function createStatements(path) {
  let list = path && existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : [];
  return {
    list: () => list,
    add(s) {
      const { from, due, total, lines } = s;
      list = [{ from, due, total, lines }, ...list.filter((x) => x.from !== from || x.due !== due)].sort((a, b) => (a.due < b.due ? 1 : -1)).slice(0, 60);
      if (path) {
        writeFileSync(`${path}.tmp`, JSON.stringify(list), { mode: 0o600 });
        renameSync(`${path}.tmp`, path);
      }
    },
  };
}
