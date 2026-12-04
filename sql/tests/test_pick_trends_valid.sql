-- Trend alignment (42_pick_trends.sql): every live W2 pick has exactly
-- trends 1-6, each with a label and a lean of agree / against / none. A total's
-- model trend always agrees (the pick is W2's side), and its edge trend agrees
-- exactly when the pick is 6+ points off the line.
SELECT s.game_id, s.market, 'missing or extra trends' AS problem
FROM pick_stars s
LEFT JOIN (SELECT game_id, market, count(*) AS n, count(DISTINCT trend_no) AS k, min(trend_no) AS lo, max(trend_no) AS hi
           FROM pick_trends GROUP BY ALL) t USING (game_id, market)
WHERE NOT s.is_backfill AND (COALESCE(t.n, 0) <> 6 OR t.k <> 6 OR t.lo <> 1 OR t.hi <> 6)
UNION ALL
SELECT game_id, market, 'bad lean or empty label'
FROM pick_trends
WHERE lean NOT IN ('agree', 'against', 'none') OR lean IS NULL OR label IS NULL OR label = ''
UNION ALL
SELECT t.game_id, t.market, 'total model or edge trend wrong'
FROM pick_trends t
JOIN pick_stars s USING (game_id, market)
WHERE t.market = 'total' AND NOT s.is_backfill
  AND ((t.trend = 'model' AND t.lean <> 'agree')
    OR (t.trend = 'edge' AND (t.lean = 'agree') <> (s.gap >= 6)))
