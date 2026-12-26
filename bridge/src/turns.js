// Runs jobs one after another, so two phones never change the budget at the same moment and the second one
// is checked against what the first one left behind. A failed job does not stop the next.
export function createTurns() {
  let tail = Promise.resolve();
  return (job) => {
    const run = tail.then(job);
    tail = run.then(() => {}, () => {});
    return run;
  };
}
