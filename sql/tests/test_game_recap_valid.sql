-- Game recap: every completed game once, one game of the week per week, an
-- excitement score in 0-100 that is the sum of its parts, at most 4 moments
-- per game (each 4.5+ points, helping a team in the game), and every player
-- row is a leader or a breakout that meets the rule (_shared/definitions.md, "Game recap").
SELECT game_id, 'completed game missing or doubled' AS problem
FROM (SELECT game_id FROM stg_team_games WHERE is_home AND is_complete
      EXCEPT ALL SELECT game_id FROM game_recap)
UNION ALL
SELECT game_id, 'game in the recap twice or not completed'
FROM (SELECT game_id FROM game_recap
      EXCEPT ALL SELECT game_id FROM stg_team_games WHERE is_home AND is_complete)
UNION ALL
SELECT concat(season, ' week ', week), 'not exactly one game of the week'
FROM game_recap GROUP BY season, week HAVING COUNT(*) FILTER (WHERE week_rank = 1) <> 1
UNION ALL
SELECT game_id, 'excitement out of range or not the sum of its parts'
FROM game_recap
WHERE excitement IS NULL OR excitement < 0 OR excitement > 100
   OR abs(excitement - (close_pts + comeback_pts + late_pts + yards_pts + overtime_pts)) > 1e-9
   OR close_pts > 25 OR comeback_pts > 25 OR late_pts > 25 OR yards_pts > 15 OR overtime_pts NOT IN (0, 10)
UNION ALL
SELECT game_id, 'winner does not match the score'
FROM game_recap
WHERE (home_score > away_score AND winner IS DISTINCT FROM home_team)
   OR (away_score > home_score AND winner IS DISTINCT FROM away_team)
   OR (home_score = away_score AND winner IS NOT NULL)
UNION ALL
SELECT game_id, 'more than 4 moments'
FROM game_recap_moments GROUP BY game_id HAVING COUNT(*) > 4
UNION ALL
SELECT m.game_id, 'moment under 4.5 points, with no line, or helping a team not in the game'
FROM game_recap_moments m JOIN game_recap g USING (game_id)
WHERE m.swing < 4.5 OR m.play IS NULL OR m.situation IS NULL OR m.play LIKE '%NULL%'
   OR m.helped NOT IN (g.home_team, g.away_team) OR m.offense NOT IN (g.home_team, g.away_team)
UNION ALL
SELECT p.game_id, concat(p.name, ': team not in the game')
FROM game_recap_players p JOIN game_recap g USING (game_id)
WHERE p.team NOT IN (g.home_team, g.away_team)
UNION ALL
SELECT game_id, concat(name, ': breakout that misses the rule')
FROM game_recap_players
WHERE is_breakout
  AND NOT (scrimmage_yards >= 100 AND scrimmage_yards >= avg_scrimmage + 50 AND scrimmage_yards > best_scrimmage)
  AND NOT (pass_yards >= 300 AND pass_yards >= avg_pass + 75 AND pass_yards > best_pass)
UNION ALL
SELECT game_id, concat(name, ': neither a leader nor a breakout')
FROM game_recap_players
WHERE NOT (leads_passing OR leads_rushing OR leads_receiving OR is_breakout)
UNION ALL
SELECT game_id, 'not exactly one leader per stat'
FROM game_recap_players GROUP BY game_id
HAVING COUNT(*) FILTER (WHERE leads_passing) <> 1 OR COUNT(*) FILTER (WHERE leads_rushing) <> 1
    OR COUNT(*) FILTER (WHERE leads_receiving) <> 1;
