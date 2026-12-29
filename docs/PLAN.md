# How Weekly Grind is built

What it should do is in `REQUIREMENTS.md`. How to run it is in `DEV.md` and `DEPLOY.md`.

```
Flutter app  --HTTPS/JSON-->  Bridge (Node, Docker)  --@actual-app/api-->  Actual server
```

- **`bridge/`**: a small Node service (Fastify) next to the Actual server. It holds the Actual password and an open copy of the budget, and offers a narrow JSON API with a token for each person. The calculations live here and are unit-tested.
- **`app/`**: the Flutter app (Riverpod, Material 3). It shows the bridge's answers, saves an encrypted copy for when there is no connection, and has a demo that needs no bridge.
- **`mail-bridge/`**: optional, reads emailed statements from a Proton mailbox.

## Decisions
- **Why a bridge:** Actual has no client for Dart, and its sync protocol is not documented for others.
- **Secrets** come from environment variables and are never in the repository. The phone keeps its login in hardware-backed storage.
- **Writes** are few: sort, split, move or link a purchase, set budget amounts, run a bank sync. Changes to budget amounts are logged and can be undone later; a sorted purchase can be moved again.
- **Nothing applies itself.** Suggestions and moves always need a tap.
- **Categories** are matched by id, never by name, and deleted ones are ignored.
- **Overspent budgets are filled biggest shortfall first**, never by more than the shortfall. Money added in one month carries into later ones, so that is counted.

## Testing
- Unit tests for every calculation, with made-up data. Widget tests against a fake bridge.
- Anything that writes is tried on a throwaway copy of a budget first.
- Never put data from a real budget in this repository: no names, shops, amounts, places or addresses.
