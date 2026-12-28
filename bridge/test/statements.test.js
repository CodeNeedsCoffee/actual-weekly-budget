import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { cents, createStatements, parseStatement, readStatement, statementSplit, statementState } from '../src/statements.js';
import { attachedEmails, createMail } from '../src/mail.js';
import { buildApp } from '../src/app.js';

const rules = [{ from: 'billing.example.com', lines: { Trash: 'Trash', Water: 'Water', Sewer: 'Water' }, other: 'Rent' }];
const cats = [['r', 'Rent'], ['t', 'Trash'], ['w', 'Water']].map(([id, name]) => ({ id, name, isIncome: false }));
const row = (a, b) => `<tr>\n<td style="x">${a}</td><td>01/01/2027 - 01/31/2027</td><td>${b}</td>\n</tr>`;
const page = (rows, total = '$2,100.00') =>
  `<html><style>td{}</style><body><h3>&nbsp; Your statement due on <b>1/1/2027</b> is ready.</h3><table><tr><th>SERVICE</th><th>CHARGES</th></tr>${rows.join('')}</table><table>${row('Total Current Charges', total)}</table></body></html>`;
const good = page([row('Rent and Lease Charges', '$2,000.00'), row('Rent and Leasing Charges Due 01/01/2027', '$2,000.00'), row('Service Fee', '$5.00'), row('Sewer', '$30.00'), row('Trash', '$40.00'), row('Water', '$25.00'), row('Current Charges due 01/01/2027', '$100.00')]);
const qp = (s) => s.replaceAll('=', '=3D').replace(/(.{70})/g, '$1=\r\n');
const eml = (html, from = 'Bills <ebill@mail.billing.example.com>') => `From: ${from}\r\nTo: someone@example.com\r\nSubject: Statement\r\nMIME-Version: 1.0\r\nContent-Type: text/html; charset="utf-8"\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n${qp(html)}`;
const pays = (o) => ({ id: 'x', date: '2026-12-31', amount: -210000, payee: 'Landlord', account: 'Checking', ...o });

test('amounts are read exactly, credits included', () => {
  assert.deepEqual(['$1,250.00', '$6.25', '-$5.00', '($5.00)', '$ 12.10'].map(cents), [125000, 625, -500, -500, 1210]);
  assert.deepEqual(['5.55', '$5', '$1,2.00', '01/01/2027', ''].map(cents), [null, null, null, null, null]);
});

test('a statement is only used when its lines make up the total', () => {
  const s = parseStatement(good);
  assert.deepEqual([s.due, s.total, s.lines.map((l) => l.name)], ['2027-01-01', 210000, ['Rent and Lease Charges', 'Service Fee', 'Sewer', 'Trash', 'Water']]);
  assert.equal(parseStatement(good.replace('$25.00', '$26.00')), null);
  assert.equal(parseStatement(good.replace('due on', 'from')).due, '2027-01-01'); // the subtotals say it too
  assert.equal(parseStatement('<p>hello</p>'), null);
});

test('an email counts only from the sender in the rules', async () => {
  assert.equal((await readStatement(eml(good), rules)).total, 210000);
  assert.ok((await readStatement(eml(good, 'x@notbilling.example.com'), rules)).error);
  assert.ok((await readStatement(eml(good, '"ebill@billing.example.com" <x@evil.test>'), rules)).error);
  assert.ok((await readStatement(eml('<p>Pay now</p>'), rules)).error);
});

test('the payment with that total is offered as a split by budget', async () => {
  const list = [await readStatement(eml(good), rules)];
  const s = statementSplit(pays(), list, rules, cats);
  assert.equal(s.label, 'Split Rent $2,005.00 + Water $55.00 + Trash $40.00');
  assert.deepEqual(s.parts, [{ categoryId: 'r', amount: -200500 }, { categoryId: 'w', amount: -5500 }, { categoryId: 't', amount: -4000 }]);
  for (const other of [pays({ amount: -210001 }), pays({ amount: 210000 }), pays({ date: '2027-01-12' })]) assert.equal(statementSplit(other, list, rules, cats), null);
  assert.equal(statementSplit(pays(), list, rules, cats.slice(0, 2)), null); // a budget that is gone
});

test('statements are kept without the email, the newest for a due date', async () => {
  const path = join(mkdtempSync(join(tmpdir(), 'st-')), 's.json');
  const st = createStatements(path), s = await readStatement(eml(good), rules);
  st.add({ ...s, html: 'secret' });
  st.add({ ...s, total: 1 });
  assert.deepEqual(createStatements(path).list().map((x) => x.total), [1]);
  assert.doesNotMatch(readFileSync(path, 'utf8'), /secret|someone@/);
});

test('the mailbox is read into statements, and a failure is told without its details', async () => {
  const statements = createStatements();
  let asked;
  const make = (fetch) => createMail({ cfg: { host: 'h' }, rules, statements, fetch, now: () => Date.parse('2026-12-28') });
  const ok = make(async (_, from, since) => ((asked = [from, since.toISOString().slice(0, 10)]), [eml(good), eml('<p>news</p>')]));
  await ok.read();
  assert.deepEqual([asked, statements.list().length, ok.status().error], [[['billing.example.com'], '2026-10-29'], 1, null]);
  const bad = make(async () => { throw Object.assign(new Error('someone@example.com'), { authenticationFailed: true }); });
  await bad.read();
  assert.equal(bad.status().error, 'the mail server did not accept the login');
  assert.equal(createMail({ rules, statements }).status().configured, false);
});

test('an email file can be handed in, and Sort offers the split', async () => {
  const actual = { today: () => '2026-12-31', uncategorized: async () => [pays()], history: async () => [], listCategories: async () => cats, accounts: async () => [] };
  const app = buildApp({ token: 'tok1', actual, statementRules: rules });
  const headers = { authorization: 'Bearer tok1' };
  const post = async (payload) => (await app.inject({ method: 'POST', url: '/statements', headers, payload })).statusCode;
  assert.equal((await app.inject({ method: 'GET', url: '/statements' })).statusCode, 401);
  assert.deepEqual([await post({}), await post({ eml: 'x' }), await post({ eml: eml(good) })], [400, 400, 200]);
  const inbox = (await app.inject({ method: 'GET', url: '/transactions/uncategorized', headers })).json();
  assert.equal(inbox.transactions[0].splitSuggestion.parts.length, 3);
  assert.equal(inbox.transactions[0].statement, null);
});

test('attached emails are found, however they were attached', () => {
  const part = (part, type, filename) => ({ part, type, dispositionParameters: { filename } });
  const mail = { type: 'multipart/mixed', childNodes: [part('1', 'text/plain'), { ...part('2', 'message/rfc822', 'a.eml'), childNodes: [part('2.1', 'message/rfc822')] }, part('3', 'application/octet-stream', 'B.EML'), part('4', 'image/png', 'x.png')] };
  assert.deepEqual(attachedEmails(mail), ['2', '3']);
  assert.deepEqual(attachedEmails(undefined), []);
});

test('a payment with a statement still to come says so, for two weeks', async () => {
  const r = [{ ...rules[0], payees: ['Land'], over: 100000 }], s = await readStatement(eml(good), rules);
  const state = (o, list = [], today = '2027-01-02') => statementState(pays(o), list, r, today);
  assert.deepEqual(state({}), { state: 'waiting' });
  assert.equal(state({}, [], '2027-01-15'), null);
  assert.equal(state({}, [s]), null); // the split is offered instead
  assert.deepEqual(state({ amount: -209000 }, [s]), { state: 'differs', total: 210000 });
  assert.deepEqual(state({ date: '2027-01-30' }, [s], '2027-01-31'), { state: 'waiting' }); // last month's does not count
  for (const other of [{ payee: 'Shop' }, { amount: -5000 }, { amount: 210000 }]) assert.equal(state(other), null);
});
