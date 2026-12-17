# EGM drift report: nfl-opponent-report

Run of Dec 10, 2026, following the `egm-drift-report` skill (github.com/google/elephant-goldfish-model, `skills/egm-drift-report/SKILL.md`). Design documents checked: the repo's contracts (`AGENTS.md`, `CONTEXT.md`, `_shared/definitions.md`, and every folder's `CONTEXT.md`) against the current code on `main` (commit `6622e78`). Report only: no code or document was changed. `python3 -I _tools/links.py` passes (40 links and inputs, 0 broken), so every path the docs name exists; this report covers what the docs *claim*.

## _shared/definitions.md

*   **[High] Missing implementation**: Line snapshots are described as "one call for every game", but Monday night games never get a row.
    *   Design: `_shared/definitions.md:127`, "The Odds API, one call for every game ... Kept per game".
    *   Code: `_tools/lines_to_csv.py:47,90-91`. Weeks start at Tuesday 00:00 UTC, so a Monday 8:15 PM ET kickoff (Tuesday 01:15 UTC) is given the next week's game id and filtered out by `--week`. Evidence: `config/line_snapshots.csv` has no `2026_13_DAL_SEA` (Mon Dec 7) although `config/w2_predictions.csv` does. Same window in `_tools/props_to_csv.py:81-83`.
    *   Priority: The edge alert and prop stars silently skip one game every week, and a reader of the definition would assume they don't.
    *   Proposed action: Code change

## sql/export/CONTEXT.md

*   **[High] Unexplained deviation**: "A game that has kicked off is never locked" holds only for runs dated today.
    *   Design: `sql/export/CONTEXT.md:13`, "`export_predictions()` reads the existing file first, so a locked call is never rewritten, and a game that has kicked off is never locked."
    *   Code: `R/pipeline.R:563-568` (`lock_before()` returns the pretend date's midnight) and `sql/export/site_predictions.sql:34-63` (the `w2_open` CTE replaces locked W2 rows for any game after that time). `export_report_card_locks()` has a pretend-date guard (`R/pipeline.R:602-605`); `export_predictions()` does not.
    *   Priority: The locked record is the thing the Betting trends page is trusted for, and a dated re-run can change it.
    *   Proposed action: Code change

## site/CONTEXT.md

*   **[Medium] Unexplained deviation**: The doc says only `main` runs for the Bears publish, but does not say a run with a `date` input on `main` also publishes, with pretend-date data.
    *   Design: `site/CONTEXT.md:19`, "Runs from other branches or for another team upload reports as a workflow artifact and publish nothing."
    *   Code: `.github/workflows/weekly-report.yml:141-163` and `176-178` check only `github.ref` and `FOCAL_TEAM`, not `REPORT_DATE`.
    *   Priority: Someone testing an old week from the Actions tab would expect it to be safe, and it commits and deploys.
    *   Proposed action: Code change (skip the commit and deploy when `inputs.date` is set), or Design correction if publishing a dated run is wanted.
*   **[Low] Unexplained deviation**: The list of what the Action commits leaves out `records/`.
    *   Design: `site/CONTEXT.md:19`, "The weekly Action commits `reports/`, `data/`, `notes/drafts/` and `index.html` to `main`".
    *   Code: `.github/workflows/weekly-report.yml:146`, `git add site/reports site/data site/notes/drafts site/index.html records`.
    *   Priority: Wording only; `records/CONTEXT.md` already explains the folder.
    *   Proposed action: Design correction

## sql/models/CONTEXT.md

*   **[Medium] Unexplained deviation**: Nine model tables have no test that reads them.
    *   Design: `sql/models/CONTEXT.md:23`, "A new model ships with at least one test."
    *   Code: no file in `sql/tests/` names `stg_charting` (`09`), `team_game_tendencies` (`10`), `last_season_ranks` (`14`), `three_things` (`15`), `trade_feed_status` (`17`), `formation_tells` (`21`), `coaching_changes` (`27`), `scout_picks` (`29`) or `elo_params` (`32`). Search: each table name grepped across `sql/tests/*.sql`.
    *   Priority: `three_things` and `scout_picks` are headline content on the one-pager; the others are inputs checked indirectly.
    *   Proposed action: Code change for `three_things` and `scout_picks`; Accept deviation for the rest, with a line in the contract saying staging and parameter tables may be covered by downstream tests.
*   **[Low] Unexplained deviation**: Several files make more than one table, or a table not named for the file.
    *   Design: `sql/models/CONTEXT.md:20`, "One table or view per file, named for the file without its number."
    *   Code: `27_week1_carryover.sql` makes `coaching_changes` only; `31_report_card.sql` makes 4 tables (`report_card_pregame_fresh`, `report_card_pregame`, `report_card`, `report_card_plays`); `32_elo_ratings.sql`, `36_game_weather.sql` and `37_coverage_matchup.sql` (`coverage_team`, `coverage_players`) make 2 each.
    *   Priority: A reader looking for `coaching_changes` or `coverage_team` by file name won't find it, but nothing breaks.
    *   Proposed action: Design correction ("one job per file; its main table is named for the file")
*   **[Low] Unexplained deviation**: "A definition lives in one model" doesn't hold for kickoff time.
    *   Design: `sql/models/CONTEXT.md:16`, "A definition lives in one model; others read it from there."
    *   Code: kickoff built from `gameday || ' ' || left(gametime, 5)` in 7 places: `R/pipeline.R:299,487,611,838`, `sql/export/site_predictions.sql:26,46`, `sql/models/36_game_weather.sql:20`.
    *   Priority: The copies already disagree on which clock is "now" (see the High finding under `sql/export/CONTEXT.md`).
    *   Proposed action: Code change (one `stg_kickoffs` model)

## _tools (docstrings as design)

*   **[Low] Unexplained deviation**: The QB-news prompt says each game line shows its kickoff date, but it doesn't.
    *   Design: `_tools/qb_news.py:45`, "Games (away @ home, kickoff date):".
    *   Code: `_tools/qb_news.py:160`, each line is `away @ home (game_id)`; `config/w2_predictions.csv` has no date column.
    *   Priority: Claude is told to "use only reports dated before kickoff" without being given kickoff, so a Monday game's QB news may be judged against the wrong day.
    *   Proposed action: Code change (pass the date from the schedule) or Design correction (drop "kickoff date").

## AGENTS.md, CONTEXT.md, config/CONTEXT.md, records/CONTEXT.md, report/CONTEXT.md, sql/tests/CONTEXT.md

No drift detected. (Checked: every pipeline step, function and file each one names exists and does what it says; `MIN_N = 30` matches `report/helpers.R:36`; every test starts with a rule comment; no model reads a higher-numbered model.)
