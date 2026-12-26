import { timingSafeEqual } from 'node:crypto';

function same(given, expected) {
  const a = Buffer.from(given);
  const b = Buffer.from(expected);
  return a.length === b.length && timingSafeEqual(a, b);
}

// The person a token belongs to, or null. Every token is compared, so the time taken says nothing about which matched.
export function whoHas(people, given) {
  let found = null;
  for (const p of people) if (same(given ?? '', p.token)) found = p;
  return found;
}

// BRIDGE_TOKEN is the first person; BRIDGE_TOKEN_2 to BRIDGE_TOKEN_5 add more, each with an optional BRIDGE_NAME(_n).
export function readPeople(env, { weakOk = false } = {}) {
  const people = [];
  for (const suffix of ['', '_2', '_3', '_4', '_5']) {
    const token = env[`BRIDGE_TOKEN${suffix}`];
    const name = (env[`BRIDGE_NAME${suffix}`] ?? '').trim();
    if (!token) {
      if (!suffix) throw new Error('missing env var BRIDGE_TOKEN');
      if (name) throw new Error(`BRIDGE_NAME${suffix} is set but BRIDGE_TOKEN${suffix} is not`);
      continue;
    }
    // The bridge can move budget money, so a guessable token is not acceptable. ALLOW_WEAK_TOKEN is for local tests only.
    if (token.length < 32 && !weakOk) {
      throw new Error(`BRIDGE_TOKEN${suffix} must be at least 32 characters (try: openssl rand -hex 24)`);
    }
    if (people.some((p) => p.token === token)) throw new Error(`BRIDGE_TOKEN${suffix} is the same as another person's token`);
    people.push({ id: `person${suffix || '_1'}`, name, token });
  }
  return people;
}
