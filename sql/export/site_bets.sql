-- site_bets: the Trends page (site/bets.html) for one week ->
-- site/data/bets-<season>-week<NN>.json. export_bets() in R/pipeline.R fills
-- {{season}}, {{week}}, {{updated}} and {{path}}; every run rewrites it.
--
-- games   the week's schedule with the current lines and roof, for kickoff
--         times and the game labels on each card
-- picks   W2's moneyline and total pick per game with its stars
--         (39_pick_stars.sql) and the six trend checks behind it
--         (42_pick_trends.sql)
-- props   every prop line pulled this week against the player's season log,
--         with its streak and trend checks (43_prop_streaks.sql)
-- The season record by star level comes from predictions-<season>.json, which
-- the page loads too.
COPY (
    SELECT
        '{{updated}}' AS updated, {{season}} AS season, {{week}} AS week,

        (SELECT list({game_id: p.game_id, gameday: CAST(p.gameday AS VARCHAR), gametime: s.gametime,
                      weekday: s.weekday, home_team: p.home_team, away_team: p.away_team,
                      home_line: p.home_line, total_line: p.total_line,
                      home_moneyline: p.home_moneyline, away_moneyline: p.away_moneyline,
                      roof: wx.roof_class, wind_mph: wx.wind_mph, precip_prob: wx.precip_prob,
                      is_complete: p.is_complete}
                     ORDER BY p.gameday, s.gametime, p.game_id)
         FROM game_predictions p
         LEFT JOIN raw_schedules s USING (game_id)
         LEFT JOIN game_weather wx USING (game_id)
         WHERE p.season = {{season}} AND p.week = {{week}})   AS games,

        (SELECT list({game_id: s.game_id, market: s.market, pick_team: s.pick_team, pick_total: s.pick_total,
                      pick_line: s.pick_line, pick_label: s.pick_label, hit_chance: s.hit_chance,
                      w2_chance: s.w2_chance, market_chance: s.market_chance,
                      price: s.price, break_even: s.break_even, edge: s.edge, gap: s.gap,
                      w2_total: round(s.w2_total, 1), w2_home_margin: round(s.w2_home_margin, 1),
                      stars: s.stars, reasons: s.reasons,
                      trends: (SELECT list({trend: t.trend, label: t.label, lean: t.lean} ORDER BY t.trend_no)
                               FROM pick_trends t WHERE t.game_id = s.game_id AND t.market = s.market)}
                     ORDER BY s.stars DESC, s.hit_chance DESC, s.game_id, s.market)
         FROM pick_stars s
         WHERE s.season = {{season}} AND s.week = {{week}} AND NOT s.is_backfill)   AS picks,

        (SELECT list({game_id: game_id, team: team, opponent: opponent, player: player, position: position,
                      market: market, line: line, books: books, fetched_at: fetched_at,
                      streak_side: streak_side, streak: streak,
                      last10_hits: last10_hits, last10_games: last10_games,
                      season_hits: season_hits, season_games: season_games,
                      season_avg: season_avg, projection: projection, projection_side: projection_side,
                      log: log, trends: trends}
                     ORDER BY streak DESC, last10_hits * 1.0 / last10_games DESC, player, market)
         FROM prop_streaks
         WHERE season = {{season}} AND week = {{week}})   AS props
) TO '{{path}}' (FORMAT JSON);
