import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readPeople } from './people.js';

// Reads settings from the environment; secrets are never stored in the repo.
export function loadConfig(env = process.env) {
  const need = (k) => {
    if (!env[k]) throw new Error(`missing env var ${k}`);
    return env[k];
  };
  const people = readPeople(env, { weakOk: env.ALLOW_WEAK_TOKEN === '1' });
  const timeZone = env.TZ || Intl.DateTimeFormat().resolvedOptions().timeZone;
  try {
    new Intl.DateTimeFormat('en-US', { timeZone });
  } catch {
    throw new Error(`TZ "${timeZone}" is not a known time zone (example: America/New_York)`);
  }
  const bankSyncHours = Number(env.BANK_SYNC_HOURS || 12);
  if (!Number.isFinite(bankSyncHours) || (bankSyncHours !== 0 && bankSyncHours < 6)) {
    throw new Error('BANK_SYNC_HOURS must be 6 or more, or 0 to turn it off (SimpleFIN allows about 24 requests a day)');
  }
  return {
    timeZone,
    bankSyncHours,
    port: Number(env.PORT ?? 8787),
    host: env.HOST ?? '0.0.0.0',
    people,
    actualUrl: need('ACTUAL_URL'),
    actualPassword: need('ACTUAL_PASSWORD'),
    budgetId: need('ACTUAL_BUDGET_ID'),
    dataDir: env.DATA_DIR ?? './data',
    // The Actual client's working copy, fetched again at every start. In compose.yaml /tmp is memory: the client
    // waits for the disk after every small write, and on hard drives that froze the bridge for minutes.
    workDir: env.WORK_DIR || join(tmpdir(), 'actual-copy'),
    splitRulesFile: env.SPLIT_RULES_FILE ?? '',
    forecastConfigFile: env.FORECAST_CONFIG_FILE ?? '',
    statementRulesFile: env.STATEMENT_RULES_FILE ?? '',
    // Optional mailbox with statements (see docs/DEPLOY.md). MAIL_SELF_SIGNED=1 is only for a mail bridge on the same machine.
    mail: env.MAIL_HOST
      ? { host: env.MAIL_HOST, port: Number(env.MAIL_PORT || 1143), user: need('MAIL_USER'), password: need('MAIL_PASSWORD'), folder: need('MAIL_FOLDER'), selfSigned: env.MAIL_SELF_SIGNED === '1', forwarders: (env.MAIL_FORWARDERS ?? '').split(',').map((s) => s.trim()).filter(Boolean) }
      : null,
    clientIpHeader: (env.CLIENT_IP_HEADER ?? '').toLowerCase(),
  };
}
