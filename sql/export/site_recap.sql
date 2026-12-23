-- site_recap: every completed game of a season for the Game recap page
-- (site/recap.html), as one JSON object. export_recap() in R/pipeline.R fills
-- {{season}}, {{updated}} and {{path}}. Built from 45_game_recap.sql.

COPY (
    SELECT
        {{season}}   AS season,
        '{{updated}}' AS updated,
        (SELECT list({team: team, name: team_name, nick: team_nick, color: color_primary, logo: logo_url} ORDER BY team)
         FROM dim_team) AS teams,
        (SELECT list({
                    week: g.week, game_id: g.game_id, game_type: g.game_type, gameday: CAST(g.gameday AS VARCHAR),
                    home: g.home_team, away: g.away_team, home_score: g.home_score, away_score: g.away_score,
                    winner: g.winner, margin: g.margin, overtime: g.overtime, lead_changes: g.lead_changes,
                    comeback: g.comeback, home_yards: CAST(g.home_yards AS INTEGER), away_yards: CAST(g.away_yards AS INTEGER),
                    total_yards: CAST(g.total_yards AS INTEGER),
                    late_scores: g.late_scores, explosive_plays: g.explosive_plays, huge_plays: g.huge_plays,
                    takeaways: g.takeaways, touchdowns: g.touchdowns, non_offense_tds: g.non_offense_tds,
                    punts: g.punts, breakouts: g.breakouts,
                    thrill: round(g.thrill, 1), week_rank: g.week_rank, game_of_week: g.week_rank = 1,
                    points: {fireworks: round(g.fireworks_pts, 1), clutch: round(g.clutch_pts, 1),
                             comeback: round(g.comeback_pts, 1), seesaw: round(g.seesaw_pts, 1),
                             stars: round(g.stars_pts, 1), overtime: g.overtime_pts, dead_air: round(g.dead_air_pts, 1)},
                    market_home_win: round(g.market_home_win, 4), home_line: g.home_line, total_line: g.total_line,
                    w2_home_win: round(g.w2_home_win, 4), w2_home_margin: round(g.w2_home_margin, 1),
                    w2_total: round(g.w2_total, 1), w2_backfill: g.w2_backfill,
                    moments: (SELECT COALESCE(list({offense: m.offense, play: m.play, situation: m.situation,
                                                    helped: m.helped, swing: round(m.swing, 1), top: m.in_game_top,
                                                    team_rank: m.team_rank} ORDER BY m.swing_rank), [])
                              FROM game_recap_moments m WHERE m.game_id = g.game_id),
                    players: (SELECT COALESCE(list({team: p.team, name: p.name, position: p.position,
                                                    completions: p.completions, pass_yards: CAST(p.pass_yards AS INTEGER), pass_td: p.pass_td,
                                                    carries: p.carries, rush_yards: CAST(p.rush_yards AS INTEGER), rush_td: p.rush_td,
                                                    receptions: p.receptions, targets: p.targets, rec_yards: CAST(p.rec_yards AS INTEGER), rec_td: p.rec_td,
                                                    scrimmage_yards: CAST(p.scrimmage_yards AS INTEGER),
                                                    leads: list_filter([CASE WHEN p.leads_passing THEN 'passing' END,
                                                                        CASE WHEN p.leads_rushing THEN 'rushing' END,
                                                                        CASE WHEN p.leads_receiving THEN 'receiving' END], lambda x: x IS NOT NULL),
                                                    breakout: p.is_breakout, breakout_over: round(p.breakout_over, 0),
                                                    prior_games: p.prior_games, avg_scrimmage: round(p.avg_scrimmage, 0),
                                                    best_scrimmage: CAST(p.best_scrimmage AS INTEGER),
                                                    avg_pass: round(p.avg_pass, 0), best_pass: CAST(p.best_pass AS INTEGER)}
                                                   ORDER BY p.is_breakout DESC, p.breakout_over DESC NULLS LAST, p.scrimmage_yards + p.pass_yards DESC), [])
                              FROM game_recap_players p WHERE p.game_id = g.game_id)
                } ORDER BY g.week DESC, g.week_rank)
         FROM game_recap g WHERE g.season = {{season}}) AS games
) TO '{{path}}' (FORMAT JSON);
