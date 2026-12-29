---
name: Weekly Grind
description: Is there money left for this, this week?
colors:
  primary: "#006A60"
  surface: "#F4FBF8"
  careful: "#7A4F00"
  careful-panel: "#FBEBD0"
  over: "#BA1A1A"
  over-panel: "#FFE4E0"
  good-panel: "#DDF1EC"
  track: "#D3DEDA"
typography:
  display:
    fontFamily: "Roboto"
    fontSize: "60px"
    fontWeight: 700
    lineHeight: 1.15
  headline:
    fontFamily: "Roboto"
    fontSize: "28px"
    fontWeight: 700
    lineHeight: 1.22
  title:
    fontFamily: "Roboto"
    fontSize: "18px"
    fontWeight: 500
    lineHeight: 1.35
  body:
    fontFamily: "Roboto"
    fontSize: "17px"
    lineHeight: 1.42
  label:
    fontFamily: "Roboto"
    fontSize: "17px"
    fontWeight: 500
rounded:
  tile: "16px"
  panel: "20px"
  answer: "24px"
spacing:
  gap: "8px"
  edge: "20px"
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "#FFFFFF"
    height: "56px"
---

# Design System: Weekly Grind

## Overview
Calm and direct, like a friend who is good with money: a sentence first, then the figure that backs it. Material 3 with larger text, because it is read at arm's length in a shop. The source of truth is `app/lib/theme.dart` and `app/lib/widgets/common.dart`.

## Colors
Material's teal scheme (`ColorScheme.fromSeed(Colors.teal)`) in light and dark, plus three meanings Material has no role for, in the `Tones` theme extension:
- **Good:** teal. It fits, or it is done.
- **Careful:** amber. Nearly used up, or something to do soon.
- **Over:** red. Past the limit, or not working.

Each has a text color and a panel color, and a dark version of both. Dark mode's surfaces are a charcoal green-gray, set in `theme.dart` a few steps above Material's near-black. Use `context.tones` and `context.scheme`, never a hex value in a screen.

**The Quiet Row Rule.** A budget that is fine gets no color on its number. Color means something to notice.

## Typography
Roboto through the Material roles, a step larger than Material's defaults. Headlines are sentences ("Money left in 6 of 8 budgets"), at most one per screen. Amounts in lists use tabular figures.

## Layout
One column with 20 dp edges and 8 dp between related tiles. The main button sits at the bottom, within thumb reach. The usual amount of a week, what earlier weeks left or went over by, and what was spent are listed on a budget's own page, not in the list. Two-column tiles become one column when text is set very large.

## Elevation & Depth
Flat. Panels are tonal (`surfaceContainer`), without shadows.

## Shapes
Buttons are pills, tiles 16 dp, panels 20 dp, the answer 24 dp.

## Components
- **Choice tile:** 56 dp or taller. Solid teal for the usual answer, outlined when selected.
- **Meter:** how much is used, 6 dp in lists and 16 dp on its own.
- **Purchase list:** what went into a budget, this week first, each with its shop, day and account. Tapping one asks where it should go.
- **Split it:** one purchase or deposit over several budgets, an amount for each. Every row says what the budget is over or has left and has one button that fills the amount (Cover it, or The rest). Save waits until all of it has a place.
- **Group heading:** the headings and order from Actual on This week and in Sort's full list. It folds its budgets away and stays folded on that phone; folded, it says how many are over or what is left.
- **To-do strip:** one line and an arrow, teal or amber, only on This week.
- **Answer panel:** "Yes", "Yes, but" or "Better not", then one sentence. It stays above the keyboard.
- **Undo bar:** in Sort it stays until the next purchase, not on a timer. It also offers to do the same for others from that shop. Elsewhere a line with Undo stays for ten seconds, and the change can still be put right later.
- **Done page:** a check mark, what happened, and the way back.

## Do's and Don'ts
### Do:
- **Do** write the way people talk: "Your banks are up to date", not "Sync completed".
- **Do** say the word with the color: "$64 over".
- **Do** round what is left down and what is over up.
### Don't:
- **Don't** stack several cards of figures on one screen.
- **Don't** use a dialog where a question on the page will do. Undoing an older change and changing the server are the exceptions.
- **Don't** show a chart without the sentence that says what it means.
