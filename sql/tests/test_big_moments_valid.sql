-- Big moments: at most 3 per offense on each card, each a swing that rounds to 5+ points (4.5+)
-- in win probability by one of the game's two offenses, with a play line and
-- a situation; every tagged call is a call on that card.
SELECT season, week, team, offense, 'more than 3 for an offense' AS problem
FROM big_moments GROUP BY ALL HAVING COUNT(*) > 3
UNION ALL
SELECT season, week, team, offense, 'swing under 4.5 points or missing'
FROM big_moments WHERE abs(our_wp_swing) < 4.5 OR our_wp_swing IS NULL
UNION ALL
SELECT season, week, team, offense, 'offense not in the game'
FROM big_moments WHERE offense NOT IN (team, opponent)
UNION ALL
SELECT season, week, team, offense, 'no play line or situation'
FROM big_moments WHERE play IS NULL OR situation IS NULL OR play LIKE '%NULL%'
UNION ALL
SELECT b.season, b.week, b.team, b.offense, 'tagged a call not on the card'
FROM (SELECT season, week, team, offense, unnest(calls) AS c FROM big_moments) b
WHERE NOT EXISTS (SELECT 1 FROM report_card r WHERE r.season = b.season AND r.week = b.week
                  AND r.team = b.team AND r.call_no = b.c.n);
