-- stg_plays: one row per real scrimmage play (pass or run), with the situation
-- flags every downstream model uses. Definitions live in the README; change them
-- here and nowhere else.
--
-- Source: raw_pbp (nflverse play-by-play, written by R/load_data.R)

CREATE OR REPLACE TABLE stg_plays AS
WITH scrimmage AS (
    SELECT *
    FROM raw_pbp
    WHERE play_type IN ('pass', 'run')  -- drops no_play (penalties), kicks, kneels, spikes
      AND down IS NOT NULL              -- drops two-point conversions
      AND posteam IS NOT NULL
)

SELECT
    game_id,
    play_id,
    season,
    season_type,
    week,
    posteam                        AS team,
    defteam                        AS opponent,

    -- nflverse "pass" = dropback: sacks and scrambles count as passes,
    -- which matches how xpass (expected dropback rate) is defined.
    CAST(pass AS INTEGER)          AS is_pass,
    1 - CAST(pass AS INTEGER)      AS is_run,
    CAST(shotgun AS INTEGER)       AS is_shotgun,
    CAST(no_huddle AS INTEGER)     AS is_no_huddle,

    down,
    ydstogo,
    yardline_100,
    half_seconds_remaining,
    score_differential,
    wp,
    xpass,
    epa,
    -- EPA up to a receiver's lost fumble after the catch: the play's value
    -- before the ball came out. Equals epa on every other play. The report
    -- card grades on it (see _shared/definitions.md, "Fumbles after the catch").
    COALESCE(qb_epa, epa)          AS epa_before_fumble,
    CAST(success AS INTEGER)       AS is_success,
    passer_id,                     -- gsis ids, for the trade check
    rusher_id,
    receiver_id,
    air_yards,                     -- for deep targets in receiver_targets
    yards_gained,                  -- for production allowed by position
    CAST(COALESCE(complete_pass, 0) AS INTEGER)  AS is_complete,     -- player trends
    CAST(COALESCE(pass_touchdown, 0) AS INTEGER) AS is_pass_td,
    CAST(COALESCE(rush_touchdown, 0) AS INTEGER) AS is_rush_td,
    run_location,                  -- left / middle / right (runs, incl. scrambles)
    run_gap,                       -- end / tackle / guard; NULL when middle
    pass_location,                 -- left / middle / right (aimed passes only)
    pass_length,                   -- short / deep (deep = 15+ air yards)

    -- For the report card's big moments (44_big_moments.sql): the swing in
    -- the offense's chance to win (nflverse's model with the betting line)
    -- and what the play was. Never graded.
    vegas_wpa,
    qtr,
    "time"                         AS clock,
    passer_player_name             AS passer_name,
    receiver_player_name           AS receiver_name,
    rusher_player_name             AS rusher_name,
    CAST(COALESCE(interception, 0) AS INTEGER) AS is_interception,
    CAST(COALESCE(fumble_lost, 0) AS INTEGER)  AS is_fumble_lost,
    CAST(COALESCE(sack, 0) AS INTEGER)         AS is_sack,
    CAST(COALESCE(qb_scramble, 0) AS INTEGER)  AS is_scramble,

    -- Situation flags
    down IN (1, 2)                 AS is_early_down,
    CASE
        WHEN down <> 3     THEN NULL
        WHEN ydstogo <= 3  THEN 'short'
        WHEN ydstogo <= 6  THEN 'medium'
        ELSE                    'long'
    END                            AS third_down_distance,
    yardline_100 <= 20             AS is_red_zone,
    half_seconds_remaining <= 120  AS is_two_minute,
    score_differential <= -8       AS is_trailing_8plus,
    wp BETWEEN 0.05 AND 0.95       AS is_neutral_wp
FROM scrimmage;
