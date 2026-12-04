# records - star picks and their graded record

One job: keep W2's star picks and their graded record, the lock source for the grading. GitHub Pages serves only `site/`; since Dec 4, 2026 the site gets a full copy of the predictions file and the Betting trends page (`../site/bets.html`) shows the stars and their record.

| File | Written by | What it holds |
|---|---|---|
| `stars-<season>-week<NN>.json` | `export_private_stars()` -> `../sql/export/private_stars.sql`, every run | the week's moneyline and total picks with stars, edge, hit chance, reasons; prop leans |
| `edge-alerts-<season>.json` | `write_edge_alerts()` -> `../sql/export/private_edge_alerts.sql`, every run | every edge alert of the season (early line, best price, W2, edge, tier, where the line went, CLV, W/L/P) and the record by market and tier |
| `predictions-<season>.json` | `export_predictions()` -> `../sql/export/site_predictions.sql` | every locked call with W2's star picks locked before kickoff and graded W/L/P, plus the backfilled star record; the lock source. `../site/data/predictions-<season>.json` is a full copy of this file (stars and backfill included) |

Rules: [definitions](../_shared/definitions.md), "Pick stars" and "Edge alerts". Never edited by hand.

## Live since Dec 4, 2026
The stars are on the site: `export_predictions()` copies this file whole to `../site/data/`, and `../sql/export/site_bets.sql` writes the week's picks, trend checks and prop streaks to `../site/data/bets-<season>-week<NN>.json` for `site/bets.html`. The `stars-*` files here stay as the private weekly snapshot.

Edge alerts go to the site once their CLV record holds up (Chris, Dec 2, 2026: start as email, move to the site as something for viewers to investigate): add an `edge_alerts` list to `../sql/export/site_week.sql` (copy the alert fields from `private_edge_alerts.sql`, this week's games only) and draw it in `site/scout.html`.
