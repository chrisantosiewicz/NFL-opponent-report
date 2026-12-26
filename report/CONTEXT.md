# report - the one-page opponent report

One job: render one matchup to HTML and PDF.

## Inputs
- Working (this run): the local DuckDB file data/nfl.duckdb (built by step 1, never committed), params `opponent` and `week` from `render_report()`
- Reference (every run): `helpers.R` (wording, `MIN_N = 30`, shift thresholds), `report.css`
- Reference (every run): `../_shared/definitions.md`

## Process
1. `opponent_report.qmd` reads models only; no new logic here (logic goes in `sql/models/`).
2. Rendered from inside `report/`; HTML is printed to PDF by headless Chrome (`print_pdf()`).
3. Findings are titles; any number under `MIN_N` plays is shown grey with an asterisk.
4. Page one reads in layers: a 5-second strip (what kind of offense, how good, biggest threat, each with a 1-32 rank bar), then "3 things to know" in plain words, then the panels. Plain wording lives in `helpers.R`.
5. A busy week that runs past letter height is shrunk just enough to print on one page (the script at the end of the `.qmd`).

## Outputs
- `site/reports/<season>-week<NN>-<OPP>.html` and `.pdf` (the Bears' opponent; kept in the archive)
- `site/reports/teams/<season>-week<NN>-<TEAM>.html` and `.pdf`: every other offense in the live page's week, scouted for the team it plays (`render_league_reports()`; only the current week is kept)

## Check
A person opens the PDF: it fits on one page and every number has its n.
