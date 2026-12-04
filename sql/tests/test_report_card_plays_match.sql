-- report_card_plays lists the same plays the report card graded: for the calls
-- whose "What happened" states a play count (early-down runs and dropbacks,
-- their early-down run and pass defense, the position they cover worst,
-- red-zone throws), the count of listed plays matches it. Catches the filters
-- in report_card_plays drifting from the graders in 31_report_card.sql.
WITH stated AS (
    SELECT season, week, team, call_no,
           TRY_CAST(CASE WHEN call_no IN (2, 3, 10, 11) THEN regexp_extract(happened, 'per play on (\d+)', 1)
                     ELSE regexp_extract(happened, '^(\d+) (target|dropback)', 1) END AS INTEGER) AS n
    FROM report_card
    WHERE call_no IN (2, 3, 10, 11, 12, 14) AND happened NOT LIKE 'New QB%'
),
listed AS (SELECT season, week, team, call_no, COUNT(*) AS n FROM report_card_plays GROUP BY ALL)
SELECT s.season, s.week, s.team, s.call_no, s.n AS stated, COALESCE(l.n, 0) AS listed
FROM stated s LEFT JOIN listed l USING (season, week, team, call_no)
WHERE s.n IS NOT NULL AND s.n <> COALESCE(l.n, 0);
