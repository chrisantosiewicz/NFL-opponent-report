-- big_moments: the plays that swung each graded game the most, shown under
-- the report card and never graded (added Dec 4, 2026). One row per report-
-- card matchup (season x week x team, "team" = the offense that was scouted,
-- "opponent" = we) x offense x rank: each offense's 3 plays with the biggest
-- swing in its chance to win (nflverse's vegas_wpa, which uses the betting
-- line), tagged with the calls on that card whose plays include it
-- (report_card_plays). Only swings that round to 5+ percentage points count
-- (4.5 and up, so a close call like +4.8 makes it; changed Dec 4, 2026), so a
-- blowout may show fewer than 3 or none (weeks 1-12 of 2026: the 3rd-biggest swing per
-- offense was under 5 points 30% of the time; median 6.8). EPA still decides
-- every verdict; this only shows when the plays happened. Plays nflverse gives
-- no win probability are left out.
-- Each call also gets its best moment: the play among the ones it was graded
-- on that swung our chance to win up the most, 4.5+ points (best_for_calls),
-- so a close call like Carlson's +4.8 catch (week 12, 2026) shows under the
-- tight-end call even when bigger plays fill the strip (added Dec 4, 2026).
-- in_strip marks each offense's top 3. One row per card x play kept.
-- See _shared/definitions.md, "Big moments".

CREATE OR REPLACE TABLE big_moments AS
WITH
m AS (
    SELECT DISTINCT r.season, r.week, r.team, r.opponent, g.game_id
    FROM report_card r JOIN stg_team_games g USING (season, week, team)
),

ranked AS (
    SELECT m.season, m.week, m.team, m.opponent, p.game_id, p.play_id, p.team AS offense,
           p.qtr, p.clock, p.down, p.ydstogo, p.score_differential, p.yards_gained, p.epa, p.vegas_wpa,
           100 * CASE WHEN p.team = m.opponent THEN p.vegas_wpa ELSE -p.vegas_wpa END AS our_wp_swing,
           p.passer_name, p.receiver_name, p.rusher_name, p.is_pass, p.is_complete, p.is_pass_td, p.is_rush_td,
           p.is_interception, p.is_fumble_lost, p.is_sack, p.is_scramble,
           ROW_NUMBER() OVER (PARTITION BY m.season, m.week, m.team, p.team
                              ORDER BY abs(p.vegas_wpa) DESC, p.play_id) AS swing_rank
    FROM m JOIN stg_plays p ON p.game_id = m.game_id
    WHERE abs(p.vegas_wpa) >= 0.045
),

on_call AS (  -- every kept play x the calls on this card graded on it
    SELECT t.season, t.week, t.team, t.play_id, t.our_wp_swing, r.call_no, r.call, r.verdict
    FROM ranked t
    JOIN report_card_plays rp ON rp.season = t.season AND rp.week = t.week AND rp.team = t.team
                             AND rp.game_id = t.game_id AND rp.play_id = t.play_id
    JOIN report_card r ON r.season = rp.season AND r.week = rp.week AND r.team = rp.team AND r.call_no = rp.call_no
),

best AS (     -- each call's play that swung our chance up the most
    SELECT season, week, team, call_no, arg_max(play_id, our_wp_swing) AS play_id
    FROM on_call WHERE our_wp_swing >= 4.5
    GROUP BY ALL
),

keep AS (
    SELECT t.*, t.swing_rank <= 3 AS in_strip,
           COALESCE((SELECT list(b.call_no ORDER BY b.call_no) FROM best b
                     WHERE b.season = t.season AND b.week = t.week AND b.team = t.team AND b.play_id = t.play_id), []) AS best_for_calls
    FROM ranked t
),

tagged AS (
    SELECT season, week, team, play_id,
           list({n: call_no, call: call, verdict: verdict} ORDER BY call_no) AS calls
    FROM on_call GROUP BY ALL
)

SELECT t.season, t.week, t.team, t.opponent, t.game_id, t.play_id, t.offense, t.swing_rank, t.in_strip, t.best_for_calls,
       t.qtr, t.clock, t.down, t.ydstogo, t.score_differential, t.yards_gained, t.epa, t.vegas_wpa, t.our_wp_swing,
       concat(
           CASE WHEN t.is_sack = 1 THEN concat(t.passer_name, ' sacked')
                WHEN t.is_interception = 1 THEN concat(t.passer_name, ' intercepted', COALESCE(concat(' throwing to ', t.receiver_name), ''))
                WHEN t.is_scramble = 1 THEN concat(t.passer_name, ' scramble')
                WHEN t.is_pass = 1 AND t.is_complete = 1 THEN concat(t.passer_name, ' to ', COALESCE(t.receiver_name, 'a receiver'))
                WHEN t.is_pass = 1 THEN concat(t.passer_name, ' incomplete', COALESCE(concat(' to ', t.receiver_name), ''))
                ELSE concat(COALESCE(t.rusher_name, 'Run'), ' run') END,
           CASE WHEN t.is_interception = 1 OR (t.is_pass = 1 AND t.is_complete = 0 AND t.is_sack = 0 AND t.is_scramble = 0) THEN ''
                ELSE concat(', ', CAST(t.yards_gained AS INTEGER), CASE WHEN abs(t.yards_gained) = 1 THEN ' yard' ELSE ' yards' END) END,
           CASE WHEN t.is_pass_td = 1 OR t.is_rush_td = 1 THEN ', touchdown' ELSE '' END,
           CASE WHEN t.is_fumble_lost = 1 THEN ', fumble lost' ELSE '' END) AS play,
       concat(CASE WHEN t.qtr >= 5 THEN 'OT' ELSE concat('Q', CAST(t.qtr AS INTEGER)) END, ' ', regexp_replace(COALESCE(t.clock, ''), '^0', ''),
              ', ', note_ord(CAST(t.down AS INTEGER)), ' & ', CAST(t.ydstogo AS INTEGER), ', ',
              CASE WHEN t.score_differential > 0 THEN concat('up ', CAST(t.score_differential AS INTEGER))
                   WHEN t.score_differential < 0 THEN concat('down ', CAST(-t.score_differential AS INTEGER))
                   ELSE 'tied' END) AS situation,
       COALESCE(g.calls, []) AS calls
FROM keep t
LEFT JOIN tagged g USING (season, week, team, play_id)
WHERE t.in_strip OR len(t.best_for_calls) > 0;
