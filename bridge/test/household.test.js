import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createHousehold, usualPace } from '../src/household.js';

test('bills, subscriptions and savings are monthly at first, everyday budgets weekly', () => {
  const pace = (name, group = 'Usual') => usualPace({ name, group });
  for (const n of ['Rent', 'Internet', 'Water & Sewer', 'Trash', 'Car Insurance', 'Savings']) assert.equal(pace(n), 'monthly', n);
  for (const n of ['Groceries', 'Eating Out', 'Car Gas', 'Gifts', 'Cats', 'Household Items', 'Parental treats']) assert.equal(pace(n), 'weekly', n);
  assert.equal(pace('Music', 'Subscriptions'), 'monthly');
  assert.equal(pace('Anything', 'Bills'), 'monthly');
});

test('choices last, and the weekly budgets begin with the first full month', () => {
  const path = join(mkdtempSync(join(tmpdir(), 'household-')), 'household.json');
  const a = createHousehold(path);
  assert.equal(a.since('2026-12-28'), '2027-01');
  a.setPace('g', 'monthly');
  a.addTransfer('t', { payee: 'p' });
  const b = createHousehold(path);
  assert.equal(b.since('2027-03-05'), '2027-01');
  assert.equal(b.pace({ id: 'g', name: 'Groceries', group: 'Food' }), 'monthly');
  assert.deepEqual(b.transfer('t'), { payee: 'p' });
  b.removeTransfer('t');
  assert.equal(createHousehold(path).transfer('t'), null);
});
