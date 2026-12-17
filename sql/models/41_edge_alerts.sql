-- edge_alerts: early-week lines that look set badly against W2, and what the
-- market did with them by kickoff. One row per game per market ('spread',
-- 'total') for every game with a line snapshot that carried W2's numbers
-- (config/line_snapshots.csv, written on the laptop by _tools/lines_to_csv.py on
-- every W2 run; W2's numbers are copied into each snapshot as they stood then).
-- Rules and the tests behind them: _shared/definitions.md, "Edge alerts".
--
-- early     the game's first snapshot with W2 numbers (normally Tuesday 8 AM
--           Central, the week's first W2 run). The alert is judged here, and
--           never changes once a later snapshot exists.
-- latest    the newest snapshot before kickoff: is the edge still there?
-- close     nflverse's closing line once the game is final, else latest.
--
-- pick      total: over or under from W2's total vs the consensus total;
--           spread: the side W2's margin says covers the consensus spread.
-- pick_line the best line for that side at DraftKings or FanDuel in the early
--           snapshot (books Chris can bet), with its price; the consensus line
--           and -110 when neither book had one.
-- edge_pts  points between W2 and pick_line, on the pick's side.
-- tier      total: 9+ 'strong', 6-9 'alert', 4-6 'watch' (2019-2024 W2 totals
--           6+ off the OPENING line won 102-57, 64%, every season 58-72%,
--           and the line moved toward W2 by the close 65% of the time).
--           spread: 3+ 'watch' only (W2's side won about 50% at every gap
--           against opening and closing lines: no bet).
--           NULL = no alert.
-- clv_pts   points the line moved in the pick's favor from pick_line to the
--           close (over 44 -> close 46 = +2). Positive = the market came to W2:
--           the early number beat the close.
-- result    W/L/P at pick_line once final.

CREATE OR REPLACE TABLE edge_alerts AS
WITH snaps AS (
    SELECT l.*,
           strptime(l.fetched_at, '%Y-%m-%d %H:%M UTC')    AS ts,
           strptime(l.commence_time, '%Y-%m-%d %H:%M UTC') AS kick
    FROM raw_line_snapshots l
),
live AS (
    SELECT * FROM snaps WHERE ts < kick
),
early AS (
    SELECT * FROM live
    WHERE w2_home_margin IS NOT NULL AND w2_total IS NOT NULL
    QUALIFY row_number() OVER (PARTITION BY game_id ORDER BY ts) = 1
),
latest AS (
    SELECT * FROM live
    QUALIFY row_number() OVER (PARTITION BY game_id ORDER BY ts DESC) = 1
),
n_snaps AS (
    SELECT game_id, count(*) AS snapshots FROM live GROUP BY ALL
),

-- One row per market from the early snapshot.
picks AS (
    SELECT e.season, e.week, e.game_id, e.ts AS early_at, e.kick AS kickoff,
           'total' AS market,
           CASE WHEN e.w2_total >= e.total THEN 'over' ELSE 'under' END AS pick,
           e.total AS early_consensus,
           CASE WHEN e.w2_total >= e.total THEN COALESCE(e.best_over, e.total) ELSE COALESCE(e.best_under, e.total) END AS pick_line,
           CASE WHEN e.w2_total >= e.total THEN COALESCE(e.best_over_price, -110) ELSE COALESCE(e.best_under_price, -110) END AS price,
           CASE WHEN e.w2_total >= e.total THEN e.best_over_book ELSE e.best_under_book END AS book,
           e.w2_total AS w2_number, e.w2_home_margin, e.w2_total, e.w2_fit_run_id, e.w2_run_at
    FROM early e WHERE e.total IS NOT NULL
    UNION ALL
    SELECT e.season, e.week, e.game_id, e.ts, e.kick,
           'spread',
           CASE WHEN e.w2_home_margin + e.home_spread >= 0 THEN 'home' ELSE 'away' END,
           e.home_spread,
           CASE WHEN e.w2_home_margin + e.home_spread >= 0 THEN COALESCE(e.best_home_spread, e.home_spread)
                ELSE COALESCE(e.best_away_spread, -e.home_spread) END,
           CASE WHEN e.w2_home_margin + e.home_spread >= 0 THEN COALESCE(e.best_home_price, -110)
                ELSE COALESCE(e.best_away_price, -110) END,
           CASE WHEN e.w2_home_margin + e.home_spread >= 0 THEN e.best_home_book ELSE e.best_away_book END,
           e.w2_home_margin, e.w2_home_margin, e.w2_total, e.w2_fit_run_id, e.w2_run_at
    FROM early e WHERE e.home_spread IS NOT NULL
),

edged AS (
    SELECT p.*,
        -- Points W2 gives the pick at its line. Spread lines are the picked side's
        -- (home -3 / away +3); W2's margin is the home side's.
        -- Rounded to 0.1 here, as the page shows it, so the tier and hit chance go by the
        -- shown number (W2 -1.48 vs +1.5 is 2.98: shown "3.0 pts", so a spread watch).
        round(CASE WHEN market = 'total' AND pick = 'over'  THEN w2_total - pick_line
                   WHEN market = 'total'                    THEN pick_line - w2_total
                   WHEN pick = 'home'                       THEN w2_home_margin + pick_line
                   ELSE -w2_home_margin + pick_line END, 1) AS edge_pts,
        CASE WHEN price < 0 THEN -price / (100.0 - price) ELSE 100.0 / (price + 100.0) END AS break_even
    FROM picks p
),

tiered AS (
    SELECT *,
        CASE WHEN market = 'total' THEN CASE WHEN edge_pts >= 9 THEN 'strong' WHEN edge_pts >= 6 THEN 'alert'
                                             WHEN edge_pts >= 4 THEN 'watch' END
             ELSE CASE WHEN edge_pts >= 3 THEN 'watch' END END AS tier,
        -- Hit chance at the early line, from the opening-line backtest (definitions, "Edge
        -- alerts"; 2019-2024 W2 walk-forward vs opening lines), shrunk toward 50%: totals
        -- 4-6 off won 55.6%, 6-9 62.1%, 9+ 78.9% (19 bets); spreads ~50% at every gap.
        CASE WHEN market = 'total' THEN CASE WHEN edge_pts < 4 THEN 0.50 WHEN edge_pts < 6 THEN 0.55
                                             WHEN edge_pts < 9 THEN 0.60 ELSE 0.65 END
             ELSE 0.50 END AS hit_chance
    FROM edged
),

-- Where the line went: latest snapshot and (once final) the close.
moved AS (
    SELECT t.*,
        l.ts AS latest_at,
        CASE WHEN t.market = 'total' THEN l.total ELSE l.home_spread END AS latest_consensus,
        CASE WHEN t.market = 'total' AND t.pick = 'over' THEN l.best_over
             WHEN t.market = 'total' THEN l.best_under
             WHEN t.pick = 'home' THEN l.best_home_spread ELSE l.best_away_spread END AS latest_line,
        CASE WHEN t.market = 'total' AND t.pick = 'over' THEN l.best_over_price
             WHEN t.market = 'total' THEN l.best_under_price
             WHEN t.pick = 'home' THEN l.best_home_price ELSE l.best_away_price END AS latest_price,
        m.is_complete,
        -- Close in the pick side's notation: nflverse's last line once final, else the latest consensus.
        CASE WHEN t.market = 'total' THEN CASE WHEN m.is_complete THEN m.total_line ELSE l.total END
             WHEN t.pick = 'home'    THEN CASE WHEN m.is_complete THEN m.home_line ELSE l.home_spread END
             ELSE -CASE WHEN m.is_complete THEN m.home_line ELSE l.home_spread END END AS close_line,
        m.result, m.total_points,
        n.snapshots
    FROM tiered t
    JOIN latest l USING (game_id)
    JOIN n_snaps n USING (game_id)
    LEFT JOIN stg_market_lines m USING (game_id)
),

graded AS (
    SELECT *,
        -- Points the market moved toward the pick: a lower total after an over pick
        -- is against it; a side's spread getting smaller (+3 -> +1) means the market
        -- came to it.
        CASE WHEN market = 'total' AND pick = 'over' THEN close_line - pick_line
             ELSE pick_line - close_line END AS clv_pts,
        -- Edge left at the newest snapshot's best bettable line.
        CASE WHEN latest_line IS NULL THEN NULL
             WHEN market = 'total' AND pick = 'over' THEN w2_total - latest_line
             WHEN market = 'total' THEN latest_line - w2_total
             WHEN pick = 'home' THEN w2_home_margin + latest_line
             ELSE -w2_home_margin + latest_line END AS edge_now_pts,
        CASE WHEN NOT COALESCE(is_complete, FALSE) OR result IS NULL THEN NULL
             WHEN market = 'total' THEN CASE WHEN total_points = pick_line THEN 'P'
                                             WHEN (total_points > pick_line) = (pick = 'over') THEN 'W' ELSE 'L' END
             ELSE CASE WHEN (CASE WHEN pick = 'home' THEN result ELSE -result END) + pick_line = 0 THEN 'P'
                       WHEN (CASE WHEN pick = 'home' THEN result ELSE -result END) + pick_line > 0 THEN 'W' ELSE 'L' END
        END AS result_at_pick
    FROM moved
),

qb AS (
    SELECT game_id,
           bool_or(qb_news_change OR len(list_filter(reasons, lambda x: x LIKE '%QB out%')) > 0) AS qb_flag
    FROM pick_stars GROUP BY ALL
)

SELECT
    g.season, g.week, g.game_id, s.home_team, s.away_team, g.kickoff, g.market, g.pick,
    CASE WHEN g.market = 'total' THEN upper(left(g.pick, 1)) || substr(g.pick, 2) || ' ' || CAST(g.pick_line AS VARCHAR)
         ELSE CASE g.pick WHEN 'home' THEN s.home_team ELSE s.away_team END || ' '
              || CASE WHEN g.pick_line > 0 THEN '+' ELSE '' END || CAST(g.pick_line AS VARCHAR) END AS pick_label,
    g.early_at, g.early_consensus, g.pick_line, g.price, g.book,
    round(g.w2_number, 1) AS w2_number, g.w2_fit_run_id, g.w2_run_at,
    COALESCE(g.w2_fit_run_id LIKE '%+qb', FALSE) AS w2_has_qb,
    round(g.edge_pts, 1) AS edge_pts, g.tier, g.hit_chance, round(g.break_even, 3) AS break_even,
    round(g.hit_chance - g.break_even, 3) AS edge_vs_price,
    g.latest_at, g.latest_consensus, g.latest_line, g.latest_price, round(g.edge_now_pts, 1) AS edge_now_pts,
    g.snapshots, COALESCE(g.is_complete, FALSE) AS is_complete, g.close_line,
    round(g.clv_pts, 1) AS clv_pts, g.result_at_pick,
    COALESCE(q.qb_flag AND NOT COALESCE(g.w2_fit_run_id LIKE '%+qb', FALSE), FALSE) AS qb_caution,
    list_filter([
        'W2 ' || CASE WHEN g.market = 'total' THEN 'total ' || CAST(round(g.w2_total, 1) AS VARCHAR)
                      ELSE CASE g.pick WHEN 'home' THEN s.home_team ELSE s.away_team END
                           || CASE WHEN (CASE g.pick WHEN 'home' THEN 1 ELSE -1 END) * g.w2_home_margin >= 0 THEN ' by ' ELSE ' losing by ' END
                           || CAST(abs(round(g.w2_home_margin, 1)) AS VARCHAR) END
              || ' vs ' || CASE WHEN g.market = 'spread' AND g.pick_line > 0 THEN '+' ELSE '' END
              || CAST(g.pick_line AS VARCHAR) || COALESCE(' at ' || g.book, '')
              || ' (' || CAST(round(g.edge_pts, 1) AS VARCHAR) || ' pts)',
        CASE WHEN g.market = 'spread' AND g.tier IS NOT NULL
             THEN 'Spread edges only watched: W2 3+ pts off the opening line covered about 50% (2019-2024)' END,
        CASE WHEN g.edge_now_pts IS NOT NULL AND g.latest_at > g.early_at
             THEN 'Now ' || CAST(g.latest_line AS VARCHAR) || ' (' || CAST(round(g.edge_now_pts, 1) AS VARCHAR) || ' pts left)' END,
        CASE WHEN g.clv_pts IS NOT NULL AND g.latest_at > g.early_at AND g.clv_pts <> 0
             THEN CASE WHEN g.clv_pts > 0 THEN 'Market moved to W2 by ' ELSE 'Market moved away by ' END
                  || CAST(abs(round(g.clv_pts, 1)) AS VARCHAR) || CASE WHEN g.is_complete THEN ' at the close' ELSE ' so far' END END,
        CASE WHEN g.market = 'spread' AND (abs(g.pick_line) < 3) <> (abs(g.close_line) < 3) THEN 'Line crossed 3' END,
        CASE WHEN g.market = 'spread' AND (abs(g.pick_line) < 7) <> (abs(g.close_line) < 7) THEN 'Line crossed 7' END,
        CASE WHEN COALESCE(q.qb_flag, FALSE) AND NOT COALESCE(g.w2_fit_run_id LIKE '%+qb', FALSE)
             THEN 'QB change or QB out that this W2 run does not price' END
    ], lambda x: x IS NOT NULL) AS reasons
FROM graded g
JOIN raw_schedules s USING (game_id)
LEFT JOIN qb q USING (game_id);
