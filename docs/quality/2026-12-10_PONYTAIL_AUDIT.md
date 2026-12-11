# Ponytail audit: nfl-opponent-report

Run of Dec 10, 2026, following the `ponytail-audit` skill (github.com/DietrichGebert/ponytail, `skills/ponytail-audit/SKILL.md`). Report only: no code was changed.

**What this repo does:** Every Tuesday a GitHub Action loads nflverse play-by-play into DuckDB, builds about 40 numbered SQL models, runs 46 data tests, and publishes a one-page report on the Bears' next opponent plus a live page for all 32 teams. Midweek update runs refresh injuries, lines and weather, and lock each game's predictions and report-card calls before kickoff. Laptop scripts in `_tools/` push W2 predictions, QB news, game lines and prop lines into `config/`.

**Load assumed:** one scheduled job at a time (the workflow has a `concurrency` group), one maintainer, about 270 games a season. Scale is not a concern here. What matters most is that locked calls and graded records can never be changed after the fact, and that betting inputs are complete.

## Must fix

1. **Monday night games are dropped from the line and prop snapshots** (`_tools/lines_to_csv.py:47,90-91`, `_tools/props_to_csv.py:52,81-83`)
   - **What this is:** Both scripts work out which NFL week a game belongs to by counting weeks from "the Tuesday of week 1", set to Sep 8, 2026 at 00:00 UTC.
   - **Problem:** A Monday night kickoff (8:15 PM Eastern) is 00:15 to 01:15 UTC *on Tuesday*, so it lands in the next week. Example: DAL @ SEA on Mon Dec 7 kicked off about 01:15 UTC Dec 8. `week_of()` returns 14, the game id becomes `2026_14_DAL_SEA`, and `--week 13` filters it out. `config/line_snapshots.csv` has 12 week-13 games and no DAL @ SEA, while `config/w2_predictions.csv` has it. `props_to_csv.py` uses the same Tuesday-00:00-UTC window, so Monday night props go to the wrong week too.
   - **Fix:** Move the cutoff to Tuesday noon UTC (`datetime(2026, 9, 8, 12, tzinfo=UTC)`) in both files. No NFL game kicks off on a Tuesday morning. Two lines changed.
   - **If we skip it:** Edge alerts and prop stars never see the Monday night game, every week of the season.

2. **A "pretend date" run can lock or rewrite calls for games already played** (`R/pipeline.R:514-568`, `sql/export/site_predictions.sql:20-47`, `.github/workflows/weekly-report.yml:141-163`)
   - **What this is:** `export_predictions()` locks each game's win % and W2's star picks before kickoff, so the public record can't be edited later. "Before kickoff" is measured against `lock_before(run_date)`.
   - **Problem:** With `--date` set in the past, `lock_before()` returns that day's midnight, so games played since then count as "not kicked off". Their W2 numbers and star picks are taken fresh from today's `config/w2_predictions.csv` (the `w2_open` CTE replaces the locked row), and unlocked games are locked with today's stamp. `export_report_card_locks()` already refuses a pretend date (line 602); `export_predictions()` has no such guard. The workflow's `date` input on `main` then commits and deploys the result.
   - **Fix:** Copy the existing guard to the top of `export_predictions()`: `if (as.Date(run_date) != Sys.Date()) { message("predictions: not written for a pretend --date"); return(invisible(NULL)) }`. Three lines.
   - **If we skip it:** One manual re-run with an old date can quietly change graded W2 picks on the Betting trends page, which is the record the page exists to show.

## Should fix

3. **Season 2027 will crash the laptop scripts** (`_tools/lines_to_csv.py:47`, `_tools/props_to_csv.py:52`, `_tools/w2_refresh.ps1:33`)
   - **What this is:** The week-1 Tuesday is a hand-typed constant for 2026 only.
   - **Problem:** In September 2027, `WEEK1_TUESDAY[2027]` raises `KeyError`, and `w2_refresh.ps1` keeps counting weeks from Sep 8, 2026, so it asks W2 for week 53.
   - **Fix:** Keep one row per season in a CSV the three scripts read (like `config/trade_deadlines.csv`), or derive it from the first game date in `config/w2_predictions.csv`.
   - **If we skip it:** The first W2 run of next season fails or writes the wrong week.

4. **The laptop scripts that feed betting numbers have no tests** (`_tools/lines_to_csv.py`, `_tools/props_to_csv.py`, `_tools/w2_to_csv.py`, `_tools/qb_news.py`)
   - **What this is:** These scripts parse API answers into the CSVs the edge alerts and star picks are built on. Each already has a `--from-file` offline mode.
   - **Problem:** Nothing runs them on a saved sample, so finding 1 was never caught. The SQL tests can't see a game that never got a row.
   - **Fix:** One small `pytest` file: `week_of(2026, <Mon Dec 7 8:15 PM ET>) == 13`, plus one saved `/odds` sample through `rows_for()` that checks every game in the sample comes out. Run it in CI (see 6).
   - **If we skip it:** The next parsing bug also shows up as a quietly missing game.

5. **The same "has this game kicked off?" rule is written seven times, with two different clocks** (`R/pipeline.R:298-309, 485-491, 609-612, 834-842`, `sql/export/site_predictions.sql:23-27, 43-47`, `sql/models/36_game_weather.sql:20`)
   - **What this is:** Kickoff is built from `gameday || ' ' || left(gametime, 5)` in Eastern time, then compared with "now".
   - **Problem:** `freeze_started_games()`, `lock_weather()` and `game_started()` use the real clock (`Sys.time()`); the prediction and report-card locks use `run_date`. That split is why finding 2 exists. It also breaks the repo's own rule "a definition lives in one model" (`sql/models/CONTEXT.md`).
   - **Fix:** One model, for example `stg_kickoffs (game_id, kickoff_et)`, read by every place that needs it, plus one `now_et` value passed in from R. Deletes about 20 lines.
   - **If we skip it:** The next lock or freeze added copies the rule again, maybe with the wrong clock.

6. **A pull request runs no checks** (`.github/workflows/weekly-report.yml:3-35`)
   - **What this is:** The 46 data tests only run on the schedule, on a W2 push, or by hand.
   - **Problem:** A model change that breaks a test is merged first and found by the next Tuesday run, which then publishes nothing that week ("the last good report stays live").
   - **Fix:** Add a `pull_request` trigger that runs `Rscript run_pipeline.R --no-render` and skips the commit, issue and deploy steps (they already check `github.ref == 'refs/heads/main'`). Add `ruff check _tools` and the test from 4 to the same job.
   - **If we skip it:** Model bugs reach `main` and cost a week's report.

7. **Nine model tables have no test that reads them** (`sql/models/09_stg_charting.sql`, `10_team_game_tendencies.sql`, `14_last_season_ranks.sql`, `15_three_things.sql`, `17_trade_feed_status.sql`, `21_formation_tells.sql`, `27_week1_carryover.sql` (`coaching_changes`), `29_scout_picks.sql`, `32_elo_ratings.sql` (`elo_params`))
   - **What this is:** `sql/models/CONTEXT.md` says "A new model ships with at least one test."
   - **Problem:** These tables reach the report or the live page, but no file in `sql/tests/` names them. Some are covered indirectly (for example `team_game_tendencies` through the snapshot tests). `29_scout_picks` and `15_three_things` are the headline findings on the one-pager and have no direct check.
   - **Fix:** One test each for `scout_picks` and `three_things` (one row per team and week, rates within 0 to 1). Leave the rest unless one breaks.
   - **If we skip it:** A wrong headline finding is published with nothing to stop it.

## Nice to have

8. **The edge-alert "still open" check depends on the machine's time zone** (`R/pipeline.R:780`)
   - **What this is:** `kickoff > now()::TIMESTAMP` compares a UTC kickoff with DuckDB's local time.
   - **Problem:** On Actions (UTC) it is right. A run on the laptop (Central time) treats games as open for 6 hours after kickoff.
   - **Fix:** `kickoff > (now() AT TIME ZONE 'UTC')`.
   - **If we skip it:** A local run can list a started game as an open alert.

**Verdict:** Healthy and unusually well documented for its size. Fix 1 first because it loses a game every week, then 2 because it protects the record.

**Lean:** about -20 lines possible (finding 5). The repo has no dead code worth deleting: every model table, R function and `_tools` script is referenced, and the Python passes `ruff` with no real findings.

**Not checked:** `site/*.html` (2,400 lines of hand-written page JavaScript), `report/opponent_report.qmd` beyond its inputs, the body of most SQL models (I read the R pipeline, the workflow, the prediction export, the edge-alert inputs and all `_tools/*.py`). Nothing was run: the pipeline needs a full nflverse load and the laptop's betting repo.
