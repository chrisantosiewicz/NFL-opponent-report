-- private_edge_alerts: every edge alert of the season (41_edge_alerts.sql) with
-- where its line went and how it did -> records/edge-alerts-<season>.json. Kept
-- outside site/ (not on the live page) while the alerts are tested, like the
-- star picks; see _shared/definitions.md, "Edge alerts". Rewritten every run.
COPY (
    SELECT
        '{{updated}}' AS updated, {{season}} AS season,
        -- Graded record by market and tier: CLV and W/L/P at the early line.
        (SELECT list({market: market, tier: tier, n: n, beat_close: beat_close, lost_close: lost_close,
                      avg_clv: avg_clv, w: w, l: l, p: p} ORDER BY market DESC, tier)
         FROM (SELECT market, tier, count(*) AS n,
                      count(*) FILTER (WHERE clv_pts > 0) AS beat_close,
                      count(*) FILTER (WHERE clv_pts < 0) AS lost_close,
                      round(avg(clv_pts), 2) AS avg_clv,
                      count(*) FILTER (WHERE result_at_pick = 'W') AS w,
                      count(*) FILTER (WHERE result_at_pick = 'L') AS l,
                      count(*) FILTER (WHERE result_at_pick = 'P') AS p
               FROM edge_alerts
               WHERE season = {{season}} AND tier IS NOT NULL AND is_complete
               GROUP BY ALL))                                               AS record,
        (SELECT list({week: week, game_id: game_id, kickoff: strftime(kickoff, '%Y-%m-%d %H:%M UTC'),
                      market: market, pick: pick, pick_label: pick_label, tier: tier,
                      early_at: strftime(early_at, '%Y-%m-%d %H:%M UTC'), early_consensus: early_consensus,
                      pick_line: pick_line, price: price, book: book, w2_number: w2_number,
                      w2_has_qb: w2_has_qb, edge_pts: edge_pts, hit_chance: hit_chance,
                      break_even: break_even, edge_vs_price: edge_vs_price,
                      latest_at: strftime(latest_at, '%Y-%m-%d %H:%M UTC'), latest_line: latest_line,
                      latest_price: latest_price, edge_now_pts: edge_now_pts, snapshots: snapshots,
                      close_line: close_line, clv_pts: clv_pts, result: result_at_pick,
                      qb_caution: qb_caution, reasons: reasons}
                     ORDER BY week, kickoff, game_id, market DESC)
         FROM edge_alerts WHERE season = {{season}})                         AS alerts
) TO '{{path}}' (FORMAT JSON);
