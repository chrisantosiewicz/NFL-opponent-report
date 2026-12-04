-- pick_trends: the trend checks behind each of W2's picks (39_pick_stars.sql),
-- for the Trends page (site/bets.html). One row per pick x trend. Each trend
-- leans 'agree' (points the same way as the pick), 'against', or 'none'.
-- Nothing here changes the stars: the page shows how many trends line up next
-- to them. Rules: _shared/definitions.md, "Trend alignment".
--
-- Moneyline (pick team T, opponent O):
--   1 model    W2's win chance for T over 50%
--   2 market   the market's no-vig win chance for T over 50%
--   3 offense  T's offense rank (EPA per play, 1 = best) better than O's defense
--              rank = agree, worse = against, equal = none
--   4 defense  T's defense rank vs O's offense rank, the same way
--   5 form     T's last-4 wins vs O's (equal = none)
--   6 qb       O's starting QB out or changed = agree; T's = against; unclear = none
-- Total (over or under):
--   1 model    W2's total on the pick's side of the line (always agrees)
--   2 edge     6+ points off the line, where the backtest found an edge (else none)
--   3 season   both teams' season over rate: 55%+ favors over, 45% or less under
--   4 recent   the same over the last 4 games
--   5 offense  average offense rank of the two teams: 12 or better favors over,
--              21 or worse under
--   6 weather  wind or rain at an outdoor stadium favors under; else none

CREATE OR REPLACE TABLE pick_trends AS
WITH p AS (
    SELECT *,
           CASE WHEN pick_team = home_team THEN away_team ELSE home_team END AS opp_team
    FROM pick_stars
    WHERE NOT is_backfill
),

bt AS (
    SELECT season, as_of_week AS week, team, span, su_wins, su_losses, over_rate, games
    FROM betting_trends
    WHERE split = 'all'
),

ml AS (
    SELECT p.season, p.week, p.game_id, p.market, t.trend_no, t.trend, t.label, t.lean
    FROM p
    LEFT JOIN bt f ON f.season = p.season AND f.week = p.week AND f.team = p.pick_team AND f.span = 'last4'
    LEFT JOIN bt o ON o.season = p.season AND o.week = p.week AND o.team = p.opp_team AND o.span = 'last4',
    LATERAL (
        SELECT * FROM (VALUES
            (1, 'model', 'W2 ' || CAST(round(100 * p.w2_chance) AS INTEGER) || '%',
             CASE WHEN p.w2_chance > 0.5 THEN 'agree' ELSE 'against' END),
            (2, 'market', 'Market ' || CAST(round(100 * p.market_chance) AS INTEGER) || '%',
             CASE WHEN p.market_chance > 0.5 THEN 'agree' ELSE 'against' END),
            (3, 'offense',
             'Offense #' || CAST(CASE WHEN p.pick_team = p.home_team THEN p.home_off_rank ELSE p.away_off_rank END AS VARCHAR)
                 || ' vs defense #' || CAST(CASE WHEN p.pick_team = p.home_team THEN p.away_def_rank ELSE p.home_def_rank END AS VARCHAR),
             CASE WHEN p.home_off_rank IS NULL OR p.away_def_rank IS NULL THEN 'none'
                  WHEN (CASE WHEN p.pick_team = p.home_team THEN p.home_off_rank ELSE p.away_off_rank END)
                     < (CASE WHEN p.pick_team = p.home_team THEN p.away_def_rank ELSE p.home_def_rank END) THEN 'agree'
                  WHEN (CASE WHEN p.pick_team = p.home_team THEN p.home_off_rank ELSE p.away_off_rank END)
                     > (CASE WHEN p.pick_team = p.home_team THEN p.away_def_rank ELSE p.home_def_rank END) THEN 'against'
                  ELSE 'none' END),
            (4, 'defense',
             'Defense #' || CAST(CASE WHEN p.pick_team = p.home_team THEN p.home_def_rank ELSE p.away_def_rank END AS VARCHAR)
                 || ' vs offense #' || CAST(CASE WHEN p.pick_team = p.home_team THEN p.away_off_rank ELSE p.home_off_rank END AS VARCHAR),
             CASE WHEN p.home_def_rank IS NULL OR p.away_off_rank IS NULL THEN 'none'
                  WHEN (CASE WHEN p.pick_team = p.home_team THEN p.home_def_rank ELSE p.away_def_rank END)
                     < (CASE WHEN p.pick_team = p.home_team THEN p.away_off_rank ELSE p.home_off_rank END) THEN 'agree'
                  WHEN (CASE WHEN p.pick_team = p.home_team THEN p.home_def_rank ELSE p.away_def_rank END)
                     > (CASE WHEN p.pick_team = p.home_team THEN p.away_off_rank ELSE p.home_off_rank END) THEN 'against'
                  ELSE 'none' END),
            (5, 'form',
             'Last 4: ' || COALESCE(CAST(f.su_wins AS VARCHAR) || '-' || CAST(f.su_losses AS VARCHAR), '?')
                 || ' vs ' || COALESCE(CAST(o.su_wins AS VARCHAR) || '-' || CAST(o.su_losses AS VARCHAR), '?'),
             CASE WHEN f.su_wins IS NULL OR o.su_wins IS NULL OR f.su_wins = o.su_wins THEN 'none'
                  WHEN f.su_wins > o.su_wins THEN 'agree' ELSE 'against' END),
            (6, 'qb',
             CASE WHEN list_contains(p.qb_out_list, p.pick_team) THEN p.pick_team || ' QB out'
                  WHEN list_contains(p.qb_news_list, p.pick_team) THEN p.pick_team || ' QB change'
                  WHEN list_contains(p.qb_out_list, p.opp_team) THEN p.opp_team || ' QB out'
                  WHEN list_contains(p.qb_news_list, p.opp_team) THEN p.opp_team || ' QB change'
                  WHEN len(p.qb_unclear_list) > 0 THEN 'QB news unclear'
                  ELSE 'Starting QBs set' END,
             CASE WHEN list_contains(p.qb_out_list, p.pick_team) OR list_contains(p.qb_news_list, p.pick_team) THEN 'against'
                  WHEN list_contains(p.qb_out_list, p.opp_team) OR list_contains(p.qb_news_list, p.opp_team) THEN 'agree'
                  ELSE 'none' END)
        ) AS v(trend_no, trend, label, lean)
    ) t
    WHERE p.market = 'moneyline'
),

tot AS (
    SELECT p.season, p.week, p.game_id, p.market, t.trend_no, t.trend, t.label, t.lean
    FROM p
    LEFT JOIN bt hs ON hs.season = p.season AND hs.week = p.week AND hs.team = p.home_team AND hs.span = 'season'
    LEFT JOIN bt as_ ON as_.season = p.season AND as_.week = p.week AND as_.team = p.away_team AND as_.span = 'season'
    LEFT JOIN bt hl ON hl.season = p.season AND hl.week = p.week AND hl.team = p.home_team AND hl.span = 'last4'
    LEFT JOIN bt al ON al.season = p.season AND al.week = p.week AND al.team = p.away_team AND al.span = 'last4'
    LEFT JOIN game_weather wx ON wx.game_id = p.game_id,
    LATERAL (
        SELECT (hs.over_rate + as_.over_rate) / 2 AS season_over,
               (hl.over_rate + al.over_rate) / 2  AS recent_over,
               (p.home_off_rank + p.away_off_rank) / 2.0 AS off_avg,
               p.pick_total = 'over' AS is_over,
               COALESCE(wx.roof_class = 'outdoor', FALSE) AS outdoor,
               COALESCE(wx.is_windy OR wx.is_wet, FALSE) AS rough
    ) x,
    LATERAL (
        SELECT * FROM (VALUES
            (1, 'model', 'W2 total ' || CAST(round(p.w2_total, 1) AS VARCHAR) || ' vs ' || CAST(p.pick_line AS VARCHAR), 'agree'),
            (2, 'edge',
             CASE WHEN p.gap >= 6 THEN CAST(p.gap AS VARCHAR) || ' off the line (edge zone)'
                  ELSE CAST(p.gap AS VARCHAR) || ' off (edge starts at 6)' END,
             CASE WHEN p.gap >= 6 THEN 'agree' ELSE 'none' END),
            (3, 'season', 'Season overs ' || COALESCE(CAST(round(100 * x.season_over) AS INTEGER) || '%', '?'),
             CASE WHEN x.season_over IS NULL THEN 'none'
                  WHEN x.season_over >= 0.55 THEN CASE WHEN x.is_over THEN 'agree' ELSE 'against' END
                  WHEN x.season_over <= 0.45 THEN CASE WHEN x.is_over THEN 'against' ELSE 'agree' END
                  ELSE 'none' END),
            (4, 'recent', 'Last-4 overs ' || COALESCE(CAST(round(100 * x.recent_over) AS INTEGER) || '%', '?'),
             CASE WHEN x.recent_over IS NULL THEN 'none'
                  WHEN x.recent_over >= 0.55 THEN CASE WHEN x.is_over THEN 'agree' ELSE 'against' END
                  WHEN x.recent_over <= 0.45 THEN CASE WHEN x.is_over THEN 'against' ELSE 'agree' END
                  ELSE 'none' END),
            (5, 'offense', 'Offense ranks #' || CAST(p.home_off_rank AS VARCHAR) || ', #' || CAST(p.away_off_rank AS VARCHAR),
             CASE WHEN x.off_avg IS NULL THEN 'none'
                  WHEN x.off_avg <= 12 THEN CASE WHEN x.is_over THEN 'agree' ELSE 'against' END
                  WHEN x.off_avg >= 21 THEN CASE WHEN x.is_over THEN 'against' ELSE 'agree' END
                  ELSE 'none' END),
            (6, 'weather',
             CASE WHEN NOT x.outdoor THEN 'Indoors or roof'
                  WHEN x.rough THEN 'Wind or rain forecast'
                  WHEN wx.temp_f IS NULL THEN 'No forecast yet'
                  ELSE 'Calm forecast' END,
             CASE WHEN x.outdoor AND x.rough THEN CASE WHEN x.is_over THEN 'against' ELSE 'agree' END ELSE 'none' END)
        ) AS v(trend_no, trend, label, lean)
    ) t
    WHERE p.market = 'total'
)

SELECT * FROM ml
UNION ALL
SELECT * FROM tot;
