import { readFileSync, writeFileSync, existsSync, mkdirSync, renameSync } from 'node:fs';
import { dirname } from 'node:path';

const KEEP_UNDOS = 200, KEEP_MONTHS = 24;

// What the household decided that Actual has no place for, shared by everyone's phone:
//   first      the month (YYYY-MM) the bridge was first used in: nobody is asked to close an older one
//   closed     { 'YYYY-MM': { at, by } }, the months that were closed
//   pace       { categoryId: 'weekly' | 'monthly' }, only where someone changed it
//   leftAlone  the last week whose differences were carried over on purpose: { to, at, by }
//   transfers  { transactionId: what linking it as a transfer replaced }
export function createHousehold(path) {
  let state = path && existsSync(path) ? JSON.parse(readFileSync(path, 'utf8')) : {};
  const save = (change) => {
    const next = { ...state, ...change };
    if (path) {
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(`${path}.tmp`, JSON.stringify(next, null, 1));
      renameSync(`${path}.tmp`, path);
    }
    state = next;
  };
  return {
    firstMonth(today) {
      if (!state.first) save({ first: today.slice(0, 7) });
      return state.first;
    },
    closed: (month) => state.closed?.[month] ?? null,
    /** Marks a month as closed ({ at, by }), or with null as open again. */
    setClosed(month, closed) {
      const others = Object.entries(state.closed ?? {}).filter(([m]) => m !== month);
      save({ closed: Object.fromEntries([...others, ...(closed ? [[month, closed]] : [])].sort(([a], [b]) => (a < b ? -1 : 1)).slice(-KEEP_MONTHS)) });
    },
    pace: (c) => state.pace?.[c.id] ?? usualPace(c),
    setPace: (id, pace) => save({ pace: { ...state.pace, [id]: pace } }),
    leftAlone: () => state.leftAlone ?? null,
    setLeftAlone: (leftAlone) => save({ leftAlone }),
    transfer: (id) => state.transfers?.[id] ?? null,
    addTransfer: (id, undo) => save({ transfers: Object.fromEntries([...Object.entries(state.transfers ?? {}).filter(([k]) => k !== id), [id, undo]].slice(-KEEP_UNDOS)) }),
    removeTransfer: (id) => save({ transfers: Object.fromEntries(Object.entries(state.transfers ?? {}).filter(([k]) => k !== id)) }),
  };
}

const MONTHLY_GROUP = /\b(bills?|subscriptions?|savings?|investments?|debts?|loans?|utilit(y|ies)|insurance|housing|goals?)\b/i;
const MONTHLY_NAME = /\b(rent|mortgage|savings?|loans?|insurance|internet|phone|mobile|electric(ity)?|power|water|sewer|trash|garbage|utilit(y|ies)|tuition|daycare|subscriptions?)\b/i;

/** A first guess, by name. Bills come once a month, so a weekly share of them says nothing. */
export const usualPace = (c) => (MONTHLY_GROUP.test(c.group ?? '') || MONTHLY_NAME.test(c.name) ? 'monthly' : 'weekly');
