-- pick_stars: W2's moneyline pick and its total pick for every game it has
-- run, for the Predictions tab. Two rows per game: market = 'moneyline' (the
-- team we think wins) and 'total' (over or under). Stars (1-5) blend the edge
-- against the price with the chance the pick hits. Rules and the tests behind
-- them: _shared/definitions.md, "Pick stars" (changed Nov 29, 2026; backtest in
-- the project's research/star-blend/).
--
-- hit_chance  moneyline: the average of W2's win chance and the market's
--             (no-vig). Total: the 2019-2024 rate for W2's gap band (under 6
--             points off 51%, 6-9 57%, 9+ 62%).
-- break_even  the chance the price needs (vig included): moneyline from the
--             picked team's moneyline, total from the over/under odds in the
--             schedule (-110 when missing).
-- edge        hit_chance - break_even.
-- Points (only when edge > 0; otherwise the pick is 1 star):
--   edge_pts   0..3  edge under 2 points = 1, 2-5 = 2, 5+ = 3
--   hit_pts    0..2  hit chance 65%+ = 1, 80%+ = 2
--   support    0..1  total under with 15+ mph wind or rain, outdoor roof only
--   risk      -1..0  total: an upcoming outdoor game with no forecast yet, or an
--                    over in wind or rain (outdoor only)
-- stars = 1 + edge_pts + hit_pts + support + risk, 1 to 5.
-- Gates (always 1 star): no positive edge; a starting QB out for either team
-- (W2 doesn't price QB injuries: 2019-2026, W2's moneyline side 5+ points off
-- the market with a new starting QB on either team won 26%, ROI -23%); the
-- laptop's news check (config/qb_starters.csv) names a confirmed or expected
-- starter whose last name differs from the team's main passer (most dropbacks)
-- in its last game. An 'unclear' check is shown, not scored.
-- A retractable roof gets no weather points (the schedule often leaves the
-- roof unset; game_weather calls that 'retractable').
--
-- Matchup reasons (shown, not scored): each team's offense and defense rank
-- in EPA per play this season before the game (defense 1 = allows the least).
-- is_backfill: W2 was run after the fact (config/w2_backfill.csv); such rows
-- feed only the backfilled record in predictions-<season>.json.

CREATE OR REPLACE TABLE pick_stars AS
WITH g AS (
    SELECT p.season, p.week, p.gameday, p.game_id, p.home_team, p.away_team,
           p.total_line, p.home_moneyline, p.away_moneyline, p.market_home_win,
           w.w2_home_win, w.w2_total - p.total_line AS total_gap,
           w.w2_home_margin, w.w2_total, w.is_backfill, COALESCE(p.is_complete, FALSE) AS is_complete,
           COALESCE(TRY_CAST(s.over_odds AS DOUBLE), -110) AS over_odds,
           COALESCE(TRY_CAST(s.under_odds AS DOUBLE), -110) AS under_odds
    FROM game_predictions p
    JOIN w2_predictions w USING (game_id)
    LEFT JOIN raw_schedules s USING (game_id)
    WHERE p.total_line IS NOT NULL AND p.market_home_win IS NOT NULL
),

-- Season-to-date EPA per play before each week, offense and defense, ranked.
team_epa AS (
    SELECT w.season, w.week, t.team,
           sum(CASE WHEN t.side = 'off' THEN t.epa END) / nullif(sum(CASE WHEN t.side = 'off' THEN t.n END), 0) AS off_epa,
           sum(CASE WHEN t.side = 'def' THEN t.epa END) / nullif(sum(CASE WHEN t.side = 'def' THEN t.n END), 0) AS def_epa
    FROM (SELECT DISTINCT season, week FROM g) w
    JOIN (SELECT season, week, team, 'off' AS side, sum(epa) AS epa, count(*) AS n
          FROM stg_plays WHERE epa IS NOT NULL AND (is_pass OR is_run) AND season_type = 'REG' GROUP BY ALL
          UNION ALL
          SELECT season, week, opponent, 'def', sum(epa), count(*)
          FROM stg_plays WHERE epa IS NOT NULL AND (is_pass OR is_run) AND season_type = 'REG' GROUP BY ALL) t
      ON t.season = w.season AND t.week < w.week
    GROUP BY ALL
),
ranks AS (
    SELECT season, week, team,
           rank() OVER (PARTITION BY season, week ORDER BY off_epa DESC) AS off_rank,
           rank() OVER (PARTITION BY season, week ORDER BY def_epa ASC)  AS def_rank
    FROM team_epa
),

picks AS (
    SELECT season, week, gameday, game_id, home_team, away_team, 'moneyline' AS market,
           CASE WHEN ch >= 0.5 THEN home_team ELSE away_team END AS pick_team,
           NULL::VARCHAR AS pick_total,
           CAST(CASE WHEN ch >= 0.5 THEN home_moneyline ELSE away_moneyline END AS DOUBLE) AS pick_line,
           greatest(ch, 1 - ch) AS hit_chance,
           CASE WHEN ch >= 0.5 THEN w2_home_win ELSE 1 - w2_home_win END AS w2_chance,
           CASE WHEN ch >= 0.5 THEN market_home_win ELSE 1 - market_home_win END AS market_chance,
           NULL::DOUBLE AS gap, w2_home_margin, w2_total, is_backfill, is_complete
    FROM (SELECT *, (w2_home_win + market_home_win) / 2 AS ch FROM g)
    UNION ALL
    SELECT season, week, gameday, game_id, home_team, away_team, 'total',
           NULL, CASE WHEN total_gap >= 0 THEN 'over' ELSE 'under' END,
           total_line,
           CASE WHEN abs(total_gap) < 6 THEN 0.51 WHEN abs(total_gap) < 9 THEN 0.57 ELSE 0.62 END,
           NULL, NULL,
           abs(total_gap), w2_home_margin, w2_total, is_backfill, is_complete
    FROM g
),

inj AS (
    SELECT season, week, team, bool_or(position = 'QB') AS qb_out
    FROM injury_report
    WHERE is_starter AND flag = 'out'
    GROUP BY ALL
),

-- News check: each team's newest row for the week vs its last game's main passer.
qb_main AS (
    SELECT season, week, team, arg_max(passer_id, n) AS qb
    FROM (SELECT season, week, team, passer_id, count(*) AS n
          FROM stg_plays WHERE is_pass = 1 AND passer_id IS NOT NULL GROUP BY ALL)
    GROUP BY ALL
),
news AS (
    SELECT n.season, n.week, n.team, n.starter, n.status, pl.display_name AS last_qb,
           n.status IN ('confirmed', 'expected') AND pl.display_name IS NOT NULL AND nullif(n.starter, '') IS NOT NULL
           AND regexp_replace(regexp_replace(regexp_replace(lower(trim(n.starter)), '[^a-z ]', '', 'g'), '\s+(jr|sr|ii|iii|iv|v)$', ''), '^.*\s', '')
            <> regexp_replace(regexp_replace(regexp_replace(lower(trim(pl.display_name)), '[^a-z ]', '', 'g'), '\s+(jr|sr|ii|iii|iv|v)$', ''), '^.*\s', '') AS qb_change
    FROM raw_qb_starters n
    LEFT JOIN qb_main m ON m.team = n.team AND m.season * 100 + m.week < n.season * 100 + n.week
    LEFT JOIN (SELECT gsis_id, any_value(display_name) AS display_name FROM raw_players GROUP BY ALL) pl ON pl.gsis_id = m.qb
    QUALIFY row_number() OVER (PARTITION BY n.season, n.week, n.team ORDER BY m.season DESC NULLS LAST, m.week DESC NULLS LAST) = 1
),

priced AS (
    SELECT p.*,
        CASE WHEN p.market = 'moneyline' THEN p.pick_line
             WHEN p.pick_total = 'over' THEN g.over_odds ELSE g.under_odds END AS price,
        CASE WHEN price < 0 THEN -price / (100.0 - price) ELSE 100.0 / (price + 100.0) END AS break_even,
        p.hit_chance - break_even AS edge
    FROM picks p
    JOIN g USING (game_id)
),

parts AS (
    SELECT p.*,
        CASE WHEN market = 'total' THEN CASE WHEN gap < 6 THEN 0 WHEN gap < 9 THEN 2 ELSE 3 END END AS gap_pts,
        CASE WHEN edge IS NULL OR edge <= 0 THEN 0 WHEN edge < 0.02 THEN 1 WHEN edge < 0.05 THEN 2 ELSE 3 END AS edge_pts,
        CASE WHEN edge > 0 THEN CAST(hit_chance >= 0.65 AS INTEGER) + CAST(hit_chance >= 0.80 AS INTEGER) ELSE 0 END AS hit_pts,
        COALESCE(wx.roof_class = 'outdoor', FALSE) AS is_outdoor,
        (market = 'total' AND pick_total = 'under' AND is_outdoor AND COALESCE(wx.is_windy OR wx.is_wet, FALSE)) AS s_weather,
        (market = 'total' AND NOT p.is_complete AND is_outdoor AND wx.temp_f IS NULL)               AS r_no_forecast,
        (market = 'total' AND pick_total = 'over' AND is_outdoor AND COALESCE(wx.is_windy OR wx.is_wet, FALSE)) AS r_weather,
        (COALESCE(ih.qb_out, FALSE) OR COALESCE(ia.qb_out, FALSE))                                  AS r_qb,
        CASE WHEN COALESCE(ih.qb_out, FALSE) AND COALESCE(ia.qb_out, FALSE) THEN p.home_team || ' and ' || p.away_team
             WHEN COALESCE(ih.qb_out, FALSE) THEN p.home_team WHEN COALESCE(ia.qb_out, FALSE) THEN p.away_team END AS qb_out_teams,
        COALESCE(nh.qb_change, FALSE) OR COALESCE(na.qb_change, FALSE)                              AS r_news,
        list_filter([CASE WHEN nh.qb_change THEN p.home_team || ' ' || nh.starter || ' (last game ' || nh.last_qb || ')' END,
                     CASE WHEN na.qb_change THEN p.away_team || ' ' || na.starter || ' (last game ' || na.last_qb || ')' END],
                    lambda x: x IS NOT NULL)                                                       AS news_changes,
        list_filter([CASE WHEN nh.status = 'unclear' THEN p.home_team END, CASE WHEN na.status = 'unclear' THEN p.away_team END],
                    lambda x: x IS NOT NULL)                                                       AS news_unclear,
        rh.off_rank AS home_off_rank, rh.def_rank AS home_def_rank,
        ra.off_rank AS away_off_rank, ra.def_rank AS away_def_rank
    FROM priced p
    LEFT JOIN game_weather wx ON wx.game_id = p.game_id
    LEFT JOIN inj ih ON ih.season = p.season AND ih.week = p.week AND ih.team = p.home_team
    LEFT JOIN inj ia ON ia.season = p.season AND ia.week = p.week AND ia.team = p.away_team
    LEFT JOIN news nh ON nh.season = p.season AND nh.week = p.week AND nh.team = p.home_team
    LEFT JOIN news na ON na.season = p.season AND na.week = p.week AND na.team = p.away_team
    LEFT JOIN ranks rh ON rh.season = p.season AND rh.week = p.week AND rh.team = p.home_team
    LEFT JOIN ranks ra ON ra.season = p.season AND ra.week = p.week AND ra.team = p.away_team
),

scored AS (
    SELECT *,
        CASE WHEN edge > 0 THEN CAST(COALESCE(s_weather, FALSE) AS INTEGER) ELSE 0 END AS support_pts,
        CASE WHEN edge > 0 THEN -least(CAST(COALESCE(r_no_forecast, FALSE) AS INTEGER)
                                       + CAST(COALESCE(r_weather, FALSE) AS INTEGER), 1) ELSE 0 END AS risk_pts,
        CASE WHEN market = 'moneyline' THEN pick_team ELSE home_team END AS t1,
        CASE WHEN market = 'moneyline' THEN CASE WHEN pick_team = home_team THEN away_team ELSE home_team END ELSE away_team END AS t2
    FROM parts
),

final AS (
    SELECT *,
        edge_pts + hit_pts + support_pts + risk_pts AS points,
        CASE WHEN edge IS NULL OR edge <= 0 OR r_qb OR r_news THEN 1
             ELSE least(greatest(1 + edge_pts + hit_pts + support_pts + risk_pts, 1), 5) END AS stars,
        CASE WHEN t1 = home_team THEN home_off_rank ELSE away_off_rank END AS t1_off, CASE WHEN t1 = home_team THEN home_def_rank ELSE away_def_rank END AS t1_def,
        CASE WHEN t2 = home_team THEN home_off_rank ELSE away_off_rank END AS t2_off, CASE WHEN t2 = home_team THEN home_def_rank ELSE away_def_rank END AS t2_def
    FROM scored
)

SELECT
    season, week, gameday, game_id, home_team, away_team, market, is_backfill,
    pick_team, pick_total, pick_line,
    CASE WHEN market = 'moneyline'
         THEN pick_team || ' to win' || COALESCE(' (' || CASE WHEN pick_line > 0 THEN '+' ELSE '' END || CAST(CAST(pick_line AS INTEGER) AS VARCHAR) || ')', '')
         ELSE CASE pick_total WHEN 'over' THEN 'Over ' ELSE 'Under ' END || CAST(pick_line AS VARCHAR) END AS pick_label,
    round(hit_chance, 3) AS hit_chance, price, round(break_even, 3) AS break_even, round(edge, 3) AS edge,
    round(w2_chance, 3) AS w2_chance, round(market_chance, 3) AS market_chance,
    round(gap, 1) AS gap, w2_home_margin, w2_total,
    gap_pts, edge_pts, hit_pts, support_pts, risk_pts, points, stars, r_news AS qb_news_change,
    -- For the trend checks on the Trends page (42_pick_trends.sql); not scored here.
    home_off_rank, home_def_rank, away_off_rank, away_def_rank,
    list_filter([CASE WHEN qb_out_teams LIKE '%' || home_team || '%' THEN home_team END,
                 CASE WHEN qb_out_teams LIKE '%' || away_team || '%' THEN away_team END], lambda x: x IS NOT NULL) AS qb_out_list,
    list_transform(news_changes, lambda x: split_part(x, ' ', 1)) AS qb_news_list,
    news_unclear AS qb_unclear_list,
    list_filter([
        CASE WHEN market = 'moneyline'
             THEN 'Wins about ' || CAST(round(100 * hit_chance) AS INTEGER) || '% (W2 ' || CAST(round(100 * w2_chance) AS INTEGER)
                  || '%, market ' || CAST(round(100 * market_chance) AS INTEGER) || '%)'
             ELSE 'W2 total ' || CAST(round(w2_total, 1) AS VARCHAR) || ' (' || CAST(round(gap, 1) AS VARCHAR) || ' off)' END,
        CASE WHEN market = 'moneyline' AND t1_off IS NOT NULL AND t2_def IS NOT NULL
             THEN t1 || ' offense ' || CAST(t1_off AS VARCHAR) || ' vs ' || t2 || ' defense ' || CAST(t2_def AS VARCHAR)
                  || '; ' || t1 || ' defense ' || CAST(t1_def AS VARCHAR) || ' vs ' || t2 || ' offense ' || CAST(t2_off AS VARCHAR)
             WHEN market = 'total' AND t1_off IS NOT NULL AND t2_off IS NOT NULL
             THEN 'Offenses ' || t1 || ' ' || CAST(t1_off AS VARCHAR) || ', ' || t2 || ' ' || CAST(t2_off AS VARCHAR)
                  || '; defenses ' || t1 || ' ' || CAST(t1_def AS VARCHAR) || ', ' || t2 || ' ' || CAST(t2_def AS VARCHAR) END,
        CASE WHEN edge IS NOT NULL THEN CASE WHEN edge > 0 THEN 'Edge +' ELSE 'Edge ' END || CAST(round(100 * edge, 1) AS VARCHAR)
             || ' pts vs the price (needs ' || CAST(round(100 * break_even) AS INTEGER) || '%)' END,
        CASE WHEN r_qb THEN qb_out_teams || ' starting QB out (W2 does not price it: 1 star)' END,
        CASE WHEN r_news THEN 'QB news: ' || array_to_string(news_changes, '; ') || ' starts (W2 does not price it: 1 star)' END,
        CASE WHEN len(news_unclear) > 0 THEN 'QB news unclear for ' || array_to_string(news_unclear, ' and ') END,
        CASE WHEN s_weather THEN 'Wind or rain' END,
        CASE WHEN r_no_forecast THEN 'No forecast yet' END,
        CASE WHEN r_weather THEN 'Over in wind or rain' END
    ], lambda x: x IS NOT NULL) AS reasons
FROM final;
