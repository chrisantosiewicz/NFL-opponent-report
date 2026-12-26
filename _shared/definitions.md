# Definitions - the rules every model and report follows

The factory for this repo: stable across runs. Change a rule here and in the one SQL file that implements it, in the same commit (`sql/models/01_stg_plays.sql` and `sql/models/10_team_game_tendencies.sql` hold the play filter and buckets).

## Definitions (locked Oct 25, 2026)

| Item | Definition |
|------|-----------|
| Scrimmage plays | Pass or run plays only. Exclude kneels, spikes, and no-play penalties. |
| Win-probability filter | Neutral splits (early downs, 3rd down, red zone) use plays with 5% ≤ `wp` ≤ 95% (`wp` = possession team's pre-snap win probability). |
| Situational splits | 2-minute and trailing by 8+ never use the WP filter. |
| Early downs | 1st and 2nd down |
| 3rd down | Short 1–3, medium 4–6, long 7+ yards to go |
| Red zone | Ball at the opponent's 20 or closer (`yardline_100 <= 20`) |
| 2-minute | Last 2:00 of either half (`half_seconds_remaining <= 120`) |
| Trailing by 8+ | `score_differential <= -8` |
| Window | Splits and ranks use the current season up to the report's week. Earlier seasons supply league baselines only. |
| Last-season ranks | Full-season 2025 league rank shown next to each 2026 rank where applicable, with a caveat when the opponent changed play callers. |
| Leakage | A report for week N uses only games before week N. |
| Complete game | Final score in the schedule and play-by-play loaded. A game with a score but no play-by-play yet is "awaiting": left out of every number, and the live page says so on both teams. The run stops only if a game has waited more than a day (`test_completed_games_have_plays`). |
| "3 things to know" | A metric in the league's top or bottom 10% with at least 30 plays, and at least 5 points (rates) or 0.10 EPA from the league average (added Dec 26, 2026). |
| In-season move | A player who changed teams from the season's first game on (offseason trades excluded). Sources: nflverse trade feed, `config/trades_manual.csv`, and weekly rosters (53-man or reserve list one week, another team's the next). |
| Regular (⚠) | Before the move, with the old team: 50%+ of dropbacks, 15%+ of targets, 30%+ of carries, or 60%+ of offensive or defensive snaps. |

## Betting lines and predictions (added Nov 11, 2026)

Implemented in `sql/models/07_stg_market_lines.sql`, `32_elo_ratings.sql`, `33_game_predictions.sql`, `34_betting_trends.sql` and `38_w2_predictions.sql`.

| Item | Definition |
|------|-----------|
| Lines | nflverse schedules (`spread_line`, `total_line`, moneylines). No sportsbook API, no scraping. Finished games carry the feed's last (closing) numbers. |
| Spread sign | nflverse `spread_line` is positive when the home team is favored. It is turned once into `home_line` (betting notation, favorite negative); nothing else reads `spread_line`. |
| Market win % | Each moneyline's implied chance, divided by their sum (bookmaker's margin removed). |
| Model | Elo v1 (cloud): Chris's Elo rebuilt in SQL. 1500 start in 2017, one-third regression each season, K 20, home field +32 (0 neutral), +25 off a bye (13+ days rest). His rest adjustment is not in yet; unlike his repo, ratings include 2025. |
| Win % | Predicted home margin = 0.0422 x adjusted Elo gap; final margin normal around it (sd 13.22) rounded to whole points; a tie counts half. |
| Shown | Win % only, labeled "model estimate", next to the market's. No cover %, over % or edge: his 2019-2024 backtest found no signal there (49.1% ATS, 49.9% totals). |
| Lock | A game's win % is locked in `site/data/predictions-<season>.json` the first time a run sees it in the report week before game day, and never rewritten. Grades (right/wrong, log loss vs the market) use the final score; ties are not graded. |
| W2 (added Nov 19, 2026) | Chris's newest model from his betting repo: M6 ridge plus game-day rain and wind, trained 2017-2024 (2025 held out), live weather inputs are forecasts. Not rebuilt here: the laptop runs it and commits `config/w2_predictions.csv` (newest run per game) via `_tools/w2_to_csv.py`; `sql/models/38_w2_predictions.sql` reads it. |
| W2 shown | Win % (labeled "model estimate", above Elo's), plus its predicted margin as a line (rounded to the half point) and its predicted total. Its cover and over chances are not copied or shown, and no edge is claimed. |
| W2 lock | W2's last run before kickoff is the one kept and graded (changed Nov 19, 2026; Elo still keeps its first). Until a game kicks off, each run copies W2's newest number into the game's `w2_*` fields in `predictions-<season>.json`; after kickoff they are never rewritten. `w2_locked_at` is when the kept number first appeared. |
| W2 refresh | The laptop runs `_tools/w2_refresh.ps1` (Task Scheduler: Tue 8:00, Thu 9:30, Sat 9:30, Sun 7:00, Mon 9:30 AM CT): 2026-only data refresh (schedule, live play-by-play; never 2025, no Odds API), `betting predict build-features`, then W2 for the current week (predict only, no refit), copied into `config/w2_predictions.csv` and pushed to `main`. That push starts an update run. Weeks turn over on Tuesdays. |
| Trends | ATS, straight-up and over/under records against each game's closing line, over the same windows as the tendencies (games before the week; season and last 4). A push is its own column. Fewer than 4 games is marked small. |

## Injuries and game-day weather (added Nov 11, 2026)

Implemented in `sql/models/08_stg_injuries.sql`, `35_injury_report.sql` and `36_game_weather.sql`.

| Item | Definition |
|------|-----------|
| Injury report | nflverse `load_injuries()`: the latest version of each week's official report. A game's report is the week's own once the team files one; before that (e.g. the Tuesday run) the team's latest earlier report, labeled as such. |
| Listed | A game status (Out, Doubtful, Questionable) or a practice day that was not full (DNP, Limited). Full practice with no status = healthy, not listed. |
| Starter | Averaged 50%+ of offensive or defensive snaps in the games he played among the team's last 4 completed games before this one. |
| Injury flag | Count of listed starters: Out or Doubtful = "out", Questionable = "questionable". Shown on each team in the matchup bar. |
| New | On this report but not on the team's previous week's report. |
| Forecast | Open-Meteo hourly forecast at the stadium (`config/stadiums.csv`), averaged temperature and highest wind, gust and precipitation chance over the kickoff hour and the two after. Fetched for games in the next 7 days on every run. |
| Forecast lock | Each game's kickoff-window hours from the last fetch before kickoff are kept in `site/data/weather-locked.csv` (`lock_weather()` in `R/pipeline.R`). Once a game kicks off, or when a fetch fails, the page shows the kept forecast instead of going blank. |
| Game freeze | Once a game kicks off, its two teams' rows on the week page (scouting numbers, notes, lines, injuries, trends) stay as the last run before kickoff wrote them (`freeze_started_games()` in `R/pipeline.R`), and its one-pagers are not re-rendered (`render_report()`; a manual `--opponent` run still re-renders). Predictions lock separately; weather through the forecast lock. |
| Report-card lock | Each call the archive grades (what "We said" and every pregame number its grade uses: ranks, league averages, the picked area or lane, the named player, our offense's usual) is kept in `site/data/report-card-locks-<season>.json` (`export_report_card_locks()` in `R/pipeline.R`, added Nov 25, 2026). Every run, update runs included, rewrites the rows of games that haven't kicked off; once a game kicks off its rows are never rewritten, so the archive grades the last run before kickoff, not data nflverse revised later. Games graded before the lock existed (2026 weeks 1-11) are recomputed each run. |
| Indoor | Schedule roof `dome` or `closed`, or a fixed-roof stadium when the schedule leaves it blank: weather neutral, no flags. A retractable roof the schedule hasn't set is treated as outdoor, with a note. |
| Weather flags | Windy = 15+ mph sustained; cold = 32F or colder; wet = 50%+ precipitation chance. |
| Weather context | Completed outdoor games since 2017 with the schedule's recorded kickoff temperature and wind: share that went under the closing total, for windy, cold, rain and snow games. Rain/snow = the gamebook's kickoff sky description names it (not "chance of rain"); 2017-2023 from `reference/gamebook_weather_2017_2023.csv`, later seasons from play-by-play. The page shows rain or snow history when the forecast is wet (snow at 34F or below). Context next to the total, not a model input. |

## Attack plan and player trends (added Nov 15, 2026)

Implemented in `sql/models/22_player_trends.sql`, `09_stg_charting.sql` and `37_coverage_matchup.sql`; the attack plan on `site/scout.html` also reads `24_defense_vs_position`, `25_team_yards` and `26_play_direction`.

| Item | Definition |
|------|-----------|
| Attack plan | One offense next to the defense it plays this week: run side and lane, pass area, and position targeted, season to date, neutral downs (5-95% win probability) for direction. Sides are from the offense's view on both. |
| Soft spot / tough | The defense ranks in the worst quarter of the league there (1-8 of 32 in EPA allowed) / the best quarter (25-32). |
| Player picks | Per team: the QB with the most passing yards, the 2 backs with the most carries, the 4 WR/TE with the most targets, season to date. |
| Player stats | From play-by-play: receiving = targets, catches, yards on catches; rushing = every carry with a rusher listed, scrambles included; passing = completions and yards on them. Per-game = over the games the player had a stat. Can differ slightly from official box scores. |
| Prop trends | Averages and last 4 game logs next to what the opponent allows. No prop lines; not a pick. |
| Blitz | FTN charting: 1+ blitzer on a dropback. Blitz rate = blitzes / charted dropbacks; ranks need 30+ charted dropbacks. |
| Heavy box | FTN charting: 8+ defenders in the box at the snap on a designed run. |
| Man / zone | nflverse participation (FTN), last season only: it is published after the postseason, so the current season has none. Shown labeled with its season. |

## Grading the attack calls (added Nov 24, 2026)

Implemented in `sql/models/23_defense_splits.sql` (adjusted columns) and `sql/models/31_report_card.sql`; the notes' early-down soft spot (`30_draft_notes.sql`) uses the same pick.

| Item | Definition |
|------|-----------|
| Opponent-adjusted defense | Season to date, per situation and play type: EPA per play allowed above what the offenses faced usually gain, after crediting those offenses for the defenses they faced (three rounds of offense/defense adjustment). `epa_vs_expected`, `rank_allowed_adj` (1 = softest). |
| Early-down soft / stout | Called only with strong evidence: top 5 / bottom 5 of 32 in `rank_allowed_adj`. Backtest, weeks 3-11 of 2026: top/bottom 10 on raw EPA hit 53%, top/bottom 5 adjusted 60%. Not called in weeks 2-4 (1-3 games of data): weeks 3-4 were a coin flip in 2025 (48%) and 2026 (52%); from week 5 on, 58% in 2025 and 66% in 2026 at the 1.5 line. |
| Soft WR coverage (call 12) | Changed Nov 30, 2026. Called only for wide receivers, only for the 5 softest defenses with 50+ WR targets, from week 5 on. Softness = `adj_epa_per_target` in `24_defense_vs_position`: EPA per target allowed minus what those receivers usually get against other defenses (blended with 30 targets of league average), every play capped at ±3 EPA, then blended with 50 targets of zero. Split-half reliability, 2024-26: WR 0.21 raw, 0.26 receiver-adjusted, 0.30 adjusted and capped. TE and RB coverage are 0.02-0.04 however they're measured, so they're no longer called or named in the notes (before: every defense's worst position on raw EPA, 93-103 in 2026 through week 12). |
| Early-down identity grading | Graded on early downs within two scores (16 points; was one score, 7 points, until Nov 30, 2026), 10+ plays. |
| Net points | For a call graded on EPA (early-down soft/stout, soft WR coverage, red-zone throws): our EPA in that part of the game minus what our offense usually gets on the same number of plays. "Usually" = our season to date before the game in that situation, blended with 30 plays of league average. |
| No real impact | Net points within 1.5 either way. Shown, but counted neither right nor wrong. One big play can still decide a call. Chosen over 2 because calls landing between 1.5 and 2 were right as often as the rest (2025: 13 of 23, 57%), so a wider line only discards graded calls. Reassess after the 2026 season. |
| Fumbles after the catch (added Nov 27, 2026) | Every graded call uses `epa_before_fumble` (nflverse `qb_epa`): a completed pass that ends in a lost fumble counts at its value up to the moment the ball came out. An open receiver is still a coverage loss for the defense; the fumble is a separate event the call never claimed to predict. Interceptions, sacks and fumbles on runs or by the passer count in full. Differs from EPA on 177 plays in 2024-2026 (60 in 2026 through week 12). Regraded 78 of 10,115 calls; decisive hit rate rose 0.4-0.5 points a season (2026: 63.1% to 63.5%). Grading only: the pregame calls and the locked "usual" baseline keep plain EPA. |
| Third-down distance (dropped) | No longer a graded call. How often a team faces 3rd & 7+ follows from its early downs that game, not a habit: team share correlated about 0 between halves of 2025 and 2026, and the call was right 54% in 2026 (calls 10+ points off the league: 36-36). Tested as replacements and not adopted: 3rd & 7+ conversion rate (split-half correlation about 0, calls about 50% once a game was a conversion off the league), and the 3rd & 7+ top target (when he differed from the overall top target, the overall top target got the most 3rd & 7+ looks more often, 38-40% vs 24-25%). |
| 3rd & 7+ in the staff notes | Context only, shown when far from average: their share of third downs at 7+ to go when 8+ points off the league (about the top and bottom 7 teams), their 3rd & 7+ EPA per play and the defense's 3rd & 7+ EPA per dropback allowed when top or bottom 5. Split-half correlation was 0.05-0.19 for these, against 0.34-0.38 for the 3rd & 1-3 pass rate and 0.37-0.50 for early-down EPA. |

## Big moments on the report card (added Dec 4, 2026)

Implemented in `sql/models/44_big_moments.sql`, with the plays each call was graded on in `report_card_plays` (`sql/models/31_report_card.sql`). Shown under each report card in `site/archive.html`. Research: project files `research/clutch-wpa/`.

| Item | Definition |
|------|-----------|
| Swing | nflverse `vegas_wpa`: the change in the offense's chance to win on the play, from the win-probability model that uses the betting line. Shown as percentage points for the team the card was scouted for ("we"). |
| Big moment | Each offense's 3 plays with the biggest swing in the game, counting only swings that round to 5+ points, i.e. 4.5 and up (changed Dec 4, 2026, so close calls make it; weeks 1-12 of 2026: the biggest swing per offense was 5+ points 91% of the time, the 3rd-biggest 70%). A blowout may show fewer or none. Plays without a win probability are left out. |
| Best moment (per call) | Among the plays a call was graded on (`report_card_plays`), the one that raised our chance to win the most, when 4.5+ points; shown under the call even if bigger plays fill the strip (added Dec 4, 2026, so close calls like Carlson's +4.8 catch in week 12 show). |
| Never graded | EPA decides every verdict. A call is about what happens over the whole game, not when its plays happened (Dec 4, 2026). Each moment names the calls whose graded plays include it, or "no call". |

## Game recap (added Dec 22, 2026)

Implemented in `sql/models/45_game_recap.sql`; shown on `site/recap.html`. Never graded: it describes games already played.

| Item | Definition |
|------|-----------|
| Thrill score | 0-100, kept within that range: fireworks (3 per touchdown of any kind, 1.25 per 20+ yard scrimmage play and 1.5 more at 50+, 1.5 per takeaway, 3 more per defensive or return touchdown, up to 45), clutch (12.5 per go-ahead or tying score in the last 5 minutes of the 4th quarter or in overtime, up to 20), comeback (1.25 per point of the winner's biggest pre-snap deficit, up to 20; a tie counts the biggest deficit either side erased), seesaw (3 per lead change, up to 10), star turns (5 per breakout game in it, up to 15), overtime (5), minus dead air (2 per punt past 6, both teams, up to 20). It rewards action, not just a close score (changed Dec 22, 2026, from a closeness-and-win-probability score that picked the 13-13 Ravens-Steelers tie with 18 punts in week 15; Bears-Bills, 909 yards and 8 touchdowns, now wins that week). Used only to rank games: the page shows the reasons (chips), not the number. 2026 weeks 1-15: median 35, 90th percentile 70. |
| Game of the week | The week's highest thrill score (ties: earlier `game_id`). |
| Big moments (recap) | Each game's 4 plays with the biggest `vegas_wpa` swing, 4.5+ points, from scrimmage plays and field goals, credited to the team whose chance went up; each team's 3 biggest that helped it are kept too, for "Your team". Unlike the report card's big moments (above), they belong to the game, not to one side. |
| Lead change | The leader flips, counted on every play's pre-snap score and the final; a tie in between doesn't reset it. |
| Leaders | Each team's top passer, rusher and receiver by yards in each game (play-by-play counts, as in `player_trends`); a game's leader is the bigger of the two. |
| Breakout | 100+ scrimmage yards with at least 50 over the player's per-game average since the start of last season and more than any game he had in that time; or the same for passing at 300+ and 75 over. A player with no earlier game qualifies on the yards alone. The week's breakouts are ranked by yards over the usual (passing x 0.4). 2026 weeks 1-15: 2 to 10 scrimmage and 0 to 3 passing breakouts a week. |
| My model vs the result | The page shows only W2, labeled "My model" (Chris, Dec 22, 2026): it picks the side it gives over 50%; the market's pick is the spread favorite. From Week 10 of 2026 it is W2's call locked at kickoff (`predictions-<season>.json`); earlier weeks use `w2_predictions`, the backfill marked. A tie counts as neither right nor wrong. Elo stays in `game_recap` but is not exported. |

## Pick stars (added Nov 24, 2026)

Stars blend the edge against the price with the chance the pick hits (changed Nov 29, 2026; before that, Nov 25-29, they rated only the hit chance, and before Nov 25 only the edge against the line). Implemented in `sql/models/39_pick_stars.sql` (W2's moneyline and total) and `40_prop_stars.sql` (player props, from `config/prop_lines.csv`); props are unrated leans for now.

| Item | Definition |
|------|-----------|
| Backtest (Nov 24, 2026) | W2's out-of-fold walk-forward predictions for 2019-2024 (betting repo `data/oof/weather_candidate_W2_*.parquet`, 1,557 regular-season games; 2018 warm-up and 2025 holdout not used) against closing lines and final scores. Spreads: W2's side covered 48.6-51.3% at every gap size (under 1.5 to 5+ points, also after stretching W2's margins to the market's spread), and its own cover chance didn't sort winners. Totals: 6+ points off the line went 94-68 (58.0%; 47% in 2019, 55-62% in 2020-2024); under 6 points 48-56%, no trend. 15+ mph wind: unders 54.3% (117 games). This repo's 2024-2026 games: Elo 3.5+ points off the line covered 46.7%; ATS trends, over/under trends and the yards matchup showed no steady edge; a picked side with its starting QB out covered 40.4% (52 games). |
| Blend (Nov 29, 2026) | Edge = hit chance - the break-even chance of the price, vig included (moneyline: the picked team's moneyline; total: the schedule's over/under odds, -110 when missing). No positive edge = 1 star, whatever the hit chance. Otherwise points: edge under 2 points = 1, 2-5 = 2, 5+ = 3; hit chance 65%+ = +1, 80%+ = +2; total weather support and risk as below. Stars = 1 + points, 1 to 5. A starting QB out for either team = 1 star (W2 does not price QB injuries; 2019-2026, W2's moneyline side 5+ points off the market with a new starting QB on either team won 26%, ROI -23%). So is a QB change from the news: the laptop's news check (`config/qb_starters.csv`) names a confirmed or expected starter whose last name differs from the team's main passer (most dropbacks) in its last game; an unclear check is shown, not scored. News check (Nov 29, 2026; project files `research/qb-status/news_check.md`): in 30 sampled games where the depth chart and injury report named the wrong starter, the news named the right one before kickoff in all 30, 1+ days early in 25, 3+ days in 16. Backtest (project files `research/star-blend/`, 2020-2024 walk-forward and 2026 weeks 1-11): the Nov 25 hit-chance stars won at their stated rates but returned about -3% at every star level; with W2's own edge, moneyline picks of 3+ stars returned -11% (861 bets, no winning season), and moneyline edge from W2 shrank to nothing or below once fitted walk-forward (W2's weight was negative in 5 of 6 fits). Totals 6+ points off: +11% in 2020-2024 (153 bets), -23% in 2026 (20). So most picks are 1 star. Until Dec 4, 2026 the stars were kept off the site and graded in `records/` only; since then they are on the Betting trends page (`site/bets.html`) with their record by star level, hit rate and return shown apart. |
| Moneyline | The team the average of W2's win chance and the market's (moneylines, bookmaker's margin removed) says wins. Hit chance = that average (it held its bands: 2020-2026, picks at 60-67% won 71%, 67-75% 74%, 75-83% 82%). Stars by the blend above: a heavy favorite with no edge over its price is 1 star. Reasons: the hit chance with W2's and the market's, the edge and the chance the price needs, both teams' offense and defense ranks, and a starting QB out on either side. Spreads are not picked: W2's side covered 48.6-51.3% at every gap in the backtest. |
| Total | Over or under from W2's total vs the line. Hit chance from the 2019-2024 rate for the gap band: 51% under 6 points off, 57% at 6-9, 62% at 9+ (12-5, shrunk toward 50%). At -110 (needs 52.4%) only 6+ points off has an edge: 6-9 = 3 stars, 9+ = 4. Weather (outdoor roof only; retractable gets none): wind or rain backing an under +1; an upcoming outdoor game with no forecast yet, or an over in wind or rain, -1 (at most -1). Games already played have no saved forecast, so they take no forecast penalty. |
| Matchup ranks | Each team's offense and defense rank in EPA per play (runs and passes, regular season) this season before the game; defense 1 = allows the least. Shown as reasons, not scored: in 2024-2026, a points-for and points-against matchup total went 49% when furthest from the line. |
| Prop | Over or under from the player's projection (half season average, half last-4 average, per game played) vs the line; only players in `player_trends`. Points: gap as a share of the line (under 5% = 0, 5-10% = 1, 10-15% = 2, 15-25% = 3, 25%+ = 4); season and last-4 both on the pick's side (+1) or split (-1); support at most 2 (the defense in the top/bottom quarter for yards allowed to that stat; W2's game script: total 47+ / 41 or less for passing and receiving, his team winning / losing by 3+ for rushing; wind or rain for a passing or receiving under); risk at least -2 (out or doubtful -2, questionable -1, fewer than 4 games -1, a passing or receiving over in wind or rain -1). Unrated (no stars): there is no prop model and no prop-line history to test these points, so they only order the leans. Once enough pulled lines are graded, stars can follow (planned cutoffs: 1 point or fewer = 1, 2 = 2, 3-4 = 3, 5-6 = 4, 7+ = 5). |
| Lock and grade | Moneyline and total picks ride with W2's call in `predictions-<season>.json` (`w2_ml_*` with the price and hit chance, `w2_total_*`): the last run before kickoff is kept and graded W/L/P (a moneyline pick wins if the team wins; a tie is a push). The page shows the record by star level for each. Props are not graded yet. |
| Backfill | Finished games with W2 numbers but no star pick locked before kickoff (week 11, from W2's live runs; weeks 1-10 from W2 run after the fact on the laptop, as of each week with observed kickoff weather, `config/w2_backfill.csv` via `_tools/w2_to_csv.py --backfill`) are scored by the same rules and graded against closing lines, in the `backfill` list of `predictions-<season>.json`. Shown as a separate record: a check on the method, not picks anyone could have made. Backfill rows never appear as live W2 numbers or locks. |
| Prop lines | The Odds API, pulled on the laptop by `_tools/props_to_csv.py` with the betting repo's key, client and credit ledger (the key stays on the laptop); only the median line across books is kept, never prices. Pulled by `_tools/w2_refresh.ps1` on Thursday morning (Thursday and Friday games) and Saturday morning (the rest of the week), about 60 credits a week. Four markets: receptions, receiving, rushing and passing yards. TD scorers, attempts, completions, interceptions, longest plays, kicking and defense are not pulled: the site has no projection for them. |

## Edge alerts (added Dec 2, 2026)

Early-week lines that look set badly against W2, flagged so they can be bet before the market corrects, then followed to kickoff to see whether the market came to W2 (closing line value, CLV). Implemented in `sql/models/41_edge_alerts.sql`; lines from `config/line_snapshots.csv`. Kept off the site: written to `records/edge-alerts-<season>.json` and sent as the "Edge alerts" GitHub issue.

| Item | Definition |
|------|-----------|
| Line snapshots | The Odds API, one call for every game (spreads, totals, moneylines; 3 credits), taken on the laptop by `_tools/lines_to_csv.py` at the end of every W2 run (Tue 8:00, Thu 9:30, Sat 9:30, Sun 7:00, Mon 9:30 Central) with the betting repo's key, budget and odds store. Kept per game: the median line across the sportsbooks (exchanges left out), Pinnacle's line, and the best line at DraftKings or FanDuel for each side (the books Chris can bet) with its price. Each row copies W2's numbers as they stood at that run. |
| Early line | The game's first snapshot carrying W2 numbers: normally Tuesday 8 AM, the week's first W2 run (W2 needs Sunday's play-by-play, so nothing earlier has a W2 number). Lines open Sunday night, so this is the line about 36 hours in, not the opener. The alert is judged here and never rewritten. |
| Pick | Total: over when W2's total is above the median total, else under. Spread: the side W2's margin says covers the median spread. Priced at the best DraftKings/FanDuel line for that side (the median and -110 when neither has one). Moneylines get no alert: W2's moneyline edge shrank to nothing walk-forward ("Pick stars"). |
| Edge and tier | Edge = points between W2 and the picked line, on the pick's side. Totals: 9+ strong, 6-9 alert, 4-6 watch. Spreads: 3+ watch only. Backtest (Dec 2, 2026; project files `research/edge-alert/`): W2's 2019-2024 walk-forward predictions against opening and closing lines from aussportsbetting.com (1,659 games). Totals 6+ off the opening line won 102-57 (64%, ROI about +22% at -110), 58-72% in every season, and the line moved toward W2 by the close 65% of the time (average +1.2 points); 4-6 off won 55.6% (259, ROI +6%); under 4, 49-50%. The same picks against the closing line won about 55%: most of W2's total edge is in the early number. Spreads: 50-55% at every gap against the open, no steady edge, so watch only. Hit chance shown: totals 4-6 = 55%, 6-9 = 60%, 9+ = 65% (shrunk toward 50%), spreads 50%. The file's open is the first line (usually Sunday night), earlier than the Tuesday snapshot, so the live CLV record measures how much is left by Tuesday. |
| Now | The newest snapshot before kickoff: the best line for the pick now and the edge left at it. |
| CLV | Points the line moved in the pick's favor from the early best line to the close (over 44, close 46 = +2). Close = nflverse's last line once the game is final, else the newest snapshot. Positive CLV means the early number beat the market's final word, the sign of a real early edge even before results. |
| Grade | W/L/P at the early best line once final. The record (by market and tier: alerts, beat/lost the close, average CLV, W-L-P) is in the records file and the issue. |
| QB caution | Shown when the stars flag a QB out or a news change for the game and that W2 run is not QB-adjusted (its fit id does not end in `+qb`). |
| Delivery | `write_edge_alerts()` writes the open alerts (games not yet started) to `data/edge-alerts.md`; the workflow keeps one open "Edge alerts" issue with that list, opens it at the first alert or strong alert, comments (so GitHub emails Chris) only when a new one appears, and closes it when no game still to play has one. Watch rows ride along but never open the issue or trigger a comment. |

## Trend alignment (added Dec 4, 2026)

The Betting trends page (`site/bets.html`) shows, next to each pick's stars, how many of six fixed trends point the same way. Trends are shown, not scored: the stars do not use them. Implemented in `sql/models/42_pick_trends.sql` (W2's picks) and `43_prop_streaks.sql` (prop lines); each trend is `agree`, `against` or `none`.

| Item | Definition |
|------|-----------|
| Moneyline trends | 1 W2's win chance for the pick over 50%. 2 The market's (no-vig) over 50%. 3 The pick's offense rank (EPA per play this season before the game, 1 = best) better than the opponent's defense rank (worse = against, equal = none). 4 The pick's defense rank vs the opponent's offense rank, the same way. 5 Last-4 wins, pick vs opponent (equal = none). 6 Quarterback: the opponent's starter out or changed in the news = agree; the pick's = against; unclear or set = none. |
| Total trends | 1 W2's total vs the line (always agrees: the pick is W2's side). 2 Gap 6+ points = agree (the backtested edge), else none. 3 Both teams' season over rate averaged: 55%+ favors the over, 45% or less the under. 4 The same over the last 4 games. 5 The two offense ranks averaged: 12 or better favors the over, 21 or worse the under. 6 Wind or rain at an outdoor stadium favors the under; indoors, retractable or calm = none. |
| Prop streak | Games in a row, newest first, on the same side of this week's line (a game exactly on the line ends it), from the player's game log this season (play-by-play, as in `player_trends`). The page lists streaks of 3+. By chance alone about 1 line in 4 shows a 3-game streak one way, so the page says a streak alone is not a pick. |
| Prop trends | 1 Streak 3+ = agree. 2 Last 10 games: 60%+ on the streak's side agrees, 40% or less against. 3 The prop projection (`40_prop_stars.sql`) on the same side. 4 Opponent in the quarter of the league allowing the most of the stat favors the over, the quarter allowing the least the under. 5 W2's game: total 47+ (41 or less) for passing and receiving; the player's team winning by 3+ (losing by 3+) for rushing. 6 Out, doubtful or questionable this week = against. |
| High-profit edges | The page's section for spots where a backtest found a return, not just a hit rate: today only W2's total 6+ points off the line (2020-2024 walk-forward, 153 bets, +11% at -110; 2025 holdout, a season W2's fit never saw, 15-6 against the closing line, regular season, from the betting repo's `data/oof/holdout_2025_*.parquet`, project files `research/edge-alert/holdout_2025_totals.md`). A pick type joins only after a backtest and a graded season show the same. |
| Price check | Shown beside the stars: Value = hit chance 2+ points above the price's break-even, Fair = within 2, Pricey = 2+ below. "A loss costs N wins" = wins at this price that make up one loss at the same stake. |
| Last week | Added Dec 9, 2026: at the top of the page, the previous week's graded picks from `predictions-<season>.json` (locked before kickoff): the high-profit edges, 3+ star picks and every pick (W-L and return per unit, totals at -110), and each 3+ star or edge pick with Won/Lost. Viewing a past week, every pick card and slate row shows Won/Lost/Push. |
| Record | By star level, from `predictions-<season>.json`: hit rate and return per unit, shown apart. Totals without a saved price are graded at -110. Weeks 1-10 of 2026 (W2 run after the fact) can be hidden with "Live picks only". |

## Trades during the season

nflverse's trade feed can lag by months (on Oct 30, 2026 its newest trade was from April), so the check has two other sources:

1. **`config/trades_manual.csv`**: add a row per player when a trade happens (date, from, to, name, position; PFR id optional). Picks go in `notes`. Once nflverse publishes the trade, the manual row is ignored automatically.
2. **Weekly rosters**: a player who shows up on a new team's roster is caught even if nobody typed the trade in. Every run (Tuesday report and the Thu/Sat/Sun/Mon updates) lists these for all 32 teams, first seen in the last 14 days, in the "Trades to confirm" GitHub issue and on the run's summary page. That is your cue to add it to the CSV (or ignore it if it was a waiver claim). Rosters catch a move only once the new team's weekly roster has him, and skip a player marked cut by the old team, so a deadline trade is best typed in from the NFL.com tracker the day it happens.

**No trades after the deadline** (`config/trade_deadlines.csv`). A team switch in the weekly rosters after the deadline is a waiver claim, cut or free-agent signing: it is labeled "waivers/FA", never a trade, and never goes on the "Trades to confirm" list. A row in `trades_manual.csv` dated after the deadline stops the run (`test_no_trades_after_deadline`).

Every run prints each move involving the Bears or the opponent, and a GitHub Actions warning when one of the opponent's regulars moved. The report shows the same moves in a "Roster changes" box above "3 things to know" and says how many of the opponent's games came before the move.
