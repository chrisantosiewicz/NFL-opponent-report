# site - what GitHub Pages serves

One job: hold the published reports, the live scout page and the archive.

| Path | Kind | Written by |
|---|---|---|
| `scout.html`, `bets.html`, `recap.html`, `archive.html`, `index_template.html` | hand-edited pages | people |
| `index.html` | generated from `index_template.html`: "Who's your favorite team?" logo grid, Bears one-pager + archive | `build_site()` |
| `reports/` | generated Bears one-pagers (the archive) | `render_report()` |
| `reports/teams/` | generated one-pagers for every other team, this week only | `render_league_reports()` |
| `data/` | generated JSON, including the locked `predictions-<season>.json` and `report-card-locks-<season>.json` | `../sql/export/` |
| `notes/drafts/` | generated draft notes | `write_draft_notes()` |
| `notes/` | staff notes, final | Chris: [contract](notes/CONTEXT.md) |

Do not hand-edit generated files; change what writes them.

A home-page logo opens `scout.html?for=<TEAM>#<TEAM>/attack`: the team's attack plan (its offense vs this week's defense: where to attack, who to target, coverage); player trends for props are on the Predictions tab. `?for=` makes the scout page the fan's (brand, "Your team", a link back to the attack plan); without it the page is the Bears', as before. Tabs: `#<TEAM>/attack`, `#<TEAM>` (scouting), `#<TEAM>/predictions`. The "Want a one-pager?" box shows only when the team's report exists (checked with HEAD).

The weekly Action commits `reports/`, `data/`, `notes/drafts/` and `index.html` to `main`, then deploys this folder. Runs from other branches or for another team upload reports as a workflow artifact and publish nothing.

Betting trends: `bets.html` reads `data/bets-<season>-week<NN>.json` and `data/predictions-<season>.json`. One scroll: last week's results (graded picks, Won/Lost), top picks (3+ stars outside the edges), high-profit edges (W2's totals 6+ off the line), every game, prop streaks, the record by star level (hit rate and return apart). Rules: [definitions](../_shared/definitions.md), "Trend alignment". `scout.html`'s Predictions tab links to it; its own Star picks box stays empty (the week files carry no picks). See [records](../records/CONTEXT.md).

Game recap: `recap.html` reads `data/recap-<season>.json` (season from `data/index.json`) and `data/predictions-<season>.json` for the calls locked at kickoff. One week at a time (`#<week>`, newest by default): how the market and my model (W2) did, a "Your team" card when the visitor picked a team on the home page (`localStorage` `scout.myTeam`, or `?for=<TEAM>`; nothing otherwise) with its result, record, the moments that helped it, its leaders and breakouts and my model's call, the game of the week (score, why it was thrilling, big moments, leaders and breakouts, my model vs the result), the week's breakout players, every game ranked by thrill score, and every game of the week so far. Each game links to both teams' graded calls (`archive.html#<TEAM>-<week>`), that week's scouting page when its data is on the site, and the Bears one-pager for a Bears game. Rules: [definitions](../_shared/definitions.md), "Game recap".
