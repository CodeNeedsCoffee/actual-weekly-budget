# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users
Someone who keeps a household budget in Actual Budget and wants an answer on the phone, often standing in a shop. They know their own budget, but not budgeting jargon. Two people in a household can use it at once, each with their own login.

## Product Purpose
Look at something this week and know whether it is within budget to buy. Everything else supports that: sorting purchases, seeing whether Checking holds until payday, and catching up at the end of the month.

## Positioning
Actual plans by the month. Weekly Grind turns that into what is left this week, with what earlier weeks of the month left or went over by counted, and answers "Can I afford it?" in one line.

## Operating Context
- Actual Budget runs on the owner's own server. A small bridge service next to it does the calculations; the app talks only to the bridge.
- Used in short moments: in a shop, on the sofa sorting purchases, once a month to close it.
- The connection can be slow or missing, so saved numbers show first and always say how old they are.

## Capabilities and Constraints
- Weeks run Sunday to Saturday and end early when the month does.
- What a week leaves or goes over by is carried into the next one in full, unless the Weekly wrap-up covers it. Bills and savings are counted by the month.
- Every month starts fresh, also in the middle of a week: nothing over or left is carried in, and a short week gets its share of the month by days. Only Savings keeps adding up. Money left from earlier months is shown apart and helps once the month's own money is gone.
- A month can be closed on its last day and during all of the next one. Nothing breaks when nobody does.
- Money is moved between budgets, never between real accounts. Text must not suggest otherwise.
- Every change to budget amounts is previewed as a question first and can be undone. A purchase can be moved after it is sorted.
- Suggestions are never applied by themselves.
- Amounts never appear in notifications or in files that are not encrypted.
- Terms: Sort (not inbox), Coming up (not forecast), cushion (not buffer), Close the month (not month end, tidy-up or rebalance), Weekly wrap-up (cover, carry over), over (not overspent), purchase (not transaction). "Bridge" appears only where someone sets up the server.
- Android comes through its own F-Droid repository. iPhone (not iPad) is meant for the App Store; so far it has run in the simulator and is in TestFlight.

## Brand Commitments
The name is Weekly Grind. Teal is the app's color.

## Product Principles
1. One question per screen.
2. What needs you comes first; the numbers follow.
3. Whole dollars, rounded so they never promise too much. Cents only when sorting a purchase or checking a change.
4. Say what happened and offer the way back.
5. Honest about age and uncertainty: saved copies, late pay and unsaved changes are named.

## Accessibility & Inclusion
Works at 200% text size on a small phone (tested), color never carries meaning alone, and buttons are at least 48 dp. No specific needs were given.
