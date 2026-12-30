# Local development

Everything runs locally against a throwaway copy of a budget; no real server or credentials needed.

1. **Local Actual server:** `npm i @actual-app/sync-server@26.12.0` in a scratch folder, run `npx actual-server` with `ACTUAL_DATA_DIR`, `ACTUAL_PORT=5006`, `ACTUAL_HOSTNAME=127.0.0.1`. Set a dev password once with `POST /account/bootstrap`.
2. **Load a budget copy:** with `@actual-app/api`, `exportBudget()` from a local budget folder to a zip, then `importBudget(zip)` against the local server. Keep the zip and data folders outside this repo (the `.gitignore` also blocks them).
3. **Bridge:** from `bridge/`, set `BRIDGE_TOKEN`, `ACTUAL_URL`, `ACTUAL_PASSWORD`, `ACTUAL_BUDGET_ID` (see `.env.example`) and run `npm start`. Tests: `npm test`.
4. **App on the emulator:** `flutter build apk --debug`, install with `adb install -r`. In the app use the emulator's host-loopback alias (see the Android emulator networking docs) with the bridge port, and the bridge token.
5. **Headless emulator notes:** `-no-window -gpu swangle_indirect` boots; start the app with `adb shell am start -n com.codeneedscoffee.weeklygrind/.MainActivity --ez enable-software-rendering true --ez enable-impeller false` or the emulator crashes when Flutter renders. Stop the Gradle daemon (`android/gradlew --stop`) after building to free RAM.
6. **Release builds** only accept `https://` addresses, so test against a local bridge with a debug build.

## Android releases use standard Flutter
Build them with `tools/build-android.sh` (set `FLUTTER` to pick another copy of Flutter). F-Droid builds with the standard Flutter from flutter.dev, so the script refuses any other, such as Shorebird's, and one that is not the version pinned in `.github/workflows/app.yml`. Do not add Shorebird to the Android app.

## The demo
"Try the demo" on the connect screen opens the app with a made-up household (`app/lib/data/demo.dart`). It answers the same requests as the bridge, from inside the app: nothing goes over the network, nothing is saved, and no notification is set. Dates follow today's. The first start asks for no fingerprint, because there is no login to unlock yet; when a saved login cannot be unlocked, the lock screen offers the demo too. A new bridge request needs an answer there too.

For App Store review: no account is needed. Notes for the reviewer: "Tap Try the demo on the first screen. The app otherwise connects to a server the user runs."

Each release: does it change what is collected, stored or sent? Then update the privacy page (repo `WeeklyGrind-Site`) and `app/ios/Runner/PrivacyInfo.xcprivacy`.

## Emailed statements
Some payments cover several budgets (rent with water and trash in it). The emailed statement says how the total is made up, and Sort offers that split.
- `STATEMENT_RULES_FILE` is a list of `{ from, lines, other }`: the sender's domain, statement line -> category name, and the category for every other line.
- A statement is used only if the sender's domain is in the rules and its lines make up its total to the cent. The sender address can be forged, so a statement never changes anything by itself: it only offers a split for an unsorted payment of exactly that total, within ten days of the due date.
- `GET /statements` lists them with the mailbox state. `POST /statements { eml }` takes a saved email. Only the sender's domain, due date, total and lines are kept (`statements.json`, last 60).
- With `MAIL_*` set the bridge reads one folder every 6 hours, read-only, asking only for mail from those senders in the last 60 days. For the addresses in `MAIL_FORWARDERS` (your own) it looks at attached emails only, so old statements can be sent in one go as attachments; each attached email must still come from a sender in the rules.
- With `payees` (and `over`, in cents) in the rules, an unsorted payment gets `statement: { state: 'waiting' }` for two weeks until its email comes, or `{ state: 'differs', total }` when the statement has another total. The app then suggests waiting.
- A payment that a rule in Actual already files never reaches Sort, so the payee must not be in such a rule.

## Forecast and payoff configuration
Set `FORECAST_CONFIG_FILE` to a JSON file (kept out of git; see `bridge/forecast-config.example.json`):
- `checking`, `savings`, `payoffCard`: case-insensitive substrings of the account names.
- `buffer` (cents), `variablePerDay` (everyday spending paid from Checking), `incomeLateDays` (default 7).
- `items`: estimates for things Actual has no schedule for (paychecks, unscheduled bills): `{ name, amount (cents, + income / - bill), dayOfMonth: [..] }`, or `everyDays: 14` with `from` (a payday) instead of `dayOfMonth`. `from` and `until` also limit when an estimate counts, for a change of pay. A paycheck with `payee` (part of its payee's name) stays expected until a deposit of at least half its size from that payee lands, for up to `incomeLateDays`; one that lands up to 4 days early is not counted again.

How it works: the 14-day forecast uses worst-case amounts for "approximately" and "between" schedules, and shows the low point with pay on time (`lowWithIncome`) and with every paycheck `incomeLateDays` late (`lowWithoutIncome`, which decides the warning). Card schedules are listed separately, since they hit Checking only when the card is paid. A bill with no account is counted against Checking and income with no account is left out, each with a warning. The payoff advisor uses the stated amounts, looks 21 days ahead, and reports `safeNow` (survives a paycheck, scheduled in Actual or listed in `items`, up to `incomeLateDays` late) and `safeTotal` (if income arrives on time).

## Two people at once
- `BRIDGE_TOKEN` is person one, `BRIDGE_TOKEN_2`.. are the others (`src/people.js`). `/health` with a token returns its `name`; log entries carry `by`.
- Every route that changes the budget runs through one queue (`src/turns.js`), so a plan is always checked against what the change before it left.
- Sorting never overwrites: a purchase that is already in another category or split answers 409 with `now`, the category it is in.
- `POST /forecast/moved { amount }` (or `null`) shares "I moved it"; `/forecast` returns it as `moved`.
- `node bridge/tools/live-check.mjs <folder with @actual-app/sync-server installed>` tries all of this, split, transfers, the wrap-up and undo, and a dropped connection at startup, against a real server with made-up data.

## The weekly numbers
`GET /weekly` returns every budget in Actual's own order, with its `group`. The math is in `src/weekly.js`:
- `usual` is the budget's share of the month for the days of this week (a week is cut where the month ends).
- `carry` is all of what earlier weeks left (+) or went over by (-). Nothing is spread out: $45 over means the next week starts $45 lower. `allowance = usual + carry`.
- Every month starts fresh: `carry` begins at 0 on the 1st, also in the middle of a week, for weekly and monthly budgets alike. Only the Savings category keeps adding up.
- What Actual rolled over from earlier months is reported apart: `saved` (money left) steps in only when the month's own money is gone, `older` (still over) changes no number.
- `pace` is `weekly` or `monthly`. Bills, subscriptions and savings start out monthly, guessed from their names (`src/household.js`): only what is left this month counts and they take no part in the wrap-up. `POST /budgets/:id/pace { pace }` changes it for everyone.

## Moving money between two budgets
`POST /budgets/move { fromId, toId, amount }` moves cents for this week, for "Cover the missing amount" in "Can I afford it?". Like a wrap-up it counts fully in the current week instead of being spread over the month. Only a budget counted by the week can give, never Savings, and never more than it has left this week and this month (409). It is logged as `move`, and `POST /balancing/revert` passes the amount back.

## Weekly wrap-up
- `GET /wrap` says what last week's budgets went over by (`over`), what others had `left`, a `suggested` set of moves (largest first, never Savings), how many of that week's purchases are `unsorted`, and the `decision` if someone already made one.
- `POST /wrap/apply { to, moves: [{ fromId, toId, amount }] }` moves budget in the month that week was in. Any part of an amount can be covered, from several budgets; the rest is carried over as usual. More than a budget had left, or than another was over by, answers 409.
- `POST /wrap/leave { to }` records that everything is carried over as it is; with `again: true` the question comes back.
- In the first week of a month there is nothing to wrap up: `freshMonth` is true and the lists are empty. The month before is settled by closing it.
- It is logged like the other changes. `POST /balancing/revert` passes the amounts back instead of restoring the old ones, so it stays right when the budgets changed since.

## Sorting purchases
- An inbox entry has `transfer` (the other side) when another account has the same amount the other way within a week. `POST /transactions/:id/transfer { otherId }` links the two; `{ accountId }` lets Actual make a side that has not shown up. What it replaced is kept in `household.json` for the undo, `POST /transactions/:id/uncategorize { transfer: true }`.
- `GET /transactions/uncategorized` lists them with suggestions, plus `frequent`: category ids by use over the last year.
- `POST /transactions/:id/category { categoryId }` and `POST /transactions/:id/split { parts }` save one.
- `POST /transactions/:id/uncategorize` undoes either: send what was saved, `{ categoryId }` or `{ split: true }`. If the transaction was changed since, it is left alone (409). Un-splitting uses the client's internal batch update, because deleting the parts one by one leaves a half-split transaction without its payee; check it again when the client version changes.
- `split` takes percents, or `{ categoryId, amount }` for every part: exact cents, signed like the transaction and adding up to it (400 otherwise).
- `GET /purchases?category=` lists what went into one category this month up to the end of this week, newest first: `here` is its part, `parts` all of it, and `week` the first day of this week. `fixed` ones are tied to another account and cannot be moved.
- `POST /purchases/:id { was, parts }` puts a sorted purchase into other categories, with the same rules as a deposit below. Amounts are signed like the purchase.
- `GET /deposits` lists money that came in during the last 90 days and is sorted, with its parts. `POST /deposits/:id { was, parts }` puts one into other categories; `was` is how the caller saw it, and a deposit that changed since is left alone (409). Transfers, and deposits with a transfer among their parts, are left out.

## Closing a month
- `GET /months` lists the months that can be closed, newest first: `ended`, `closed` (`{ at, by }` or null), `due` (ended and not closed) and how many of its purchases are `unsorted`. That is last month, and this month on its last day. Months from before the bridge knew about closing are never `due`.
- `POST /months/close { month }` marks one as closed for everyone; `again: true` opens it again. Any other month answers 409. Closing is a note in `household.json`: it changes no budget amount and locks nothing, so a late purchase can still be sorted into it.
- The amounts are settled by the plans below, asked for with that month as `from` and `to`. An older bridge without `/months` answers 404 and the app then leaves closing out.

## Month-end helper (extra-income pool)
Config keys (same file as the forecast): `balancingFrom` (first month, `YYYY-MM`), optional `baseIncome` (`{ "<income category>": cents }`, overrides the budgeted income base) with `baseIncomeUntil` (`YYYY-MM`, the last month it counts), `excludeIncome` (income categories to ignore, default `starting balances`).

- `GET /balancing/proposal` previews the plan (per-month extra, where it goes, overspend after); nothing is written.
- `POST /balancing/apply { id, from, to }` writes it. The id must match the preview, so a changed plan is refused (409).
- Applied amounts are logged in the bridge data directory (`balancing-log.json`), so the same extra income is never spent twice. `POST /balancing/record { month, amount }` marks extra income already spent outside the app.
- Every apply is logged before the first budget is written. If a write fails, the earlier ones are put back; if that fails too, the entry stays in the history so it can be undone.
- `POST /balancing/revert { id }` restores the previous amounts. A budget changed since is left alone and reported.

## Zero-sum rebalance
Moves budget from categories with spare balance into overspent ones, biggest deficit first. Config keys: `protect` (category names it never takes from, such as rent or bills due soon) and `savingsCategory` (default `Savings`).
- `GET /rebalance/proposal?from=&to=&includeSavings=0|1` previews; by default it covers only the month that just ended, because a positive balance in the current month may be a bill that has not hit yet.
- `POST /rebalance/apply { id, from, to, includeSavings }` writes it (id must match the preview). It is logged, and `POST /balancing/revert` undoes it.
- Rules: budgets never go below zero (only Savings may, and only when `includeSavings` is on, after every other donor); a donor is limited so it is not overspent in a later month through carryover, up to and including the current month; overspent categories are never donors.
- The bridge pulls changes from the server every 5 minutes and before reads, so edits made in the Actual app are picked up. A read waits at most 2.5 seconds for a slow server, then answers from the local copy. Applying or undoing a change always waits for a fresh pull, and is refused if that fails.

## Savings sweep
Moves free budget into the Savings category. "Free" is spare balance left after every overspent category has been covered (the rebalance comes first), so the two never compete. Protected categories are never touched, no budget goes below zero, and Savings is never a donor.
- `GET /sweep/proposal?month=&amount=` previews (defaults to the month that just ended and all free money; `amount` in cents is capped at what is free). It includes a cash check: the 14-day forecast low with pay late, minus the amount, against the buffer.
- `POST /sweep/apply { id, month, amount? }` writes it (id must match the preview). It is logged, and `POST /balancing/revert` undoes it.
- Budgets are plans, not cash. The cash check warns when moving that much real money to the Savings account could leave Checking under the buffer.

## Recovery tracker
`GET /recovery?from=` (defaults to `balancingFrom`) returns, per month from `from` to the current month, the running overspend, the extra income received and the amount applied, plus totals: `poolRemaining` (extra income not yet used), `overspentNow`, and `leftToRecover` (what is still overspent after the unused extra income is counted). The current month's extra income is not counted until the month ends. The app shows the totals at the end of Close the month.

## App behaviour
- Four tabs: This week, Sort, Coming up, More (Weekly wrap-up, Close the month, Money in, Bank accounts, Undo a past change, Settings). `AppData` holds everything loaded, so a change on one screen reaches the others.
- The app opens straight into the tabs when an address and token are saved (Settings > Connect to another server clears them).
- Reads are saved on the phone. This week and Coming up show the saved copy at once while the fresh one loads. When the bridge cannot be reached (after two more tries) a note says how old the numbers are; it retries from there, and when the app comes back to the front. Writes always need the bridge. The saved copy is cleared when the connection is changed.
- "Can I afford it?" is answered on the phone from the weekly numbers with the same rules as `POST /afford`.
- Sort (`Sorter`) saves in the background, one write at a time and in order. A purchase that could not be saved comes back to the list; undo removes the category or split on the server.
- Sort offers to do the same for other purchases from the shop that was just sorted (`Sorter.alike`); one Undo brings all of them back.
- This week offers to close the month on its last day, and through the next month until someone does.
- Repeating reminders (wrap-up, sorting, last day of the month) are set in Settings and kept in the encrypted copy. They are scheduled on the phone, so the sorting one cannot know whether anything is waiting.
- Coming up: "Remind me" sets one local notification (9 AM on the last day to move the money, or 5 PM) without amounts. "I moved it" hides the to-do for a week, unless more is needed. Both are kept in the encrypted copy.
- `app/test/fake_bridge.dart` is a bridge with made-up numbers for widget tests.

## App lock and encryption
- The app is locked until the device owner unlocks it with biometrics or, when biometrics are not available or fail, the device PIN/passcode. It locks again after 30 seconds in the background, and while it is in the background the screen shows a cover instead of the budget (so the app switcher shows nothing).
- The saved bridge address and token live in a hardware-backed keystore entry that needs that unlock for every read. On Android it is a keystore AES key (API 28+, so the minimum is set to 28); on iOS a keychain item with `userPresence` access control, only while a passcode is set, never backed up or synced.
- The same entry holds a random 256-bit key. The offline copy of the bridge's answers is encrypted with AES-256-GCM under that key, and its entry names are hashed, so the files on the phone show neither the data nor the address. Changing the bridge in Settings wipes the login and the saved copy.
- If the phone's biometrics change (a new fingerprint is added) or the passcode is removed, the keystore key is invalidated: the app asks for the bridge address and token again. Nothing is lost on the bridge side.
- Versions before the lock stored the login unprotected; the first unlock moves it into the vault and removes the old copy.
- iOS: iPhone only, iOS 15 or newer, `https://` only, with Face ID permission text. It needs a Mac to build; Xcode Cloud makes the store builds ([XCODE_CLOUD.md](XCODE_CLOUD.md)).
