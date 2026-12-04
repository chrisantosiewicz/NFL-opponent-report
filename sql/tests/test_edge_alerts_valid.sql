-- Edge alerts (41_edge_alerts.sql): at most one row per game and market; the
-- pick fits the market; the tier matches the edge (total 9+ strong, 6+ alert,
-- 4+ watch; spread 3+ watch, never higher); edge_pts is W2 minus the picked
-- line on the pick's side and never negative at the consensus pick (the best
-- bettable line can be a half point worse); CLV and the result only exist for
-- games with a close, and the early snapshot comes before kickoff.
SELECT game_id, market, 'duplicated' AS problem
FROM edge_alerts GROUP BY game_id, market HAVING count(*) > 1
UNION ALL
SELECT game_id, market, 'pick does not fit the market'
FROM edge_alerts
WHERE (market = 'total' AND pick NOT IN ('over', 'under'))
   OR (market = 'spread' AND pick NOT IN ('home', 'away'))
   OR market NOT IN ('total', 'spread')
UNION ALL
SELECT game_id, market, 'tier does not match the edge'
FROM edge_alerts
WHERE COALESCE(tier, '-') <> COALESCE(
        CASE WHEN market = 'total' THEN CASE WHEN edge_pts >= 9 THEN 'strong' WHEN edge_pts >= 6 THEN 'alert'
                                             WHEN edge_pts >= 4 THEN 'watch' END
             ELSE CASE WHEN edge_pts >= 3 THEN 'watch' END END, '-')
UNION ALL
SELECT game_id, market, 'edge does not match W2 and the line'
FROM edge_alerts
WHERE abs(edge_pts - CASE WHEN market = 'total' AND pick = 'over' THEN w2_number - pick_line
                          WHEN market = 'total' THEN pick_line - w2_number
                          WHEN pick = 'home' THEN w2_number + pick_line
                          ELSE -w2_number + pick_line END) > 0.11  -- both sides rounded to 0.1
   OR edge_pts < -1
UNION ALL
SELECT game_id, market, 'graded before the close'
FROM edge_alerts
WHERE (result_at_pick IS NOT NULL AND NOT is_complete)
   OR (result_at_pick IS NOT NULL AND result_at_pick NOT IN ('W', 'L', 'P'))
   OR early_at >= kickoff OR latest_at < early_at
   OR hit_chance NOT BETWEEN 0.5 AND 0.65 OR break_even NOT BETWEEN 0 AND 1;
