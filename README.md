# Weekly Grind

Is there money left for this, this week? Weekly Grind turns the monthly budget you keep in [Actual Budget](https://actualbudget.org/) into what is left this week.

- **Can I afford it?** Type a price, pick a budget and get a straight answer.
- **Sort** asks where each new purchase belongs, one at a time.
- **Coming up** shows whether your checking account holds until payday, even if pay is late.
- **Weekly wrap-up** closes the week and carries what is left, or over, into the next one.
- **Close the month** settles what went over, on the last day or any time in the month after. Every month starts with fresh budgets, also in the middle of a week.

## Get the app
**Android:** add this repository in [F-Droid](https://f-droid.org/), then install Weekly Grind from it. Updates come the same way. [Steps](https://weeklygrind.codeneedscoffee.com/android).

    https://weeklygrind.codeneedscoffee.com/fdroid/repo?fingerprint=0DED0307030BCB63EA01E9267B644BE244B06BA5B611A1E6A04A3F93B57A3A05

**iPhone:** not out yet.

"Try the demo" on the first screen uses made-up numbers and needs no server.

## Set up the server
The app talks only to the small bridge in [`bridge/`](bridge), which runs next to your own Actual Budget server. Follow the [setup steps](https://weeklygrind.codeneedscoffee.com/setup); [docs/DEPLOY.md](docs/DEPLOY.md) has every option.

## Work on it
[docs/DEV.md](docs/DEV.md) covers the bridge and the app. `tools/build-android.sh` builds the Android release with standard Flutter.

[Privacy policy](https://weeklygrind.codeneedscoffee.com/privacy) · [Support](https://weeklygrind.codeneedscoffee.com/support) · [MIT licence](LICENSE)

Weekly Grind is an independent app, not made or endorsed by the Actual Budget project.
