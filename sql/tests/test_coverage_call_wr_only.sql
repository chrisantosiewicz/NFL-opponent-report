-- The soft-coverage call (call 12) is only made for wide receivers, for one of
-- the 5 softest defenses on receiver-adjusted EPA, with 50+ WR targets
-- (Nov 30, 2026). Locked calls from before the change are exempt. Every
-- defense_vs_position row has an adjusted value and rank.
SELECT c.season, c.week, c.team, 'call 12 breaks the WR / top-5 rule' AS problem
FROM report_card_pregame_fresh c
LEFT JOIN defense_vs_position v
  ON v.season = c.season AND v.as_of_week = c.week AND v.defense = c.team AND v.position = 'WR'
WHERE c.call_no = 12 AND c.week > 1
  AND (c.p_bucket <> 'WR' OR v.adj_rank_allowed > 5 OR v.targets < 50 OR c.week BETWEEN 2 AND 4)
UNION ALL
SELECT season, as_of_week, defense, 'missing adjusted coverage'
FROM defense_vs_position
WHERE adj_epa_per_target IS NULL OR adj_rank_allowed IS NULL OR adj_rank_allowed > teams;
