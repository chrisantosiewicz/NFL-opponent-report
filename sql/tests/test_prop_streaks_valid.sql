-- Prop streaks (43_prop_streaks.sql): the streak is at least 1 and no longer
-- than his season, every game in it is on the streak's side of the line, the
-- game just before it (if any) is not, last-10 and season counts are in range,
-- the log has one entry per game, and each card has the 6 trends with a valid lean.
WITH s AS (
    SELECT *, list_transform(log, lambda x: CASE WHEN x.value > line THEN 'over' WHEN x.value < line THEN 'under' ELSE 'push' END) AS sides
    FROM prop_streaks
)
SELECT game_id, player, market, 'streak out of range or wrong' AS problem
FROM s
WHERE streak < 1 OR streak > season_games OR len(log) <> season_games
   OR len(list_filter(sides[len(sides) - streak + 1:], lambda x: x <> streak_side)) > 0
   OR (streak < len(sides) AND sides[len(sides) - streak] = streak_side)
UNION ALL
SELECT game_id, player, market, 'counts out of range'
FROM prop_streaks
WHERE last10_games NOT BETWEEN 1 AND 10 OR last10_hits NOT BETWEEN 0 AND last10_games
   OR season_hits NOT BETWEEN streak AND season_games OR last10_hits < least(streak, 10)
UNION ALL
SELECT game_id, player, market, 'trends missing or bad lean'
FROM prop_streaks
WHERE len(trends) <> 6
   OR len(list_filter(trends, lambda t: t.lean NOT IN ('agree', 'against', 'none') OR t.label IS NULL)) > 0
