# config - facts typed in by hand

One job: hold what nflverse doesn't publish (yet). Each CSV explains its columns in its header comments.

| File | When to edit | Read by |
|---|---|---|
| `trades_manual.csv` | a trade happens in season (one row per player) | `load_manual_trades()` -> `sql/models/06_stg_trades.sql` |
| `trade_deadlines.csv` | before Week 1 each season (one row: season, deadline) | `load_manual_trades()` -> `sql/models/06_stg_trades.sql` |
| `stadiums.csv` | the schedule names a stadium not in it (a "No stadium location" warning) | `load_stadiums()`, `fetch_weather()` -> `sql/models/36_game_weather.sql` |
| `w2_predictions.csv` | written and pushed by the laptop's scheduled `_tools/w2_refresh.ps1` (by hand: `python3 -I _tools/w2_to_csv.py <w2 json>`, then commit); never typed by hand; a push starts an update run | `load_w2_predictions()` -> `sql/models/38_w2_predictions.sql` |
| `w2_backfill.csv` | written on the laptop (`python3 -I _tools/w2_to_csv.py --backfill <w2 json>`) for weeks W2 never ran live; never typed by hand | `load_w2_predictions()` -> `sql/models/38_w2_predictions.sql` (backfilled star record only) |
| `w2_oof_2019_2024.csv` | exported once on the laptop from the betting repo's W2 walk-forward run (2019-2024, no 2025); never typed by hand | backtests of the calls against W2 and the market (not read by the site build) |
| `prop_lines.csv` | written by `_tools/props_to_csv.py` on the laptop (player prop lines from The Odds API, median line only); never typed by hand | `load_prop_lines()` -> `sql/models/40_prop_stars.sql` |
| `qb_starters.csv` | written by `_tools/qb_news.py` on the laptop (run by `_tools/w2_refresh.ps1` on every W2 run: Claude Code searches the news for each team's expected starting QB); never typed by hand; a push starts an update run | `load_qb_starters()` -> `sql/models/39_pick_stars.sql` (1-star gate when the starter differs from last game's main passer) |
| `line_snapshots.csv` | written by `_tools/lines_to_csv.py` on the laptop at the end of every W2 run (game lines from The Odds API, consensus and best DraftKings/FanDuel line per side, with W2's numbers at that moment); never typed by hand; a push starts an update run | `load_line_snapshots()` -> `sql/models/41_edge_alerts.sql` |
| `coaching_changes_manual.csv` | offseason HC/OC/DC changes, before Week 1 | `sql/models/27_week1_carryover.sql` |

How and why trades are tracked: [definitions](../_shared/definitions.md), "Trades during the season".

## Check
`sql/tests/test_manual_trades_parse.sql`, `test_trades_teams_valid.sql`, `test_no_trades_after_deadline.sql` and `test_trade_deadline_known.sql` pass on the next run. Every run also checks all 32 teams' weekly rosters for team switches that no trade list has, and keeps the open "Trades to confirm" GitHub issue up to date with them (`check_league_moves()`). Each one there is either a trade to add here or a waiver claim to leave alone; it drops off once its row is here.
