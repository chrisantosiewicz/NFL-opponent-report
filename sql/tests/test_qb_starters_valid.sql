-- QB news rows (config/qb_starters.csv, the laptop's _tools/qb_news.py) name a team
-- that plays that season and week, hold one row per season x week x team, use a
-- known status, and a confirmed or expected row has a starter and an https source.
SELECT n.season, n.week, n.team, 'team has no game that week' AS problem
FROM raw_qb_starters n
WHERE NOT EXISTS (SELECT 1 FROM raw_schedules s
                  WHERE CAST(s.season AS INTEGER) = n.season AND CAST(s.week AS INTEGER) = n.week
                    AND n.team IN (s.home_team, s.away_team))
UNION ALL
SELECT season, week, team, 'more than one row' FROM raw_qb_starters GROUP BY ALL HAVING count(*) > 1
UNION ALL
SELECT season, week, team, 'status not confirmed, expected or unclear'
FROM raw_qb_starters WHERE status IS NULL OR status NOT IN ('confirmed', 'expected', 'unclear')
UNION ALL
SELECT season, week, team, 'confirmed or expected without a starter or an https source'
FROM raw_qb_starters
WHERE status IN ('confirmed', 'expected')
  AND (nullif(trim(starter), '') IS NULL OR source_url IS NULL OR NOT starts_with(source_url, 'https://'));
