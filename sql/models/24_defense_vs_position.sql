-- defense_vs_position: production each defense allows to wide receivers,
-- tight ends and running backs as pass targets, season to date before each
-- week. One row per season x as_of_week x defense x position.
--
-- Position comes from nflverse's player table (raw_players) for the targeted
-- player; FB counts as RB. Targets with no known position are left out.
-- rank_allowed 1 = allows the MOST EPA per target to that position.
--
-- Adjusted (added Nov 30, 2026): adj_epa_per_target is what the defense
-- allowed per target minus what those same receivers usually get, with every
-- play's EPA capped at +/-3 so one long touchdown or interception can't
-- decide it. A receiver's usual is his EPA per target this season, before the
-- as-of week, against every OTHER defense, blended with 30 targets of the
-- league average for his position (also capped). The defense's total is then
-- blended with 50 targets of zero (league average). adj_rank_allowed 1 = gives
-- up the most over what its receivers usually get.
-- Why: split-half reliability (odd vs even weeks, 2024-26, 96 defense-seasons)
-- is 0.21 raw for WRs, 0.30 adjusted and capped; TEs and RBs are 0.02-0.04
-- either way, which is why only the WR call is graded (31_report_card.sql).

CREATE OR REPLACE TABLE defense_vs_position AS
WITH positions AS (
    SELECT DISTINCT gsis_id,
           CASE WHEN position IN ('RB', 'FB', 'HB') THEN 'RB' ELSE position END AS position
    FROM raw_players
    WHERE position IN ('WR', 'TE', 'RB', 'FB', 'HB')
),

targets AS (
    SELECT w.season, w.as_of_week, w.team AS defense, pos.position, p.receiver_id,
           p.epa, p.yards_gained, p.is_success
    FROM game_windows w
    JOIN stg_plays p ON p.game_id = w.game_id AND p.opponent = w.team
    JOIN positions pos ON pos.gsis_id = p.receiver_id
    WHERE p.is_pass = 1
),

games AS (
    SELECT season, as_of_week, team AS defense, COUNT(*) AS games
    FROM game_windows GROUP BY ALL
),

-- Every target this season with its play's EPA capped at +/-3, by receiver and defense
capped AS (
    SELECT p.season, p.week, p.opponent AS defense, p.receiver_id, pos.position,
           greatest(least(COALESCE(p.epa, 0), 3), -3) AS epa_capped
    FROM stg_plays p
    JOIN positions pos ON pos.gsis_id = p.receiver_id
    WHERE p.is_pass = 1
),

as_of AS (SELECT DISTINCT season, as_of_week FROM game_windows),

league_capped AS (   -- league capped EPA per target by position, before the as-of week
    SELECT a.season, a.as_of_week, c.position, AVG(c.epa_capped) AS lg
    FROM as_of a JOIN capped c ON c.season = a.season AND c.week < a.as_of_week
    GROUP BY ALL
),

receiver_all AS (    -- each receiver before the as-of week, all defenses
    SELECT a.season, a.as_of_week, c.receiver_id, SUM(c.epa_capped) AS s, COUNT(*) AS n
    FROM as_of a JOIN capped c ON c.season = a.season AND c.week < a.as_of_week
    GROUP BY ALL
),

receiver_vs AS (     -- ...and against one defense, to leave it out
    SELECT a.season, a.as_of_week, c.receiver_id, c.defense, SUM(c.epa_capped) AS s, COUNT(*) AS n
    FROM as_of a JOIN capped c ON c.season = a.season AND c.week < a.as_of_week
    GROUP BY ALL
),

adjusted AS (
    SELECT t.season, t.as_of_week, t.defense, t.position,
           SUM(greatest(least(COALESCE(t.epa, 0), 3), -3)
               - (ra.s - COALESCE(rv.s, 0) + 30 * lc.lg) / (ra.n - COALESCE(rv.n, 0) + 30)) AS sum_adj
    FROM targets t
    JOIN receiver_all ra ON ra.season = t.season AND ra.as_of_week = t.as_of_week AND ra.receiver_id = t.receiver_id
    LEFT JOIN receiver_vs rv ON rv.season = t.season AND rv.as_of_week = t.as_of_week
                            AND rv.receiver_id = t.receiver_id AND rv.defense = t.defense
    JOIN league_capped lc ON lc.season = t.season AND lc.as_of_week = t.as_of_week AND lc.position = t.position
    GROUP BY ALL
),

totals AS (
    SELECT t.season, t.as_of_week, t.defense, t.position, g.games,
           COUNT(*)                          AS targets,
           SUM(COALESCE(t.yards_gained, 0))  AS yards,
           SUM(COALESCE(t.epa, 0))           AS sum_epa,
           SUM(COALESCE(t.is_success, 0))    AS successes
    FROM targets t
    JOIN games g USING (season, as_of_week, defense)
    GROUP BY ALL
),

with_adj AS (
    SELECT t.*, a.sum_adj / (t.targets + 50) AS adj_epa_per_target
    FROM totals t JOIN adjusted a USING (season, as_of_week, defense, position)
)

SELECT
    *,
    sum_epa / targets                AS epa_per_target,
    yards * 1.0 / games              AS yards_per_game,
    targets * 1.0 / games            AS targets_per_game,
    RANK() OVER lg_epa               AS rank_allowed,
    RANK() OVER lg_yards             AS yards_rank_allowed,
    RANK() OVER lg_adj               AS adj_rank_allowed,
    COUNT(*) OVER lg                 AS teams,
    SUM(sum_epa) OVER lg / SUM(targets) OVER lg AS league_epa_per_target
FROM with_adj
WINDOW lg       AS (PARTITION BY season, as_of_week, position),
       lg_epa   AS (PARTITION BY season, as_of_week, position ORDER BY sum_epa / targets DESC),
       lg_yards AS (PARTITION BY season, as_of_week, position ORDER BY yards * 1.0 / games DESC),
       lg_adj   AS (PARTITION BY season, as_of_week, position ORDER BY adj_epa_per_target DESC);
