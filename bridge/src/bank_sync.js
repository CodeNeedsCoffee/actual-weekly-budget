// Asks the banks for new purchases, one run at a time, and does so on its own every few hours: Actual only
// asks while someone has it open. SimpleFIN allows about 24 requests a day and one run can take one per account
// and one more, so a failed run waits its turn too.
export function createBankSync({ actual, everyHours = 12, now = Date.now, log = console }) {
  let running = false;
  let lastTry = -Infinity;
  let problem = null;

  async function run(accountId) {
    if (running) return null;
    running = true;
    if (!accountId) lastTry = now();
    try {
      const result = await actual.runSync(accountId);
      if (!accountId) problem = result.ok ? null : result.error;
      return result;
    } finally {
      running = false;
    }
  }

  // True when a run was made. `accounts` have `hoursAgo` (null: never).
  async function tick() {
    const due = everyHours * 3_600_000;
    if (!everyHours || running || now() - lastTry < due) return false;
    const accounts = await actual.syncStatus();
    if (!accounts.some((a) => a.hoursAgo == null || a.hoursAgo >= everyHours)) return false;
    const result = await run();
    if (!result) return false;
    if (result.ok) log.log('bank sync: done');
    else log.error(`bank sync: ${result.error}`);
    return true;
  }

  return {
    run,
    tick,
    status: () => ({ everyHours, failing: problem !== null }),
    start({ firstMs = 60_000, checkMs = 10 * 60_000 } = {}) {
      const safely = () => tick().catch((e) => log.error(`bank sync: ${e?.message ?? e}`));
      const timers = [setTimeout(safely, firstMs), setInterval(safely, checkMs)];
      return () => timers.forEach((t) => clearTimeout(t));
    },
  };
}
