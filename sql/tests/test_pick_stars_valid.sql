-- Pick stars (39_pick_stars.sql): every W2 game with a total line and
-- moneylines has exactly one moneyline and one total row. Stars blend edge and
-- hit chance: each part in range, 1 star when there is no positive edge or a
-- starting QB is out, otherwise stars = 1 + points, 1 to 5. The pick is one of
-- the game's teams (moneyline) or over/under (total), the hit chance is at
-- least 50%, and edge = hit chance - break-even.
WITH expected AS (
    SELECT w.game_id FROM w2_predictions w
    JOIN game_predictions p USING (game_id)
    WHERE p.total_line IS NOT NULL AND p.market_home_win IS NOT NULL
)
SELECT e.game_id, m.market, 'missing or duplicated' AS problem
FROM expected e
CROSS JOIN (VALUES ('moneyline'), ('total')) m(market)
LEFT JOIN (SELECT game_id, market, count(*) AS n FROM pick_stars GROUP BY ALL) s
  ON s.game_id = e.game_id AND s.market = m.market
WHERE COALESCE(s.n, 0) <> 1
UNION ALL
SELECT game_id, market, 'part out of range or stars wrong'
FROM pick_stars
WHERE edge_pts NOT BETWEEN 0 AND 3 OR hit_pts NOT BETWEEN 0 AND 2
   OR support_pts NOT BETWEEN 0 AND 1 OR risk_pts NOT BETWEEN -1 AND 0
   OR points <> edge_pts + hit_pts + support_pts + risk_pts
   OR stars IS NULL OR stars NOT BETWEEN 1 AND 5
   -- edge is stored rounded to 0.001, so a stored 0.000 can be a tiny positive edge
   OR (edge < 0 AND stars <> 1)
   OR (edge < 0 AND points <> 0)
   OR (stars > 1 AND stars <> least(1 + points, 5))
UNION ALL
SELECT game_id, market, 'edge does not match hit chance and price'
FROM pick_stars
WHERE edge IS NULL OR break_even IS NULL OR abs(edge - (hit_chance - break_even)) > 0.002
UNION ALL
SELECT game_id, market, 'pick not in game'
FROM pick_stars
WHERE (market = 'moneyline' AND (pick_team IS NULL OR pick_team NOT IN (home_team, away_team) OR pick_total IS NOT NULL))
   OR (market = 'total' AND (pick_total NOT IN ('over', 'under') OR pick_team IS NOT NULL OR pick_line IS NULL))
   OR pick_label IS NULL OR hit_chance IS NULL OR hit_chance < 0.5 OR hit_chance > 1;
