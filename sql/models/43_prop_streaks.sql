-- prop_streaks: every prop line pulled this week (40_prop_stars.sql) against
-- the player's own game log this season, for the Trends page (site/bets.html).
-- One row per game x player x market. Trends, not picks: rules in
-- _shared/definitions.md, "Trend alignment".
--
-- streak      games in a row, newest first, on the same side of THIS week's
--             line (a game exactly on the line ends it). streak_side = that side.
-- last10_*    games on the streak's side among his last 10 (or fewer).
-- log         his games this season before this week, oldest first: week and
--             value, for the bars on the card.
-- trends      the checks shown on the card, each 'agree' / 'against' / 'none'
--             with the streak's side:
--   1 streak      3+ in a row agrees (fewer: none)
--   2 last 10     60%+ of his last 10 on the streak's side agrees, 40% or less against
--   3 projection  40_prop_stars.sql's projection on the same side of the line
--   4 defense     opponent in the quarter of the league that allows the most of
--                 this stat favors over, the quarter that allows the least under
--   5 script      W2's game: total 47+ (41 or less) for passing and receiving;
--                 his team by 3+ (losing by 3+) for rushing
--   6 status      out, doubtful or questionable this week = against

CREATE OR REPLACE TABLE prop_streaks AS
WITH lines AS (
    SELECT ps.*,
           pt.player_id,
           CASE ps.market WHEN 'receptions' THEN pt.log_receptions WHEN 'rec_yds' THEN pt.log_rec_yards
                          WHEN 'rush_yds' THEN pt.log_rush_yards ELSE pt.log_pass_yards END AS vals,
           pt.log_weeks AS weeks
    FROM prop_stars ps
    JOIN (SELECT DISTINCT ON (season, as_of_week, team, player_name) *
          FROM player_trends ORDER BY season, as_of_week, team, player_name, role) pt
      ON pt.season = ps.season AND pt.as_of_week = ps.week AND pt.team = ps.team AND pt.player_name = ps.player
),

sided AS (
    SELECT *,
           list_transform(vals, lambda v: CASE WHEN v > line THEN 'over' WHEN v < line THEN 'under' ELSE 'push' END) AS sides
    FROM lines
    WHERE len(vals) > 0
),

streaked AS (
    SELECT *,
           sides[len(sides)] AS streak_side,
           -- count back from the newest game until the side changes
           coalesce(list_position(list_transform(list_reverse(sides), lambda s: s <> sides[len(sides)]), TRUE) - 1,
                    len(sides)) AS streak,
           list_reverse(list_reverse(sides)[1:10]) AS last10
    FROM sided
),

counted AS (
    SELECT *,
           len(list_filter(last10, lambda s: s = streak_side)) AS last10_hits,
           len(last10) AS last10_games,
           len(list_filter(sides, lambda s: s = streak_side)) AS season_hits,
           len(sides) AS season_games
    FROM streaked
    WHERE streak_side <> 'push'
),

ctx AS (
    SELECT c.*,
           CASE WHEN c.market = 'pass_yds' THEN ty.pass_ypg_rank WHEN c.market = 'rush_yds' THEN ty.rush_ypg_rank
                ELSE dp.yards_rank_allowed END AS rank_allowed,
           CASE WHEN c.market IN ('pass_yds', 'rush_yds') THEN ty.teams ELSE dp.teams END AS rank_teams,
           w.w2_total,
           (CASE WHEN c.team = c.home_team THEN 1 ELSE -1 END) * w.w2_home_margin AS team_margin,
           i.flag AS injury_flag, i.report_status
    FROM counted c
    LEFT JOIN team_yards ty ON ty.season = c.season AND ty.as_of_week = c.week AND ty.team = c.opponent AND ty.side = 'defense'
    LEFT JOIN defense_vs_position dp ON dp.season = c.season AND dp.as_of_week = c.week
                                    AND dp.defense = c.opponent AND dp.position = c.position
    LEFT JOIN w2_predictions w ON w.game_id = c.game_id
    LEFT JOIN (SELECT season, week, team, gsis_id, any_value(flag) AS flag, any_value(report_status) AS report_status
               FROM injury_report WHERE flag IN ('out', 'questionable') GROUP BY ALL) i
      ON i.season = c.season AND i.week = c.week AND i.team = c.team AND i.gsis_id = c.player_id
),

stat AS (
    SELECT *,
           CASE market WHEN 'pass_yds' THEN 'pass yds' WHEN 'rush_yds' THEN 'rush yds'
                       WHEN 'rec_yds' THEN 'rec yds' ELSE 'catches' END AS stat_word,
           streak_side = 'over' AS is_over
    FROM ctx
)

SELECT
    season, week, gameday, game_id, home_team, away_team, team, opponent, player, player_id, position,
    market, line, books, fetched_at, streak_side, streak, last10_hits, last10_games, season_hits, season_games,
    season_avg, last4_avg, projection, pick AS projection_side,
    list_transform(list_zip(weeks, vals), lambda x: {week: x[1], value: x[2]}) AS log,
    [
        {trend: 'streak', label: CAST(streak AS VARCHAR) || ' straight ' || streak_side,
         lean: CASE WHEN streak >= 3 THEN 'agree' ELSE 'none' END},
        {trend: 'last10', label: CAST(last10_hits AS VARCHAR) || ' of last ' || CAST(last10_games AS VARCHAR) || ' ' || streak_side,
         lean: CASE WHEN last10_hits >= 0.6 * last10_games THEN 'agree'
                    WHEN last10_hits <= 0.4 * last10_games THEN 'against' ELSE 'none' END},
        {trend: 'projection', label: 'Projects ' || CAST(projection AS VARCHAR),
         lean: CASE WHEN pick = streak_side THEN 'agree' ELSE 'against' END},
        {trend: 'defense',
         label: CASE WHEN rank_allowed IS NULL THEN 'No defense rank'
                     ELSE opponent || ' allow #' || CAST(rank_allowed AS VARCHAR) || ' most ' || stat_word END,
         lean: CASE WHEN rank_allowed IS NULL THEN 'none'
                    WHEN rank_allowed <= rank_teams / 4.0 THEN CASE WHEN is_over THEN 'agree' ELSE 'against' END
                    WHEN rank_allowed > rank_teams * 3 / 4.0 THEN CASE WHEN is_over THEN 'against' ELSE 'agree' END
                    ELSE 'none' END},
        {trend: 'script',
         label: CASE WHEN market = 'rush_yds' THEN 'W2 margin ' || CASE WHEN team_margin >= 0 THEN '+' ELSE '' END
                                                    || CAST(round(team_margin, 1) AS VARCHAR)
                     ELSE 'W2 total ' || CAST(round(w2_total, 1) AS VARCHAR) END,
         lean: CASE WHEN w2_total IS NULL THEN 'none'
                    WHEN market = 'rush_yds' THEN
                        CASE WHEN team_margin >= 3 THEN CASE WHEN is_over THEN 'agree' ELSE 'against' END
                             WHEN team_margin <= -3 THEN CASE WHEN is_over THEN 'against' ELSE 'agree' END ELSE 'none' END
                    WHEN w2_total >= 47 THEN CASE WHEN is_over THEN 'agree' ELSE 'against' END
                    WHEN w2_total <= 41 THEN CASE WHEN is_over THEN 'against' ELSE 'agree' END
                    ELSE 'none' END},
        {trend: 'status',
         label: CASE WHEN injury_flag IS NULL THEN 'Not on the injury report' ELSE COALESCE(report_status, 'Injury flag') END,
         lean: CASE WHEN injury_flag IS NULL THEN 'none' ELSE 'against' END}
    ] AS trends
FROM stat;
