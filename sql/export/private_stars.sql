-- private_stars: the week's star picks (39_pick_stars.sql) and prop leans
-- (40_prop_stars.sql) -> records/stars-<season>-week<NN>.json. Kept outside
-- site/ (not on the live page) while the stars are tested; see
-- _shared/definitions.md, "Pick stars". Rewritten on every run for the week.
COPY (
    SELECT
        '{{updated}}' AS updated, {{season}} AS season, {{week}} AS week,
        -- W2's moneyline and total picks, 1-5 stars, for each game (39_pick_stars.sql).
        (SELECT list({game_id: game_id, market: market, pick_team: pick_team,
                      pick_total: pick_total, pick_line: pick_line, pick_label: pick_label,
                      hit_chance: hit_chance, price: price, break_even: break_even, edge: edge,
                      gap: gap, edge_pts: edge_pts, hit_pts: hit_pts,
                      support_pts: support_pts, risk_pts: risk_pts, qb_news_change: qb_news_change,
                      points: points, stars: stars, reasons: reasons}
                     ORDER BY stars DESC NULLS LAST, gap DESC, game_id, market)
         FROM pick_stars
         WHERE season = {{season}} AND week = {{week}} AND NOT is_backfill)   AS picks,

        -- An unrated lean on each player prop line pulled this week (40_prop_stars.sql).
        (SELECT list({game_id: game_id, team: team, player: player, position: position,
                      market: market, line: line, books: books, fetched_at: fetched_at,
                      pick: pick, pick_label: pick_label, season_avg: season_avg,
                      last4_avg: last4_avg, projection: projection,
                      gap_pts: gap_pts, agree_pts: agree_pts, support_pts: support_pts,
                      risk_pts: risk_pts, points: points, stars: stars, reasons: reasons}
                     ORDER BY points DESC, gap_share DESC, game_id, player, market)
         FROM prop_stars
         WHERE season = {{season}} AND week = {{week}})   AS prop_picks
) TO '{{path}}' (FORMAT JSON);
