# records - star picks kept off the site

One job: keep W2's star picks and their graded record while the stars are tested, without publishing them. GitHub Pages serves only `site/`, so nothing here is on the live page (the repo itself is public, so the files are visible on GitHub).

| File | Written by | What it holds |
|---|---|---|
| `stars-<season>-week<NN>.json` | `export_private_stars()` -> `../sql/export/private_stars.sql`, every run | the week's moneyline and total picks with stars, edge, hit chance, reasons; prop leans |
| `edge-alerts-<season>.json` | `write_edge_alerts()` -> `../sql/export/private_edge_alerts.sql`, every run | every edge alert of the season (early line, best price, W2, edge, tier, where the line went, CLV, W/L/P) and the record by market and tier |
| `predictions-<season>.json` | `export_predictions()` -> `../sql/export/site_predictions.sql` | every locked call with W2's star picks locked before kickoff and graded W/L/P, plus the backfilled star record; the lock source. `../site/data/predictions-<season>.json` is this file without the star fields |

Rules: [definitions](../_shared/definitions.md), "Pick stars" and "Edge alerts". Never edited by hand.

## Going live
When the stars are ready for the site, add `picks` and `prop_picks` back to `../sql/export/site_week.sql` (copy them from `private_stars.sql`) and stop stripping the star fields in `export_predictions()`; `site/scout.html` already draws them.

Edge alerts go to the site the same way, once their CLV record holds up (Chris, Dec 2, 2026: start as email, move to the site as something for viewers to investigate): add an `edge_alerts` list to `../sql/export/site_week.sql` (copy the alert fields from `private_edge_alerts.sql`, this week's games only) and draw it in `site/scout.html`.
