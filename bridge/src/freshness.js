// Keeps the bridge's local copy of the budget up to date without making the phone wait for a slow server.
//
// - Callers that arrive together share one pull.
// - A read waits at most `maxWaitMs`; after that it is answered from the local copy while the pull goes on.
// - A failed pull is reported through `onError` and the read is still answered.
// - `strict` waits for the pull and passes its failure on. Use it before writing, so a plan is never applied
//   to numbers that changed on the server.
export function createFreshness({ pull, everyMs = 3000, maxWaitMs = 2500, now = Date.now, onError = () => {} }) {
  let last = -Infinity; // when the last successful pull started
  let running = null;

  const start = () => {
    if (running) return running;
    const began = now();
    running = (async () => {
      try {
        await pull();
        last = began;
      } finally {
        running = null;
      }
    })();
    running.catch(onError);
    return running;
  };

  return {
    async read() {
      if (now() - last <= everyMs) return;
      let timer;
      const limit = new Promise((resolve) => { timer = setTimeout(resolve, maxWaitMs); });
      try {
        await Promise.race([start().catch(() => {}), limit]);
      } finally {
        clearTimeout(timer);
      }
    },
    async strict() {
      if (running) await running.catch(() => {}); // it may have started before the change we must see
      await start().catch(() => start()); // once more: the server sometimes just drops a connection
    },
  };
}
