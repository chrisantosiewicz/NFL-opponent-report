-- game_recap: every completed game, for the Game recap page (site/recap.html,
-- added Dec 22, 2026). One row per game: the final, both teams' yards, how
-- close and how late it was, the biggest comeback, the pregame calls (Elo,
-- the market, W2) next to the result, and an excitement score that picks
-- each week's game of the week. Nothing here is graded.
--
-- Excitement score, 0-100 (see _shared/definitions.md, "Game recap"):
--   close finish  25 - 2.5 per point of final margin (a tie 25, 3 points 17.5, 10+ points 0)
--   comeback      1.5 per point of the winner's biggest deficit, up to 25 (17+ down);
--                 a tie counts the biggest deficit either team erased
--   late drama    8 x the 4th quarter and overtime win-probability travel (sum of
--                 nflverse vegas_wpa swings, either way), up to 25
--   yardage       1 per 15 combined scrimmage yards over 600, up to 15 (825+)
--   overtime      10
-- The week's highest score is its game of the week (ties: earlier game_id).
--
-- Also built here:
--   game_recap_moments   each game's 4 plays with the biggest win-probability
--                        swing (4.5+ points, like 44_big_moments.sql), from
--                        scrimmage plays and field goals
--   game_recap_players   each game's leaders (passing, rushing, receiving) and
--                        breakout games: 100+ scrimmage yards (or 300+ passing),
--                        50+ (75+) over the player's average since the start of
--                        last season, and more than any game he had in that time

CREATE OR REPLACE TABLE game_recap AS
WITH games AS (
    SELECT game_id, season, week, game_type, gameday, team AS home_team, opponent AS away_team,
           team_score AS home_score, opponent_score AS away_score
    FROM stg_team_games
    WHERE is_home AND is_complete
),

pbp AS (      -- every play with a team on offense, the score from the home side
    SELECT p.game_id, p.play_id, p.qtr, p.vegas_wpa,
           CASE WHEN p.posteam = g.home_team THEN p.score_differential ELSE -p.score_differential END AS home_diff
    FROM raw_pbp p JOIN games g USING (game_id)
    WHERE p.posteam IS NOT NULL AND p.score_differential IS NOT NULL
),

flow AS (
    SELECT game_id,
           max(qtr) >= 5                                              AS overtime,
           COALESCE(sum(abs(vegas_wpa)) FILTER (WHERE qtr >= 4), 0)   AS late_wp_travel,
           max(home_diff)                                             AS home_max_lead,
           -min(home_diff)                                            AS away_max_lead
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

yards AS (
    SELECT g.game_id,
           COALESCE(sum(p.yards_gained) FILTER (WHERE p.team = g.home_team), 0) AS home_yards,
           COALESCE(sum(p.yards_gained) FILTER (WHERE p.team = g.away_team), 0) AS away_yards
    FROM games g JOIN stg_plays p USING (game_id)
    GROUP BY g.game_id
),

base AS (
    SELECT g.*,
           CASE WHEN g.home_score > g.away_score THEN g.home_team
                WHEN g.away_score > g.home_score THEN g.away_team END AS winner,
           abs(g.home_score - g.away_score)                         AS margin,
           f.overtime, f.late_wp_travel,
           COALESCE(l.lead_changes, 0)                              AS lead_changes,
           -- the winner's biggest deficit (pre-snap score), or for a tie the biggest either side erased
           greatest(0, CASE WHEN g.home_score > g.away_score THEN f.away_max_lead
                            WHEN g.away_score > g.home_score THEN f.home_max_lead
                            ELSE greatest(f.home_max_lead, f.away_max_lead) END) AS comeback,
           y.home_yards, y.away_yards, y.home_yards + y.away_yards  AS total_yards
    FROM games g
    JOIN flow f USING (game_id)
    LEFT JOIN leads l USING (game_id)
    JOIN yards y USING (game_id)
),

scored AS (
    SELECT *,
           greatest(0, 25 - 2.5 * margin)                    AS close_pts,
           least(25, 1.5 * comeback)                         AS comeback_pts,
           least(25, 8 * late_wp_travel)                     AS late_pts,
           least(15, greatest(0, (total_yards - 600) / 15))  AS yards_pts,
           CASE WHEN overtime THEN 10 ELSE 0 END             AS overtime_pts
    FROM base
)

SELECT s.season, s.week, s.game_type, s.gameday, s.game_id, s.home_team, s.away_team,
       s.home_score, s.away_score, s.winner, s.margin, s.overtime, s.lead_changes, s.comeback,
       s.home_yards, s.away_yards, s.total_yards, s.late_wp_travel,
       s.close_pts, s.comeback_pts, s.late_pts, s.yards_pts, s.overtime_pts,
       s.close_pts + s.comeback_pts + s.late_pts + s.yards_pts + s.overtime_pts AS excitement,
       ROW_NUMBER() OVER (PARTITION BY s.season, s.week
                          ORDER BY s.close_pts + s.comeback_pts + s.late_pts + s.yards_pts + s.overtime_pts DESC,
                                   s.game_id) AS week_rank,
       -- pregame calls: Elo (32-33), the market, W2 (38; backfilled weeks marked)
       p.model_home_win  AS elo_home_win,
       p.model_home_margin AS elo_home_margin,
       p.market_home_win, p.home_line, p.total_line,
       w.w2_home_win, w.w2_home_margin, w.w2_total, w.is_backfill AS w2_backfill
FROM scored s
LEFT JOIN game_predictions p USING (game_id)
LEFT JOIN w2_predictions w USING (game_id);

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
    SELECT p.*, ROW_NUMBER() OVER (PARTITION BY p.game_id ORDER BY abs(p.vegas_wpa) DESC, p.play_id) AS swing_rank
    FROM plays p
    WHERE p.game_id IN (SELECT game_id FROM game_recap) AND abs(p.vegas_wpa) >= 0.045
)

SELECT r.game_id, g.season, g.week, r.play_id, r.swing_rank, r.offense, r.play, r.situation,
       CASE WHEN r.vegas_wpa > 0 THEN r.offense ELSE r.defense END AS helped,  -- the team whose chance went up
       100 * abs(r.vegas_wpa)                                      AS swing
FROM ranked r JOIN game_recap g USING (game_id)
WHERE r.swing_rank <= 4;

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
    WHERE a.game_id IN (SELECT game_id FROM game_recap)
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
           ROW_NUMBER() OVER (PARTITION BY l.game_id ORDER BY l.pass_yards DESC, l.player_id)  AS pass_rank,
           ROW_NUMBER() OVER (PARTITION BY l.game_id ORDER BY l.rush_yards DESC, l.player_id)  AS rush_rank,
           ROW_NUMBER() OVER (PARTITION BY l.game_id ORDER BY l.rec_yards DESC, l.player_id)   AS rec_rank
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
WHERE pass_rank = 1 OR rush_rank = 1 OR rec_rank = 1 OR scrimmage_breakout OR passing_breakout;
