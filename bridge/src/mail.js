import { ImapFlow } from 'imapflow';
import { readStatement } from './statements.js';

// Looks for statements in one mail folder. The folder is opened read-only: nothing is marked, moved or deleted, and
// only messages from the senders in the statement rules are downloaded.
const LIMIT = 1024 * 1024;

/** Part numbers of the emails attached to an email. */
export function attachedEmails(node) {
  if (!node) return [];
  const name = node.dispositionParameters?.filename ?? node.parameters?.name ?? '';
  if (node.part && (node.type === 'message/rfc822' || /\.eml$/i.test(name))) return [node.part];
  return (node.childNodes ?? []).flatMap(attachedEmails);
}

async function readAll(stream) {
  const chunks = [];
  for await (const c of stream) chunks.push(c);
  return Buffer.concat(chunks);
}

export async function fetchFrom(cfg, senders, since) {
  const client = new ImapFlow({
    host: cfg.host,
    port: cfg.port,
    secure: false,
    doSTARTTLS: true, // never sends the password in the clear
    auth: { user: cfg.user, pass: cfg.password },
    tls: { rejectUnauthorized: !cfg.selfSigned },
    logger: false, // it would log subjects and addresses
    connectionTimeout: 20000,
    greetingTimeout: 10000,
    socketTimeout: 60000,
  });
  client.on('error', () => {}); // the pending call fails with it too
  await client.connect();
  try {
    await client.mailboxOpen(cfg.folder, { readOnly: true });
    const out = [];
    for (const from of cfg.forwarders ?? []) {
      const ids = (await client.search({ from, since }, { uid: true })) || [];
      for (const uid of ids.slice(-20)) {
        const m = await client.fetchOne(String(uid), { bodyStructure: true }, { uid: true });
        for (const part of attachedEmails(m?.bodyStructure).slice(0, 60)) {
          const { content } = await client.download(String(uid), part, { uid: true, maxBytes: LIMIT });
          if (content) out.push(await readAll(content));
        }
      }
    }
    for (const from of senders) {
      const ids = (await client.search({ from, since }, { uid: true })) || [];
      for (const uid of ids.slice(-6)) {
        const m = await client.fetchOne(String(uid), { source: { maxLength: LIMIT } }, { uid: true });
        if (m?.source) out.push(m.source);
      }
    }
    return out;
  } finally {
    await client.logout().catch(() => client.close());
  }
}

export function createMail({ cfg, rules, statements, fetch = fetchFrom, now = Date.now, log = () => {} }) {
  const on = !!cfg?.host && rules.length > 0;
  const state = { configured: on, lastRead: null, error: null };
  let running = null;
  async function read() {
    try {
      const sources = await fetch(cfg, rules.map((r) => r.from), new Date(now() - 60 * 86400000));
      for (const s of sources) {
        const got = await readStatement(s, rules).catch(() => ({ error: 'it could not be read' }));
        if (!got.error) statements.add(got);
        else log(`a statement email was not used: ${got.error}`);
      }
      Object.assign(state, { lastRead: new Date(now()).toISOString(), error: null });
    } catch (e) {
      // The server's own words could name the mailbox, so only the kind of failure is kept.
      state.error = e?.authenticationFailed ? 'the mail server did not accept the login' : e?.mailboxMissing ? 'the mail folder was not found' : 'the mail server could not be reached';
      log(`could not read the statements: ${state.error}`);
    }
  }
  return {
    status: () => ({ ...state }),
    read: () => (on ? (running ??= read().finally(() => (running = null))) : Promise.resolve()),
    start(everyHours = 6) {
      if (!on) return () => {};
      const first = setTimeout(() => this.read(), 30000), timer = setInterval(() => this.read(), everyHours * 3600000);
      first.unref();
      timer.unref();
      return () => { clearTimeout(first); clearInterval(timer); };
    },
  };
}
