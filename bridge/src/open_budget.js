// Opens the budget at startup. Opening a big budget keeps this process busy for so long that the Actual server
// closes the idle connection, and the first pull after it then fails on the dead one. The budget itself is open
// by then, so a second pull is enough; when it is not, the download starts again.
export async function openBudget(client, id, { attempts = 3, waitMs = 1000, onRetry = () => {} } = {}) {
  let failure;
  const works = async (step) => {
    try {
      await step();
      return true;
    } catch (e) {
      if (e?.code === 'budget-not-found' || e?.code === 'missing-key') throw e; // trying again cannot help
      failure ??= e;
      return false;
    }
  };
  if (await works(() => client.downloadBudget(id))) return;
  for (let i = 1; i <= attempts; i++) {
    onRetry(failure);
    await new Promise((resolve) => setTimeout(resolve, waitMs * i));
    if (await works(() => client.sync())) return;
    if (await works(() => client.downloadBudget(id))) return;
  }
  throw failure;
}
