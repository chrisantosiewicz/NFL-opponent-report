# records - star picks and their graded record

One job: keep W2's star picks and their graded record, the lock source for the grading. GitHub Pages serves only `site/`; since Dec 4, 2026 the site gets a full copy of the predictions file and the Betting trends page (`../site/bets.html`) shows the stars and their record.

| File | Written by | What it holds |
|---|---|---|
| `stars-<season>-week<NN>.json` | `export_private_stars()` -> `../sql/export/private_stars.sql`, every run | the week's moneyline and total picks with stars, edge, hit chance, reasons; prop leans |
| `predictions-<season>.json` | `export_predictions()` -> `../sql/export/site_predictions.sql` | every locked call with W2's star picks locked before kickoff and graded W/L/P, plus the backfilled star record; the lock source. `../site/data/predictions-<season>.json` is a full copy of this file (stars and backfill included) |

Rules: [definitions](../_shared/definitions.md), "Pick stars". Never edited by hand.

## Live since Dec 4, 2026
The stars are on the site: `export_predictions()` copies this file whole to `../site/data/`, and `../sql/export/site_bets.sql` writes the week's picks, trend checks and prop streaks to `../site/data/bets-<season>-week<NN>.json` for `site/bets.html`. The `stars-*` files here stay as the private weekly snapshot.
