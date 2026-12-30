# App Store listing

Text entered in App Store Connect, iPhone only. [XCODE_CLOUD.md](XCODE_CLOUD.md) covers the build. Not submitted for review yet. Placeholders are in `[BRACKETS]`.
`tools/check-store-text.py` checks the lengths against Apple's limits.

## App information

**Name** (30)
```name
Weekly Grind
```

If Apple says the name is taken, use `Weekly Grind: Budget Check`.

**Subtitle** (30)
```subtitle
What’s left to spend this week
```

| Field | Answer |
|---|---|
| Bundle ID | `com.codeneedscoffee.weeklygrind` |
| SKU | `weeklygrind-ios` |
| Main category | Finance |
| Second category | Productivity |
| Price | Free, with no in-app purchases |
| Countries | United States and Canada (see [Encryption](#encryption)) |
| Copyright | `2026 CodeNeedsCoffee` |
| Privacy policy | https://weeklygrind.codeneedscoffee.com/privacy |
| Support | https://weeklygrind.codeneedscoffee.com/support |
| Marketing | https://weeklygrind.codeneedscoffee.com |
| Release | Manual, so you choose the day |

## Version text

**Promotional text** (170, can change without a review)
```promo
Standing in the shop, wondering if you can? Type the price, pick a budget and get a straight answer. Tap “Try the demo” to look around with made-up numbers.
```

**Keywords** (100 bytes, no app or company names)
```keywords
budgeting,money,spending,envelope,afford,paycheck,bills,groceries,household,finance,selfhosted
```

**Description** (4000)
```description
Is there money left for this, this week? Weekly Grind turns the monthly budget you keep in Actual Budget into what is left this week, so you can check before you pay.

YOU NEED YOUR OWN SERVER
Weekly Grind works with an Actual Budget server that you run, plus a small free program called the bridge that runs next to it. The steps are at weeklygrind.codeneedscoffee.com/setup.

No server? Tap “Try the demo” to look around with made-up numbers.

CAN I AFFORD IT?
Type a price, pick a budget and get a straight answer: yes, yes but, or better not.

SORT
See each new purchase one at a time and say where it belongs.

COMING UP
See whether your checking account holds until payday, even if pay is late.

WEEKLY WRAP-UP
Close the week. What you left or went over by carries into the next one.

IN YOUR HANDS
• Changes to your budget are shown first, and past changes can be undone.
• Two people can use it at once, each with their own login.
• Your last numbers stay readable without a connection.

PRIVATE
• The app talks only to your server. We never see your budget.
• No ads, no analytics and no tracking.
• Your login is kept behind Face ID, Touch ID or your passcode.
• It never asks for your bank login.

Weekly Grind is free and open source. It is an independent app, not made or endorsed by the Actual Budget project.
```

“What’s New” does not exist for a first version.

## Screenshots
Five, 1206 × 2622 (iPhone 17 Pro, the size Apple requires), all from the demo, in `fastlane/screenshots/en-US/`. Apple reuses them for the other iPhone sizes. No iPad set is needed.

## App Review

**Sign-in required:** No. The demo needs no account.

**Contact:** `[YOUR NAME]`, `[YOUR PHONE]`, and the email on the support page

**Attachment:** the screen recording described below.

**Notes** (4000)
```notes
HOW TO REVIEW WITHOUT A SERVER
Open the app, scroll down on the first screen and tap “Try the demo”. No account or login is needed. The demo opens every main page with made-up numbers and sends nothing. Tap “Leave” at the top to return to the first screen.

1. SCREEN RECORDING
Attached: two recordings from the same physical iPhone, joined. It starts by launching the app and goes through the main pages of the demo. The Face ID and notification questions appear only after someone connects to their own server, so they are not in the demo: Face ID keeps the login on the phone private, and notifications are for reminders the user turns on.

2. PURPOSE AND AUDIENCE
Weekly Grind is for people who keep their household budget in Actual Budget, an open source budgeting program they run on their own server. It shows what is left to spend this week, and answers “can I afford this?” before a purchase.

3. LOGIN
“Server address” and “Token” on the first screen are for people who run their own server. They make the token themselves on that server. We do not create, hold or see accounts, so the app has no sign-up and no account to delete. Settings > “Connect to another server” deletes the login and saved numbers from the phone.

4. OUTSIDE SERVICES
None of ours. The app connects only to the address the user enters. It has no ads, analytics, tracking, crash reporting or AI services, and does not download code.

5. REGIONS
The app works the same everywhere.

6. REGULATED INDUSTRY
The app is a budget viewer. It does not hold or move real money, offer loans or trading, or give investment advice. It never connects to a bank: bank syncing, if the user has it, is part of their own Actual Budget server. “Move money” means moving amounts between categories in the user’s own budget, or a reminder to make a transfer themselves at their bank.

7. PURCHASES
None. The app is free with nothing to buy.

8. CONTENT FROM OTHER PEOPLE
None. There is no public or shared content and no messaging.

NOTIFICATIONS
Optional reminders are created on the phone and never show amounts. There is no push service.
```

### Screen recording to make on a real iPhone
Use the current iOS and start from the home screen. Record only the demo, never the real budget. It takes about a minute.

1. Open the app and show the first screen.
2. Tap “Try the demo”.
3. Scroll the budgets, then tap “Can I afford it?”.
4. Type 35, tap Groceries, read the answer, then go back.
5. Tap Sort, then tap Groceries for the purchase.
6. Tap Coming up and scroll.
7. Tap More, then Weekly wrap-up, then go back.
8. Tap Settings, then “Leave the demo”.
9. Stop recording on the first screen.

Apple wants a real iPhone, so a simulator recording is only a guide.

## App Privacy
**Do you or your partners collect data from this app?** No, so the label reads “Data Not Collected”.

Why this is true: Apple counts data as collected when it is sent off the phone and the developer or a partner can keep it. This app sends data only to a server the user runs, and we have no access to it. The app has no analytics or crash reporting. **Tracking:** No.

Check this again before each release. Crash reports, over-the-air updates or a server of ours would change the answer.

## Age rating
Answer **None** or **No** to every question: no violence, sexual content, profanity, drugs, gambling, contests, medical content, messaging, shared content, ads or open web browsing. Expected result: the lowest rating. Not made for kids: leave “Made for Kids” off.

## Encryption
App Store Connect asked this on the first upload. The answer is a legal statement by the account holder.

- **What the app does:** it connects over `https`, and encrypts its saved numbers with AES-256-GCM. Both come from libraries inside the app instead of from iOS.
- **Closest answer in Apple’s list:** standard encryption algorithms instead of, or in addition to, the encryption within Apple’s operating system. Nothing in the app is proprietary.
- **What Apple’s table then asks for:** a French encryption declaration, and only if the app is offered in France. Starting with the United States and Canada avoids that form.
- **Answered on 2026-12-29:** the account holder chose the standard algorithms option, with France excluded. Apple then recorded the build as “App Uses Non-Exempt Encryption: No”, so `Info.plist` sets `ITSAppUsesNonExemptEncryption` to `false` and new builds are not asked again.
- Answer again before offering the app in France, or if the encryption in the app changes.

[Apple’s table](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption)

## Before pressing submit
- [ ] Real iPhone: demo, Face ID, connecting to a real server, a reminder arriving
- [ ] Built with Xcode 27 (required from April 2027)
- [ ] Upload finished processing with no email from Apple about missing permission text
- [ ] Recording from a real iPhone attached
- [ ] Contact name and phone filled in
- [ ] Privacy, support and setup pages open
- [ ] Every sentence in the notes is still true for this version
