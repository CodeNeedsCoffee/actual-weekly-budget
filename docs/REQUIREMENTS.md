# Weekly Grind: requirements

A phone app on top of a self-hosted [Actual Budget](https://actualbudget.org/) server.

## Primary goal
Look at something this week and understand whether it is within budget to buy. Everything else supports that.

## Features

### 1. The week
- Turn monthly budgets into what is left this week. Weeks run Sunday to Saturday and end early when the month does.
- "Can I afford it?": enter a price and a budget, and get yes, yes but, or better not.
- When a price does not fit, move what is missing from another budget that has it left this week.
- Every month starts with fresh budgets, also in the middle of a week. A short week gets its share by days.
- Show money left from earlier months apart, and use it only once this month's amount is gone. Savings keeps adding up.

### 2. Sorting purchases
- Sort new purchases one at a time, with as few taps as possible, and show how many are waiting.
- Sort several purchases from the same shop at once.
- Show the purchases behind each budget, and move or split one that is already sorted.
- Split one purchase or deposit over several budgets. Shops that are always split the same way can have a rule.
- Link the two sides of money that only moved between accounts.

### 3. Suggestions
- Suggest a category from earlier purchases at the same shop, ignoring store numbers and places.
- Never apply a suggestion without a tap.

### 4. Bank accounts
- Ask the banks for new purchases from the app, and on the bridge's own schedule (`BANK_SYNC_HOURS`).
- Show when each account last updated and warn when one is behind.

### 5. Weekly wrap-up and closing the month
- Settle what last week went over by, from budgets that had money left, or carry it over. In the first week of a month there is nothing to settle.
- Offer to close the month on its last day, and at any time in the month after. Say when purchases are still unsorted, and let a closed month be opened again.
- Cover overspent budgets at the end of the month: from extra income first, then from budgets with money to spare, and from Savings last.
- Extra income is what came in above the budgeted income. Months above and below it are netted.
- Show every change before it is made, keep the earlier amounts, and allow it to be undone.

### 6. Savings
- Suggest how much can go to Savings and from which budgets, without leaving Checking short.

### 7. Coming up
- Look 14 days ahead and warn when Checking would drop below a chosen cushion, with the lowest day.
- Count a paycheck as possibly late, and use the worst case for bills whose amount varies.
- Bills on a credit card reach Checking only when the card is paid, so they are shown separately.
- Say how much to move from Savings and by when, and how much of a card can safely be paid.

### 8. Emailed statements
- When one payment covers several bills, offer the exact split from its emailed statement.

## What Actual allows
- Access is through the `@actual-app/api` Node client. Its version must match the server's.
- The public API cannot write splits. The client's internal `rule-apply-actions` handler can, without creating a rule. It is not a public API, so the client version is pinned and `bridge/tools/live-check.mjs` tests it against a real server.
- Bank sync goes through whatever the Actual server uses, such as SimpleFIN, which limits requests per day.
