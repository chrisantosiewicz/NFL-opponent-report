-- game_recap: every completed game, for the Game recap page (site/recap.html,
-- added Dec 22, 2026). One row per game: the final, both teams' yards, the
-- scoring flow, the pregame calls (Elo, the market, W2) next to the result,
-- and a thrill score that picks each week's game of the week. Nothing here is
-- graded.
--
-- Thrill score, 0-100 (see _shared/definitions.md, "Game recap"). It rewards
-- things happening, not just a close score: a 13-13 tie with 18 punts
-- (Ravens-Steelers, week 15 of 2026) is close all day and still dull, and
-- Bears-Bills that week (909 yards, 8 TDs, 15 plays of 20+ yards, three
-- breakout games, a 14-point comeback) is the one people talked about.
--   fireworks    3 per touchdown, 1.25 per 20+ yard play (1.5 more at 50+),
--                1.5 per takeaway, 3 more per defensive or return touchdown, up to 45
--   clutch       12.5 per go-ahead or tying score in the last 5 minutes or overtime, up to 20
--   comeback     1.25 per point of the winner's biggest deficit, up to 20 (16+ down);
--                a tie counts the biggest deficit either team erased
--   seesaw       3 per lead change, up to 10
--   star turns   5 per breakout game (below) in it, up to 15
--   overtime     5
--   dead air     minus 2 per punt past 6 (both teams), down to -20
-- The total is kept within 0-100. The week's highest is its game of the week
-- (ties: earlier game_id).
--
-- Built first, then read by game_recap:
--   game_recap_moments   each game's 4 plays with the biggest win-probability
--                        swing (4.5+ points, like 44_big_moments.sql), from
--                        scrimmage plays and field goals (in_game_top), plus
--                        each team's 3 biggest that helped it, for "Your team"
--   game_recap_players   each team's leaders in each game (passing, rushing, receiving) and
--                        breakout games: 100+ scrimmage yards (or 300+ passing),
--                        50+ (75+) over the player's average since the start of
--                        last season, and more than any game he had in that time

CREATE OR REPLACE TABLE game_recap_moments AS
WITH plays AS (
    SELECT p.game_id, p.play_id, p.team AS offense, p.opponent AS defense, p.vegas_wpa,
           moment_play(p.passer_name, p.receiver_name, p.rusher_name, p.is_pass, p.is_complete, p.is_sack,
                       p.is_scramble, p.is_interception, p.is_fumble_lost, p.is_pass_td, p.is_rush_td,
                       p.yards_gained) AS play,
           moment_situation(p.qtr, p.clock, p.down, p.ydstogo, p.score_differential) AS situation
    FROM stg_plays p
    WHERE p.vegas_wpa IS NOT NULL

    UNION ALL

    SELECT f.game_id, f.play_id, f.posteam, f.defteam, f.vegas_wpa,
           concat(COALESCE(f.kicker_player_name, 'Kicker'), ' ', CAST(f.kick_distance AS INTEGER), '-yard field goal, ',
                  CASE f.field_goal_result WHEN 'made' THEN 'good' WHEN 'blocked' THEN 'blocked' ELSE 'no good' END),
           moment_situation(f.qtr, f."time", f.down, f.ydstogo, f.score_differential)
    FROM raw_pbp f
    WHERE f.play_type = 'field_goal' AND f.vegas_wpa IS NOT NULL AND f.kick_distance IS NOT NULL
),

ranked AS (
    SELECT p.*, CASE WHEN p.vegas_wpa > 0 THEN p.offense ELSE p.defense END AS helped,  -- the team whose chance went up
           ROW_NUMBER() OVER (PARTITION BY p.game_id ORDER BY abs(p.vegas_wpa) DESC, p.play_id) AS swing_rank,
           ROW_NUMBER() OVER (PARTITION BY p.game_id, CASE WHEN p.vegas_wpa > 0 THEN p.offense ELSE p.defense END
                              ORDER BY abs(p.vegas_wpa) DESC, p.play_id) AS team_rank
    FROM plays p
    WHERE p.game_id IN (SELECT game_id FROM stg_team_games WHERE is_home AND is_complete) AND abs(p.vegas_wpa) >= 0.045
)

SELECT r.game_id, g.season, g.week, r.play_id, r.swing_rank, r.team_rank, r.swing_rank <= 4 AS in_game_top,
       r.offense, r.play, r.situation, r.helped, 100 * abs(r.vegas_wpa) AS swing
FROM ranked r JOIN stg_team_games g ON g.game_id = r.game_id AND g.is_home
WHERE r.swing_rank <= 4 OR r.team_rank <= 3;

CREATE OR REPLACE TABLE game_recap_players AS
WITH lines AS (
    SELECT g.season, g.week, g.gameday, g.game_type, l.*,
           l.rush_yards + l.rec_yards AS scrimmage_yards, l.rush_td + l.rec_td AS scrimmage_td
    FROM player_game_log l JOIN stg_team_games g ON g.game_id = l.game_id AND g.team = l.team
),

history AS (  -- each player's games since the start of last season, before this one
    SELECT a.game_id, a.player_id,
           COUNT(b.game_id)                                     AS prior_games,
           COALESCE(avg(b.scrimmage_yards), 0)                  AS avg_scrimmage,
           COALESCE(max(b.scrimmage_yards), 0)                  AS best_scrimmage,
           COALESCE(avg(b.pass_yards) FILTER (WHERE b.pass_yards > 0), 0) AS avg_pass,
           COALESCE(max(b.pass_yards), 0)                       AS best_pass
    FROM lines a
    LEFT JOIN lines b ON b.player_id = a.player_id AND b.gameday < a.gameday AND b.season >= a.season - 1
    WHERE a.game_id IN (SELECT game_id FROM stg_team_games WHERE is_complete)
    GROUP BY a.game_id, a.player_id
),

names AS (    -- the play-by-play's short name, when the players feed has none
    SELECT player_id, any_value(name) AS pbp_name
    FROM (SELECT passer_id AS player_id, passer_name AS name FROM stg_plays WHERE passer_id IS NOT NULL
          UNION ALL SELECT rusher_id, rusher_name FROM stg_plays WHERE rusher_id IS NOT NULL
          UNION ALL SELECT receiver_id, receiver_name FROM stg_plays WHERE receiver_id IS NOT NULL)
    GROUP BY player_id
),

flagged AS (
    SELECT l.*, h.prior_games, h.avg_scrimmage, h.best_scrimmage, h.avg_pass, h.best_pass,
           COALESCE(pl.display_name, n.pbp_name, 'Unknown') AS name, pl.position,
           (l.scrimmage_yards >= 100 AND l.scrimmage_yards >= h.avg_scrimmage + 50
                                     AND l.scrimmage_yards > h.best_scrimmage) AS scrimmage_breakout,
           (l.pass_yards >= 300 AND l.pass_yards >= h.avg_pass + 75
                                AND l.pass_yards > h.best_pass)                AS passing_breakout,
           ROW_NUMBER() OVER (PARTITION BY l.game_id, l.team ORDER BY l.pass_yards DESC, l.player_id)  AS pass_rank,
           ROW_NUMBER() OVER (PARTITION BY l.game_id, l.team ORDER BY l.rush_yards DESC, l.player_id)  AS rush_rank,
           ROW_NUMBER() OVER (PARTITION BY l.game_id, l.team ORDER BY l.rec_yards DESC, l.player_id)   AS rec_rank
    FROM lines l
    JOIN history h USING (game_id, player_id)
    LEFT JOIN (SELECT gsis_id, any_value(display_name) AS display_name, any_value(position) AS position
               FROM raw_players GROUP BY gsis_id) pl ON pl.gsis_id = l.player_id
    LEFT JOIN names n USING (player_id)
)

SELECT season, week, game_id, team, player_id, name, position,
       completions, pass_yards, pass_td, carries, rush_yards, rush_td,
       targets, receptions, rec_yards, rec_td, scrimmage_yards, scrimmage_td,
       prior_games, avg_scrimmage, best_scrimmage, avg_pass, best_pass,
       pass_rank = 1 AND pass_yards > 0 AS leads_passing,
       rush_rank = 1 AND rush_yards > 0 AS leads_rushing,
       rec_rank  = 1 AND rec_yards  > 0 AS leads_receiving,
       scrimmage_breakout OR passing_breakout AS is_breakout,
       -- yards over his usual, passing scaled to 0.4 so 75 passing = 30 scrimmage (ranks the week's breakouts)
       greatest(CASE WHEN scrimmage_breakout THEN scrimmage_yards - avg_scrimmage END,
                CASE WHEN passing_breakout THEN 0.4 * (pass_yards - avg_pass) END) AS breakout_over
FROM flagged
WHERE (pass_rank = 1 AND pass_yards > 0) OR (rush_rank = 1 AND rush_yards > 0) OR (rec_rank = 1 AND rec_yards > 0)
   OR scrimmage_breakout OR passing_breakout;

CREATE OR REPLACE TABLE game_recap AS
WITH games AS (
    SELECT game_id, season, week, game_type, gameday, team AS home_team, opponent AS away_team,
           team_score AS home_score, opponent_score AS away_score
    FROM stg_team_games
    WHERE is_home AND is_complete
),

pbp AS (      -- every play with a team on offense, the pre-snap score from the home side
    SELECT p.game_id, p.play_id, p.qtr,
           CASE WHEN p.posteam = g.home_team THEN p.score_differential ELSE -p.score_differential END AS home_diff
    FROM raw_pbp p JOIN games g USING (game_id)
    WHERE p.posteam IS NOT NULL AND p.score_differential IS NOT NULL
),

flow AS (
    SELECT game_id, max(qtr) >= 5 AS overtime, max(home_diff) AS home_max_lead, -min(home_diff) AS away_max_lead
    FROM pbp GROUP BY game_id
),

leads AS (    -- lead changes: the leader flips (ties in between don't reset it)
    SELECT game_id, COUNT(*) FILTER (WHERE s <> prev_s) AS lead_changes
    FROM (SELECT game_id, s, lag(s) OVER (PARTITION BY game_id ORDER BY ord) AS prev_s
          FROM (SELECT game_id, play_id AS ord, sign(home_diff) AS s FROM pbp WHERE home_diff <> 0
                UNION ALL
                SELECT game_id, 1e9, sign(home_score - away_score) FROM games WHERE home_score <> away_score))
    GROUP BY game_id
),

scores AS (   -- every play that changed the score, with the margin before and after (home side)
    SELECT game_id, qtr, game_seconds_remaining, h - a AS diff_after, prev_h - prev_a AS diff_before,
           h > prev_h AS home_scored, a > prev_a AS away_scored
    FROM (SELECT p.game_id, p.play_id, p.qtr, p.game_seconds_remaining,
                 p.total_home_score AS h, p.total_away_score AS a,
                 lag(p.total_home_score, 1, 0) OVER w AS prev_h, lag(p.total_away_score, 1, 0) OVER w AS prev_a
          FROM raw_pbp p JOIN games g USING (game_id)
          WHERE p.total_home_score IS NOT NULL AND p.total_away_score IS NOT NULL
          WINDOW w AS (PARTITION BY p.game_id ORDER BY p.play_id))
    WHERE h <> prev_h OR a <> prev_a
),

clutch AS (   -- go-ahead or tying scores in the last 5 minutes of the 4th quarter or in overtime
    SELECT game_id, COUNT(*) AS late_scores
    FROM scores
    WHERE (qtr >= 5 OR (qtr = 4 AND game_seconds_remaining <= 300))
      AND ((home_scored AND diff_before <= 0 AND diff_after >= 0)
        OR (away_scored AND diff_before >= 0 AND diff_after <= 0))
    GROUP BY game_id
),

action AS (
    SELECT g.game_id,
           COALESCE(sum(p.yards_gained) FILTER (WHERE p.team = g.home_team), 0) AS home_yards,
           COALESCE(sum(p.yards_gained) FILTER (WHERE p.team = g.away_team), 0) AS away_yards,
           COUNT(*) FILTER (WHERE p.yards_gained >= 20)                         AS explosive_plays,
           COUNT(*) FILTER (WHERE p.yards_gained >= 50)                         AS huge_plays,
           COALESCE(sum(p.is_interception + p.is_fumble_lost), 0)               AS takeaways
    FROM games g JOIN stg_plays p USING (game_id)
    GROUP BY g.game_id
),

kicks AS (    -- touchdowns of every kind, defensive and return scores, punts
    SELECT p.game_id,
           COUNT(*) FILTER (WHERE p.touchdown = 1)                                       AS touchdowns,
           COUNT(*) FILTER (WHERE p.touchdown = 1 AND p.td_team IS DISTINCT FROM p.posteam) AS non_offense_tds,
           COUNT(*) FILTER (WHERE p.play_type = 'punt')                                  AS punts
    FROM raw_pbp p JOIN games g USING (game_id)
    GROUP BY p.game_id
),

stars AS (
    SELECT game_id, COUNT(*) AS breakouts FROM game_recap_players WHERE is_breakout GROUP BY game_id
),

base AS (
    SELECT g.*,
           CASE WHEN g.home_score > g.away_score THEN g.home_team
                WHEN g.away_score > g.home_score THEN g.away_team END AS winner,
           abs(g.home_score - g.away_score)                         AS margin,
           f.overtime,
           COALESCE(l.lead_changes, 0)                              AS lead_changes,
           -- the winner's biggest deficit (pre-snap score), or for a tie the biggest either side erased
           greatest(0, CASE WHEN g.home_score > g.away_score THEN f.away_max_lead
                            WHEN g.away_score > g.home_score THEN f.home_max_lead
                            ELSE greatest(f.home_max_lead, f.away_max_lead) END) AS comeback,
           COALESCE(c.late_scores, 0)                               AS late_scores,
           a.home_yards, a.away_yards, a.home_yards + a.away_yards  AS total_yards,
           a.explosive_plays, a.huge_plays, a.takeaways,
           k.touchdowns, k.non_offense_tds, k.punts,
           COALESCE(s.breakouts, 0)                                 AS breakouts
    FROM games g
    JOIN flow f USING (game_id)
    LEFT JOIN leads l USING (game_id)
    LEFT JOIN clutch c USING (game_id)
    JOIN action a USING (game_id)
    JOIN kicks k USING (game_id)
    LEFT JOIN stars s USING (game_id)
),

scored AS (
    SELECT *,
           least(45, 3 * touchdowns + 1.25 * explosive_plays + 1.5 * huge_plays
                     + 1.5 * takeaways + 3 * non_offense_tds)  AS fireworks_pts,
           least(20, 12.5 * late_scores)                        AS clutch_pts,
           least(20, 1.25 * comeback)                           AS comeback_pts,
           least(10, 3 * lead_changes)                          AS seesaw_pts,
           least(15, 5 * breakouts)                             AS stars_pts,
           CASE WHEN overtime THEN 5 ELSE 0 END                 AS overtime_pts,
           -least(20, 2 * greatest(0, punts - 6))               AS dead_air_pts
    FROM base
),

thrill AS (
    SELECT *, greatest(0, least(100, fireworks_pts + clutch_pts + comeback_pts + seesaw_pts
                                     + stars_pts + overtime_pts + dead_air_pts)) AS thrill
    FROM scored
)

SELECT t.season, t.week, t.game_type, t.gameday, t.game_id, t.home_team, t.away_team,
       t.home_score, t.away_score, t.winner, t.margin, t.overtime, t.lead_changes, t.comeback, t.late_scores,
       t.home_yards, t.away_yards, t.total_yards, t.explosive_plays, t.huge_plays, t.takeaways,
       t.touchdowns, t.non_offense_tds, t.punts, t.breakouts,
       t.fireworks_pts, t.clutch_pts, t.comeback_pts, t.seesaw_pts, t.stars_pts, t.overtime_pts, t.dead_air_pts,
       t.thrill,
       ROW_NUMBER() OVER (PARTITION BY t.season, t.week ORDER BY t.thrill DESC, t.game_id) AS week_rank,
       -- pregame calls: Elo (32-33), the market, W2 (38; backfilled weeks marked)
       p.model_home_win  AS elo_home_win,
       p.model_home_margin AS elo_home_margin,
       p.market_home_win, p.home_line, p.total_line,
       w.w2_home_win, w.w2_home_margin, w.w2_total, w.is_backfill AS w2_backfill
FROM thrill t
LEFT JOIN game_predictions p USING (game_id)
LEFT JOIN w2_predictions w USING (game_id);
