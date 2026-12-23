# sql/models - turn raw play-by-play into tendencies

One job: every table the report, live page and notes read, as plain SQL.

## Inputs
- Working (this run): `raw_pbp`, `raw_schedules`, `raw_teams` and side feeds in the local DuckDB file data/nfl.duckdb (never committed), loaded by `R/pipeline.R`
- Reference (every run): `../../_shared/definitions.md`
- Reference (every run): `../../config/trades_manual.csv`, `../../config/coaching_changes_manual.csv`

Do NOT load: `site/reports/`, `site/data/`.

## Process
1. Files run in file-name order (`build_models()`); a model may only read lower-numbered models.
2. Numbering bands: `01-09` staging and feeds, `10-17` tendencies, ranks and trades, `18-31` targets, formations, defense, direction, notes and grading, `32-43` betting lines, Elo, predictions, injuries, weather, coverage, W2, pick stars, edge alerts, and the Betting trends page's trend checks and prop streaks, `44` the report card's big moments (it reads `31_report_card`), `45` the game recap (it reads `22`, `33`, `38` and `44`'s play-line macros) (`07_stg_market_lines` and `08_stg_injuries` are staging).
3. Store counts and sums; compute rates last. Every number keeps its `n`.
4. A report for week N uses only games before week N.
5. A definition lives in one model; others read it from there.

## Outputs
- One table or view per file, named for the file without its number.

## Check
`sql/tests/` runs right after: every test returns zero rows or the run stops. A new model ships with at least one test.
