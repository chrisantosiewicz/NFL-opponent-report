-- draft_notes: a first draft of the staff notes for every matchup, written as
-- how to stop their offense, how to attack their defense, and "what to look
-- for" on both sides, from the same tested tables the
-- report uses. One row per season x week x team (the offense being scouted)
-- x line. `opponent` is the team that plays them that week ("we" in the text).
--
-- Inputs, all as of the week (games before it only):
--   tendency_ranks   early-down identity, efficiency, 3rd down, 2-minute
--   formation_tells  what under center / shotgun says on early downs
--   top_target       their most-targeted receiver and where he gets the ball
--   defense_splits   their defense: EPA allowed vs run and pass by down and distance
--   defense_vs_position  production they allow to WR / TE / RB targets
--   play_direction   where they run and throw, and where they get run and thrown on
--   team_yards       rushing and passing yards per game, gained and allowed
--   trade_impact     key players who joined or left either team before the game
--
-- The wording is a template. It is meant to be edited: save an edited copy as
-- site/notes/<season>-week<NN>-<TEAM>.md and the live page shows that instead.
--
-- kind: 'h' heading, 'p' paragraph, 'li' bullet. line orders them.

CREATE OR REPLACE MACRO note_ord(n) AS
    CAST(n AS VARCHAR) || CASE WHEN n % 100 IN (11, 12, 13) THEN 'th'
                               WHEN n % 10 = 1 THEN 'st' WHEN n % 10 = 2 THEN 'nd'
                               WHEN n % 10 = 3 THEN 'rd' ELSE 'th' END;
CREATE OR REPLACE MACRO note_pct(x) AS CAST(CAST(round(100 * x) AS INTEGER) AS VARCHAR) || '%';
CREATE OR REPLACE MACRO note_epa(x) AS
    CASE WHEN round(x, 2) >= 0 THEN '+' ELSE '−' END || printf('%.2f', abs(round(x, 2)));
CREATE OR REPLACE MACRO note_day(d) AS strftime(CAST(d AS DATE), '%b %-d');
CREATE OR REPLACE MACRO note_sit(s) AS CASE s
    WHEN 'third_1_6' THEN 'on 3rd & 1-6'          WHEN 'third_long' THEN 'on 3rd & 7+'
    WHEN 'third_down' THEN 'on 3rd down'          WHEN 'early_down' THEN 'on early downs'
    WHEN 'red_zone' THEN 'in the red zone'        WHEN 'two_minute' THEN 'in the 2-minute drill'
    WHEN 'trailing_8plus' THEN 'when trailing by 8+'
    WHEN 'deep' THEN 'on throws 20+ yards downfield' ELSE s END;
CREATE OR REPLACE MACRO note_metric(m) AS CASE m
    WHEN 'proe' THEN 'pass rate over expected' WHEN 'shotgun_rate' THEN 'shotgun rate'
    WHEN 'epa_play' THEN 'EPA per play' WHEN 'pass_rate' THEN 'pass rate' ELSE m END;
CREATE OR REPLACE MACRO note_value(m, x) AS CASE
    WHEN m LIKE 'epa%' THEN note_epa(x)
    WHEN m = 'proe' THEN CASE WHEN round(100 * x) >= 0 THEN '+' ELSE '−' END
                         || CAST(CAST(abs(round(100 * x)) AS INTEGER) AS VARCHAR) || ' pts'
    ELSE note_pct(x) END;

CREATE OR REPLACE MACRO note_most(r, n) AS CASE
    WHEN r = 1 THEN 'the most' WHEN r = n THEN 'the fewest'
    WHEN r <= n / 2 THEN note_ord(r) || '-most' ELSE note_ord(n - r + 1) || '-fewest' END;
CREATE OR REPLACE MACRO note_pos(p) AS CASE p
    WHEN 'WR' THEN 'wide receivers' WHEN 'TE' THEN 'tight ends' WHEN 'RB' THEN 'running backs' ELSE p END;
CREATE OR REPLACE MACRO note_pos1(p) AS CASE p
    WHEN 'WR' THEN 'wide receiver' WHEN 'TE' THEN 'tight end' WHEN 'RB' THEN 'running back' ELSE p END;

CREATE OR REPLACE MACRO note_bucket(b) AS CASE b
    WHEN 'inside' THEN 'inside' WHEN 'off_tackle' THEN 'off tackle' WHEN 'outside' THEN 'around end'
    WHEN 'left' THEN 'to the left' WHEN 'middle' THEN 'up the middle' WHEN 'right' THEN 'to the right'
    WHEN 'deep' THEN 'deep (15+ air yards)' ELSE replace(b, '_', ' ') END;
CREATE OR REPLACE MACRO note_area(b, most) AS CASE
    WHEN b LIKE '%_outside' THEN split_part(b, '_', 1) || ' outside the hashes, most often ' || split_part(most, '_', 2)
    ELSE replace(b, '_', ' ') END;
CREATE OR REPLACE MACRO note_yds(x) AS printf('%.1f', x);
CREATE OR REPLACE MACRO note_dsit(s) AS CASE s
    WHEN 'early_down' THEN 'On early downs' WHEN 'third_short' THEN 'On 3rd & 1-3'
    WHEN 'third_long' THEN 'On 3rd & 7+' WHEN 'red_zone' THEN 'In the red zone' ELSE s END;

CREATE OR REPLACE TABLE draft_notes AS
WITH
    -- Week 1 reads last season's full year (27_week1_carryover.sql)
    tendency_ranks      AS (FROM with_week1('main.tendency_ranks')),
    formation_tells     AS (FROM with_week1('main.formation_tells')),
    top_target          AS (FROM with_week1('main.top_target')),
    defense_splits      AS (FROM with_week1('main.defense_splits')),
    defense_vs_position AS (FROM with_week1('main.defense_vs_position')),
    team_yards          AS (FROM with_week1('main.team_yards')),
    play_direction      AS (FROM with_week1('main.play_direction')),
    score_splits        AS (FROM with_week1('main.score_splits')),
matchups AS (
    SELECT g.season, g.week, g.team, g.opponent, g.gameday,
           t.team_nick AS nick, o.team_nick AS opp_nick
    FROM stg_team_games g
    JOIN dim_team t ON t.team = g.team
    JOIN dim_team o ON o.team = g.opponent
),

yds AS (   -- yards per game, gained (offense) and allowed (defense)
    SELECT season, as_of_week AS week, team, side, games, rush_yards, rush_ypg, yards_per_carry, rush_rank,
           pass_ypg, pass_ypg_rank, rush_ypg_rank, teams
    FROM team_yards
),

r AS (   -- season-to-date numbers, one column per number the template uses
    SELECT season, as_of_week AS week, team,
        MAX(games) AS games,
        MAX(value)       FILTER (WHERE situation = 'early_down' AND metric = 'proe')         AS ed_proe,
        MAX(league_rank) FILTER (WHERE situation = 'early_down' AND metric = 'proe')         AS ed_proe_rank,
        MAX(pctile)      FILTER (WHERE situation = 'early_down' AND metric = 'proe')         AS ed_proe_pct,
        MAX(pctile)      FILTER (WHERE situation = 'early_down' AND metric = 'shotgun_rate') AS ed_sg_pct,
        MAX(league_rank) FILTER (WHERE situation = 'early_down' AND metric = 'shotgun_rate') AS ed_sg_rank,
        MAX(value)       FILTER (WHERE situation = 'early_down' AND metric = 'epa_run')      AS ed_run,
        MAX(league_rank) FILTER (WHERE situation = 'early_down' AND metric = 'epa_run')      AS ed_run_rank,
        MAX(n)           FILTER (WHERE situation = 'early_down' AND metric = 'epa_run')      AS ed_run_n,
        MAX(value)       FILTER (WHERE situation = 'early_down' AND metric = 'epa_pass')     AS ed_pass,
        MAX(league_rank) FILTER (WHERE situation = 'early_down' AND metric = 'epa_pass')     AS ed_pass_rank,
        MAX(n)           FILTER (WHERE situation = 'early_down' AND metric = 'epa_pass')     AS ed_pass_n,
        MAX(value)       FILTER (WHERE situation = 'early_down' AND metric = 'epa_play')     AS ed_play,
        MAX(league_rank) FILTER (WHERE situation = 'early_down' AND metric = 'epa_play')     AS ed_play_rank,
        MAX(n)           FILTER (WHERE situation = 'early_down' AND metric = 'epa_play')     AS ed_n,
        SUM(n)           FILTER (WHERE situation LIKE 'third_%' AND metric = 'pass_rate')    AS third_n,
        MAX(n)           FILTER (WHERE situation = 'third_long' AND metric = 'pass_rate')    AS third_long_n,
        MAX(value)       FILTER (WHERE situation = 'third_long' AND metric = 'epa_play')     AS tl_play,
        MAX(league_rank) FILTER (WHERE situation = 'third_long' AND metric = 'epa_play')     AS tl_rank,
        MAX(value)       FILTER (WHERE situation = 'two_minute' AND metric = 'epa_play')     AS tm_play,
        MAX(league_rank) FILTER (WHERE situation = 'two_minute' AND metric = 'epa_play')     AS tm_rank,
        MAX(pctile)      FILTER (WHERE situation = 'two_minute' AND metric = 'epa_play')     AS tm_pct,
        MAX(n)           FILTER (WHERE situation = 'two_minute' AND metric = 'epa_play')     AS tm_n,
        MAX(league_teams) AS teams
    FROM tendency_ranks
    WHERE span = 'season'
    GROUP BY ALL
),

league_third AS (
    SELECT season, week, SUM(third_long_n) * 1.0 / NULLIF(SUM(third_n), 0) AS lg_long_share
    FROM r GROUP BY ALL
),

f AS (
    SELECT m.*, r.* EXCLUDE (season, week, team),
           r.third_long_n * 1.0 / NULLIF(r.third_n, 0) AS long_share, lt.lg_long_share,
           CASE WHEN r.ed_proe_pct >= 0.75 THEN 'pass' WHEN r.ed_proe_pct <= 0.25 THEN 'run' ELSE 'balanced' END AS lean,
           ft.uc_share, ft.uc_run_rate, ft.uc_epa, ft.sg_pass_rate, ft.league_uc_run_rate, ft.league_sg_pass_rate,
           tt.receiver_name, tt.share, tt.targets, tt.team_targets, tt.league_rank AS tt_rank,
           tt.share_last4, tt.epa_per_target, tt.others_epa_per_target,
           tt.sit1, tt.sit1_targets, tt.sit1_team_targets, tt.sit2, tt.sit2_targets, tt.sit2_team_targets,
           tt.deep_targets, tt.deep_team_targets
    FROM matchups m
    JOIN r USING (season, week, team)
    JOIN league_third lt USING (season, week)
    LEFT JOIN formation_tells ft ON ft.season = m.season AND ft.as_of_week = m.week AND ft.team = m.team
    LEFT JOIN top_target tt      ON tt.season = m.season AND tt.as_of_week = m.week AND tt.team = m.team
),

moves AS (   -- key players who moved before the game, sorted into the two halves of the notes
    SELECT season, week, team, kind,
           CASE WHEN kind IN ('off_in', 'off_out', 'def_in') THEN 'stop' ELSE 'attack' END AS section,
           * EXCLUDE (season, week, team, kind),
           ROW_NUMBER() OVER (PARTITION BY season, week, team,
                                           CASE WHEN kind IN ('off_in', 'off_out', 'def_in') THEN 'stop' ELSE 'attack' END
                              ORDER BY CASE kind WHEN 'off_in' THEN 1 WHEN 'off_out' THEN 2 WHEN 'def_in' THEN 3
                                                 WHEN 'their_def_in' THEN 1 WHEN 'their_def_out' THEN 2 ELSE 3 END,
                                       trade_date DESC, player_name) AS move_no
    FROM (
        SELECT m.season, m.week, m.team,
               CASE WHEN ti.side = 'offense' AND ti.to_team   = m.team     THEN 'off_in'
                    WHEN ti.side = 'offense' AND ti.from_team = m.team     THEN 'off_out'
                    WHEN ti.side = 'defense' AND ti.to_team   = m.opponent THEN 'def_in'
                    WHEN ti.side = 'defense' AND ti.to_team   = m.team     THEN 'their_def_in'
                    WHEN ti.side = 'defense' AND ti.from_team = m.team     THEN 'their_def_out'
                    WHEN ti.side = 'offense' AND ti.to_team   = m.opponent THEN 'our_off_in'
               END AS kind,
               ti.* EXCLUDE (season), ft.team_nick AS from_nick, tn.team_nick AS to_nick
        FROM matchups m
        JOIN trade_impact ti
          ON ti.season = m.season AND ti.as_of_week = m.week AND ti.trade_date < m.gameday AND ti.is_key
         AND (m.team IN (ti.from_team, ti.to_team) OR ti.to_team = m.opponent)
        LEFT JOIN dim_team ft ON ft.team = ti.from_team
        LEFT JOIN dim_team tn ON tn.team = ti.to_team
    ) k
    WHERE kind IS NOT NULL
),

move_text AS (
    SELECT season, week, team, section, move_no, kind, player_name, position, from_nick, to_nick, trade_date,
        CASE kind
          WHEN 'off_in' THEN concat('On ', note_day(trade_date), ' they added ', position, ' ', player_name,
               ' from the ', COALESCE(from_nick, from_team), '. ',
               CASE WHEN to_games_since = 0 THEN 'This is his first game with them, so none of these numbers include him.'
                    ELSE concat('He has played ', to_games_since, ' of their ', to_games, ' games.') END)
          WHEN 'off_out' THEN concat('On ', note_day(trade_date), ' they lost ', position, ' ', player_name,
               ' to the ', COALESCE(to_nick, to_team), ' after he played ', note_pct(off_snap_pct_before),
               ' of their offensive snaps', CASE WHEN from_games_since = 0 THEN ', and he was there for every game in this sample.'
               ELSE concat('; ', from_games_since, ' of their ', from_games, ' games came without him.') END)
          WHEN 'their_def_in' THEN concat('On ', note_day(trade_date), ' their defense added ', position, ' ', player_name,
               ' from the ', COALESCE(from_nick, from_team), '. ',
               CASE WHEN to_games_since = 0 THEN 'This is his first game with them, so none of these numbers include him.'
                    ELSE concat('He has played ', to_games_since, ' of their ', to_games, ' games.') END)
          WHEN 'their_def_out' THEN concat('On ', note_day(trade_date), ' their defense lost ', position, ' ', player_name,
               ' to the ', COALESCE(to_nick, to_team), ' after he played ', note_pct(def_snap_pct_before),
               ' of their defensive snaps', CASE WHEN from_games_since = 0 THEN ', and he was there for every game in this sample.'
               ELSE concat('; ', from_games_since, ' of their ', from_games, ' games came without him.') END)
          ELSE concat('We added ', position, ' ', player_name, ' from the ', COALESCE(from_nick, from_team), ' on ',
               note_day(trade_date), CASE WHEN to_games_since = 0 THEN ', and this is his first game with us.' ELSE '.' END)
        END || CASE WHEN inj_status IS NOT NULL
                    THEN concat(' He is listed ', lower(inj_status), ' this week', ' (' || lower(inj_injury) || ')', '.') ELSE '' END AS sentence,
        CASE WHEN inj_status IS NOT NULL THEN NULL
             WHEN kind = 'off_in' THEN
          CASE WHEN position IN ('G', 'T', 'C', 'OL', 'OT', 'OG') THEN
                 concat('Early runs behind ', player_name, '. If they run at him on the first two series, that''s the trade showing up.')
               WHEN position IN ('WR', 'TE') THEN
                 concat('Early targets to ', player_name, ': how fast they work him into the passing game.')
               WHEN position = 'RB' THEN concat('Carries for ', player_name, ' and whether he takes over early downs.')
               WHEN position = 'QB' THEN concat(player_name, ' at quarterback: none of the passing numbers here are his.')
               ELSE concat(player_name, ' in the lineup and what changes around him.') END
             WHEN kind = 'their_def_in' THEN
               concat('Where ', player_name, ' lines up on their defense, and whether we test him early.')
        END AS look_for
    FROM (   -- a new arrival on the current injury report as Out or Doubtful is noted, and not watched for
        SELECT mv.*, inj.report_status AS inj_status, inj.injury AS inj_injury
        FROM moves mv
        LEFT JOIN stg_injuries inj
          ON inj.season = mv.season AND inj.week = mv.week AND inj.team = mv.to_team AND inj.gsis_id = mv.gsis_id
         AND inj.report_status IN ('Out', 'Doubtful')
         AND mv.kind IN ('off_in', 'their_def_in', 'our_off_in')
    ) mv
    WHERE move_no <= 4
),

our_def_add AS (
    SELECT season, week, team, string_agg(position || ' ' || player_name, ' and ' ORDER BY trade_date DESC) AS names
    FROM moves WHERE kind = 'def_in' GROUP BY ALL
),

shifts AS (   -- the one-pager's six watched numbers, flagged the same way
    SELECT s.season, s.as_of_week AS week, s.team, s.situation, s.metric, s.value AS season_value,
           l.value AS last4_value, l.n AS last4_n
    FROM tendency_ranks s
    JOIN tendency_ranks l USING (season, as_of_week, team, situation, metric)
    WHERE s.span = 'season' AND l.span = 'last4' AND s.games > 4 AND l.n >= 30
      AND (s.situation, s.metric) IN (('early_down', 'proe'), ('early_down', 'shotgun_rate'), ('early_down', 'epa_play'),
                                     ('third_short', 'pass_rate'), ('red_zone', 'pass_rate'), ('all_neutral', 'epa_play'))
      AND abs(l.value - s.value) >= CASE WHEN s.metric LIKE 'epa%' THEN 0.10 ELSE 0.05 END
),

dfn AS (   -- their defense, season to date (rank 1 = allows the most)
    -- Early downs use the opponent-adjusted numbers (23_defense_splits): EPA
    -- allowed vs. what the offenses they faced usually get. A soft spot is
    -- named only in the top 5 (strong evidence), matching the report card.
    SELECT season, as_of_week AS week, defense AS team,
        MAX(epa_vs_expected)  FILTER (WHERE situation = 'early_down' AND play_type = 'run')   AS ed_run,
        MAX(rank_allowed_adj) FILTER (WHERE situation = 'early_down' AND play_type = 'run')   AS ed_run_rank,
        MAX(epa_vs_expected)  FILTER (WHERE situation = 'early_down' AND play_type = 'pass')  AS ed_pass,
        MAX(rank_allowed_adj) FILTER (WHERE situation = 'early_down' AND play_type = 'pass')  AS ed_pass_rank,
        MAX(epa_allowed)  FILTER (WHERE situation = 'third_long' AND play_type = 'pass')  AS tl_pass,
        MAX(rank_allowed) FILTER (WHERE situation = 'third_long' AND play_type = 'pass')  AS tl_pass_rank,
        MAX(epa_allowed)  FILTER (WHERE situation = 'third_short' AND play_type = 'run')  AS ts_run,
        MAX(rank_allowed) FILTER (WHERE situation = 'third_short' AND play_type = 'run')  AS ts_run_rank,
        MAX(plays)        FILTER (WHERE situation = 'third_short' AND play_type = 'run')  AS ts_run_n,
        MAX(epa_allowed)  FILTER (WHERE situation = 'red_zone' AND play_type = 'pass')    AS rz_pass,
        MAX(rank_allowed) FILTER (WHERE situation = 'red_zone' AND play_type = 'pass')    AS rz_pass_rank,
        MAX(plays)        FILTER (WHERE situation = 'red_zone' AND play_type = 'pass')    AS rz_pass_n,
        MAX(epa_allowed)  FILTER (WHERE situation = 'red_zone' AND play_type = 'run')     AS rz_run,
        MAX(rank_allowed) FILTER (WHERE situation = 'red_zone' AND play_type = 'run')     AS rz_run_rank,
        MAX(plays)        FILTER (WHERE situation = 'red_zone' AND play_type = 'run')     AS rz_run_n,
        MAX(teams) AS teams
    FROM defense_splits
    WHERE span = 'season'
    GROUP BY ALL
),

pos AS (   -- soft WR coverage only: one of the 5 softest on receiver-adjusted EPA, 50+ WR
           -- targets, week 5 on (same rule as call 12 in 31_report_card.sql; TE and RB
           -- coverage don't hold up week to week, so they're no longer named. Nov 30, 2026)
    SELECT season, as_of_week AS week, defense AS team, position, targets,
           adj_epa_per_target AS epa_per_target, adj_rank_allowed AS rank_allowed,
           yards_per_game, teams, 1 AS soft_pick, 0 AS hard_pick
    FROM defense_vs_position
    WHERE position = 'WR' AND targets >= 50 AND adj_rank_allowed <= 5 AND (as_of_week = 1 OR as_of_week >= 5)
),

dir AS (   -- where plays go, season to date (5-95% win probability)
    SELECT season, as_of_week AS week, team, side, situation, play_type, bucket_type, bucket,
           plays, type_plays, share, league_share, share - league_share AS lean,
           epa_per_play, epa_rank, ranked_teams, yards_per_play, median_yards, success_rate,
           league_success, league_yards, epa_wo_best, rank_wo_best, explosives,
           CASE situation WHEN 'early_down' THEN 1 WHEN 'third_short' THEN 2
                          WHEN 'third_long' THEN 3 WHEN 'red_zone' THEN 4 END AS sit_order
    FROM play_direction
    WHERE span = 'season'
),

lean AS (   -- the bucket each offense favors most against the league, per situation
    SELECT *, ROW_NUMBER() OVER (PARTITION BY season, week, team, situation, play_type
                                 ORDER BY lean DESC, plays DESC, bucket) AS pick
    FROM dir
    WHERE side = 'offense' AND sit_order IS NOT NULL
      AND plays >= 4 AND type_plays >= 6 AND lean >= 0.08
      AND (play_type = 'run' OR bucket_type = 'zone' OR bucket = 'deep')
),

lean_text AS (
    SELECT season, week, team, sit_order, play_type, situation, bucket, plays, type_plays, share, league_share, yards_per_play,
        concat(note_dsit(situation), CASE play_type WHEN 'run' THEN ' they run ' ELSE ' they throw ' END,
               note_bucket(bucket), ' on ', plays, ' of ', type_plays, CASE play_type WHEN 'run' THEN ' runs' ELSE ' throws' END,
               ' (', note_pct(share), '; league ', note_pct(league_share), ')',
               CASE WHEN plays >= 8 THEN concat(' for ', note_yds(yards_per_play), CASE play_type WHEN 'run' THEN ' yards a carry' ELSE ' yards a throw' END) END,
               CASE WHEN plays >= 10 AND epa_rank <= 8
                      THEN concat(', and it works: ', note_epa(epa_per_play), ' EPA per play, ', note_ord(epa_rank), ' in the league')
                    WHEN plays >= 10 AND epa_rank >= ranked_teams - 7
                      THEN concat(', though it hasn''t worked: ', note_epa(epa_per_play), ' EPA per play, ', note_ord(epa_rank), ' of ', ranked_teams) END,
               '.') AS sentence
    FROM lean WHERE pick = 1
),

best_zone AS (   -- their most dangerous throw area (chosen in scout_picks)
    SELECT * EXCLUDE (pick), 1 AS pick FROM scout_picks WHERE pick = 'hot_spot'
),

their_dir AS (
    SELECT m.season, m.week, m.team,
        concat_ws(' ',
          (SELECT string_agg(sentence, ' ' ORDER BY sit_order, play_type DESC) FROM lean_text l
           WHERE l.season = m.season AND l.week = m.week AND l.team = m.team),
          (SELECT concat('Their most dangerous throws go ', note_area(bucket, most_often),
                         CASE WHEN most_often IS NOT NULL THEN concat(' (', most_often_plays, ' of ', plays, ')') END, ': ',
                         CAST(round(success_rate * plays) AS INTEGER), ' of ', plays,
                         ' successful (league ', note_pct(league_success), '), ', note_yds(yards_per_play), ' yards a throw and ',
                         note_epa(epa_per_play), ' EPA (', note_epa(epa_wo_best), ' without the best one, ',
                         note_ord(rank_wo_best), ' in the league).')
           FROM best_zone b WHERE b.season = m.season AND b.week = m.week AND b.team = m.team AND b.pick = 1)
        ) AS p_dir,
        (SELECT concat(CASE play_type WHEN 'run' THEN 'Runs ' ELSE 'Throws ' END, note_bucket(bucket), ' ',
                       lower(note_dsit(situation)[1]), note_dsit(situation)[2:], ': their go-to, ', plays, ' of ', type_plays,
                       ' (league ', note_pct(league_share), '). ',
                       CASE bucket WHEN 'outside' THEN 'Set the edge and make them cut it back inside.'
                                   WHEN 'off_tackle' THEN 'Keep the C-gap fits tight and squeeze it.'
                                   WHEN 'inside' THEN 'Win the interior before we commit an extra defender.'
                                   WHEN 'middle' THEN 'Win the interior before we commit an extra defender.'
                                   ELSE 'Note which side they line up their strength to.' END)
         FROM lean_text l WHERE l.season = m.season AND l.week = m.week AND l.team = m.team
           AND l.situation = 'early_down' AND l.play_type = 'run') AS li_run_lean,
        (SELECT concat('Short yardage: on 3rd & 1-3 they run ', note_bucket(bucket), ' on ', plays, ' of ', type_plays, ' runs.')
         FROM lean_text l WHERE l.season = m.season AND l.week = m.week AND l.team = m.team
           AND l.situation = 'third_short' AND l.play_type = 'run') AS li_short
    FROM matchups m
),

def_lane AS (   -- the run lane and throw area their defense handles worst and best
    SELECT *,
        ROW_NUMBER() OVER (PARTITION BY season, week, team, situation, play_type, bucket_type ORDER BY epa_rank, bucket)      AS soft_pick,
        ROW_NUMBER() OVER (PARTITION BY season, week, team, situation, play_type, bucket_type ORDER BY epa_rank DESC, bucket) AS hard_pick
    FROM dir
    WHERE side = 'defense' AND epa_rank IS NOT NULL
      AND ((situation = 'early_down' AND play_type = 'run' AND bucket_type = 'width' AND plays >= 15)
        OR (situation = 'all_neutral' AND play_type = 'pass' AND bucket_type = 'zone' AND plays >= 10)
        OR (situation = 'third_long' AND play_type = 'pass' AND bucket_type = 'side' AND plays >= 8))
),

attack_dir AS (
    SELECT m.season, m.week, m.team,
        concat_ws(' ',
          CASE WHEN rs.bucket <> rh.bucket THEN concat(
            'On early-down runs they''ve been most vulnerable ', note_bucket(rs.bucket), ' (', note_yds(rs.yards_per_play),
            ' yards a carry and ', note_epa(rs.epa_per_play), ' EPA allowed, ', note_most(rs.epa_rank, rs.ranked_teams),
            ' in the league) and toughest ', note_bucket(rh.bucket), ' (', note_yds(rh.yards_per_play), ' yards a carry, ',
            note_epa(rh.epa_per_play), ', ', note_most(rh.epa_rank, rh.ranked_teams), ').') END,
          CASE WHEN ps.bucket <> ph.bucket THEN concat(
            'Through the air they''ve been most vulnerable on throws ', note_bucket(ps.bucket), ' (', note_yds(ps.yards_per_play),
            ' yards and ', note_epa(ps.epa_per_play), ' EPA per throw, ', note_most(ps.epa_rank, ps.ranked_teams),
            ') and toughest on throws ', note_bucket(ph.bucket), ' (', note_yds(ph.yards_per_play), ' yards, ',
            note_epa(ph.epa_per_play), ', ', note_most(ph.epa_rank, ph.ranked_teams), ').') END,
          CASE WHEN ls.bucket <> lh.bucket THEN concat(
            'On 3rd & 7+ they''ve given up the most on throws ', note_bucket(ls.bucket), ' (', note_epa(ls.epa_per_play),
            ' on ', ls.plays, ', ', note_most(ls.epa_rank, ls.ranked_teams), ') and the least on throws ', note_bucket(lh.bucket),
            ' (', note_epa(lh.epa_per_play), ' on ', lh.plays, ', ', note_most(lh.epa_rank, lh.ranked_teams), ').') END
        ) AS p_attack_dir,
        CASE WHEN rs.bucket <> rh.bucket THEN concat('Early-down runs ', note_bucket(rs.bucket), ': their weakest run lane (',
             note_epa(rs.epa_per_play), ' EPA per run allowed, ', note_most(rs.epa_rank, rs.ranked_teams), '). Runs ',
             note_bucket(rh.bucket), CASE WHEN rh.epa_rank > rh.ranked_teams / 2 THEN ' have gone nowhere (' ELSE ' have done the least (' END,
             note_epa(rh.epa_per_play), ').') END AS li_lane,
        CASE WHEN ps.bucket <> ph.bucket THEN concat('Throws ', note_bucket(ps.bucket), ': where they give up the most (',
             note_epa(ps.epa_per_play), ' per throw, ', note_most(ps.epa_rank, ps.ranked_teams), ').') END AS li_zone
    FROM matchups m
    LEFT JOIN def_lane rs ON rs.season = m.season AND rs.week = m.week AND rs.team = m.team AND rs.situation = 'early_down'  AND rs.soft_pick = 1
    LEFT JOIN def_lane rh ON rh.season = m.season AND rh.week = m.week AND rh.team = m.team AND rh.situation = 'early_down'  AND rh.hard_pick = 1
    LEFT JOIN def_lane ps ON ps.season = m.season AND ps.week = m.week AND ps.team = m.team AND ps.situation = 'all_neutral' AND ps.soft_pick = 1
    LEFT JOIN def_lane ph ON ph.season = m.season AND ph.week = m.week AND ph.team = m.team AND ph.situation = 'all_neutral' AND ph.hard_pick = 1
    LEFT JOIN def_lane ls ON ls.season = m.season AND ls.week = m.week AND ls.team = m.team AND ls.situation = 'third_long'  AND ls.soft_pick = 1
    LEFT JOIN def_lane lh ON lh.season = m.season AND lh.week = m.week AND lh.team = m.team AND lh.situation = 'third_long'  AND lh.hard_pick = 1
),

attack AS (
    SELECT m.season, m.week, m.team,
        concat(
          CASE WHEN uo.team IS NOT NULL THEN concat(
            'Our ', CASE WHEN uo.rush_rank <= 8 THEN 'strength is the run: we''re ' ELSE 'run game is ' END,
            note_ord(uo.rush_rank), ' in rushing yards (', CAST(round(uo.rush_ypg) AS INTEGER), ' per game, ',
            note_yds(uo.yards_per_carry), ' a carry), and they allow ', CAST(round(td.rush_ypg) AS INTEGER),
            ' rushing yards per game (', note_most(td.rush_ypg_rank, td.teams), ' in the league) and ',
            CAST(round(td.pass_ypg) AS INTEGER), ' passing (', note_most(td.pass_ypg_rank, td.teams), ').',
            CASE WHEN uo.rush_rank <= 8 AND td.rush_ypg_rank >= td.teams - 7 THEN ' It''s strength on strength on the ground.'
                 WHEN uo.rush_rank <= 8 AND td.rush_ypg_rank <= 10 THEN ' That''s a matchup to lean on.' END, ' ') END,
          CASE WHEN m.week BETWEEN 2 AND 4
                 THEN concat('It''s too early to name a soft spot on early downs: with ', m.week - 1,
                             CASE WHEN m.week = 2 THEN ' game' ELSE ' games' END, ' played, those numbers have been a coin flip in past seasons.')
               WHEN d.ed_run_rank <= 5 AND d.ed_pass_rank <= 5
                 THEN concat('The ', m.nick, ' defense is soft on early downs against both the run (', note_epa(d.ed_run),
                             ' EPA per run vs. what offenses usually get, ', note_most(d.ed_run_rank, d.teams), ' in the league) and the pass (',
                             note_epa(d.ed_pass), ' per dropback, ', note_most(d.ed_pass_rank, d.teams), ').')
               WHEN least(d.ed_run_rank, d.ed_pass_rank) <= 5 AND d.ed_run_rank <= d.ed_pass_rank
                 THEN concat('Attack them on the ground on early downs: they allow ', note_epa(d.ed_run), ' EPA per run more than offenses usually get (',
                             note_most(d.ed_run_rank, d.teams), ' in the league), against ', note_epa(d.ed_pass), ' per dropback (',
                             note_most(d.ed_pass_rank, d.teams), ').')
               WHEN least(d.ed_run_rank, d.ed_pass_rank) <= 5
                 THEN concat('Attack them through the air on early downs: they allow ', note_epa(d.ed_pass), ' EPA per dropback more than offenses usually get (',
                             note_most(d.ed_pass_rank, d.teams), ' in the league), against ', note_epa(d.ed_run), ' per run (',
                             note_most(d.ed_run_rank, d.teams), ').')
               ELSE concat('No clear soft spot on early downs once you account for who they''ve played: the ', m.nick, ' allow ',
                           note_epa(d.ed_run), ' EPA per run vs. what offenses usually get (',
                           note_most(d.ed_run_rank, d.teams), ' in the league) and ', note_epa(d.ed_pass), ' per dropback (',
                           note_most(d.ed_pass_rank, d.teams), ').') END,
          -- 3rd & 7+ pass defense only when top or bottom 5 (it barely carries over).
          CASE WHEN d.tl_pass_rank <= 5 OR d.tl_pass_rank >= d.teams - 4
               THEN concat(' On 3rd & 7+ they allow ', note_epa(d.tl_pass), ' per dropback (', note_most(d.tl_pass_rank, d.teams), ')',
                           CASE WHEN d.ts_run_n >= 8 THEN concat(', and runs on 3rd & 1-3 get ', note_epa(d.ts_run), ' (', note_most(d.ts_run_rank, d.teams), ')') END,
                           '.')
               WHEN d.ts_run_n >= 8
               THEN concat(' Runs on 3rd & 1-3 get ', note_epa(d.ts_run), ' against them (', note_most(d.ts_run_rank, d.teams), ').') END,
          CASE WHEN d.rz_pass_n >= 15 AND d.rz_pass_rank <= 8
                 THEN concat(' Inside their 20 they''ve been easier to throw on: ', note_epa(d.rz_pass), ' per dropback (',
                             note_most(d.rz_pass_rank, d.teams), ') on ', d.rz_pass_n, ' plays.')
               WHEN d.rz_run_n >= 15 AND d.rz_run_rank <= 8
                 THEN concat(' Inside their 20 they''ve been easier to run on: ', note_epa(d.rz_run), ' per run (',
                             note_most(d.rz_run_rank, d.teams), ') on ', d.rz_run_n, ' plays.') END,
          (SELECT ' ' || string_agg(sentence, ' ' ORDER BY move_no) FROM move_text mt
           WHERE mt.season = m.season AND mt.week = m.week AND mt.team = m.team AND mt.section = 'attack')
        ) AS p4,
        CASE WHEN ps.position IS NOT NULL THEN concat(
          'In the passing game, go at their coverage of ', note_pos(ps.position), ': receivers get ', note_epa(ps.epa_per_target),
          ' EPA per target more against them than they usually do (', note_most(ps.rank_allowed, ps.teams), ' in the league), and they allow ',
          CAST(round(ps.yards_per_game) AS INTEGER), ' yards per game to them.',
          CASE WHEN ph.position <> ps.position
               THEN concat(' ', upper(note_pos(ph.position)[1]), note_pos(ph.position)[2:], ' have had the hardest time: ',
                           note_epa(ph.epa_per_target), ' per target (', note_most(ph.rank_allowed, ph.teams), ').') END,
          CASE WHEN ot.position = ps.position
                 THEN concat(' Our top target, ', ot.receiver_name, ' (', note_pct(ot.share), ' of our targets), is a ',
                             note_pos1(ot.position), ', so that matchup works for us.')
               WHEN ot.position = ph.position
                 THEN concat(' Our top target, ', ot.receiver_name, ' (', note_pct(ot.share), ' of our targets), is a ',
                             note_pos1(ot.position), ', the position they cover best, so get him the ball on our terms.') END
        ) END AS p5,
        CASE WHEN least(d.ed_run_rank, d.ed_pass_rank) <= 5 AND NOT m.week BETWEEN 2 AND 4 THEN concat(
          'Our early-down ', CASE WHEN d.ed_run_rank <= d.ed_pass_rank THEN 'runs' ELSE 'throws' END,
          ': that''s where they''re softest. If the first few work, stay with it.') END AS li_early,
        CASE WHEN ps.position IS NOT NULL THEN concat('Targets to our ', note_pos(ps.position), ': ',
          note_epa(ps.epa_per_target), ' EPA per target over their usual (', note_most(ps.rank_allowed, ps.teams),
          '). Check early whether they''ve adjusted their coverage.') END AS li_position
    FROM matchups m
    JOIN dfn d USING (season, week, team)
    LEFT JOIN yds uo ON uo.season = m.season AND uo.week = m.week AND uo.team = m.opponent AND uo.side = 'offense'
    LEFT JOIN yds td ON td.season = m.season AND td.week = m.week AND td.team = m.team AND td.side = 'defense'
    LEFT JOIN pos ps ON ps.season = m.season AND ps.week = m.week AND ps.team = m.team AND ps.soft_pick = 1
    LEFT JOIN pos ph ON ph.season = m.season AND ph.week = m.week AND ph.team = m.team AND ph.hard_pick = 1
    LEFT JOIN top_target ot ON ot.season = m.season AND ot.as_of_week = m.week AND ot.team = m.opponent
),

paragraphs AS (
    SELECT f.season, f.week, f.team, f.opponent, f.nick,
        -- 1. Identity and whether it works, plus roster moves on their offense and our defense
        concat(
          CASE f.lean
            WHEN 'run'  THEN concat('The ', f.nick, ' want to run. On early downs they run more than the situation calls for (',
                                    note_ord(f.ed_proe_rank), ' in pass rate over expected)')
            WHEN 'pass' THEN concat('The ', f.nick, ' want to throw. On early downs they pass more than the situation calls for (',
                                    note_ord(f.ed_proe_rank), ' in pass rate over expected)')
            ELSE concat('The ', f.nick, ' call it close to what the situation suggests: their early-down pass rate over expected is ',
                        note_value('proe', f.ed_proe), ' (', note_ord(f.ed_proe_rank), ')')
          END,
          CASE WHEN f.ed_sg_pct <= 0.25 THEN concat(', and they are under center ', note_pct(f.uc_share), ' of the time')
               WHEN f.ed_sg_pct >= 0.75 THEN concat(', and they are in shotgun ', note_pct(1 - f.uc_share), ' of the time') END,
          '. ',
          CASE f.lean
            WHEN 'run' THEN concat(
                CASE WHEN f.ed_run_rank <= 10 THEN 'It works: ' WHEN f.ed_run_rank >= 23 THEN 'It hasn''t worked: ' ELSE 'The results are middling: ' END,
                'their early-down runs are ', note_ord(f.ed_run_rank), ' at ', note_epa(f.ed_run), ' EPA per run on ', f.ed_run_n,
                ' plays, and their dropbacks are ', note_ord(f.ed_pass_rank), ' at ', note_epa(f.ed_pass), '.')
            WHEN 'pass' THEN concat(
                CASE WHEN f.ed_pass_rank <= 10 THEN 'It works: ' WHEN f.ed_pass_rank >= 23 THEN 'It hasn''t worked: ' ELSE 'The results are middling: ' END,
                'their early-down dropbacks are ', note_ord(f.ed_pass_rank), ' at ', note_epa(f.ed_pass), ' EPA per dropback on ', f.ed_pass_n,
                ' plays, and their runs are ', note_ord(f.ed_run_rank), ' at ', note_epa(f.ed_run), '.')
            ELSE concat('On early downs they are ', note_ord(f.ed_play_rank), ' at ', note_epa(f.ed_play), ' EPA per play: runs ',
                        note_ord(f.ed_run_rank), ' (', note_epa(f.ed_run), '), dropbacks ', note_ord(f.ed_pass_rank), ' (', note_epa(f.ed_pass), ').')
          END,
          (SELECT concat(' They''re ', note_ord(y.rush_rank), ' in rushing yards (', CAST(y.rush_yards AS INTEGER), ', ',
                         CAST(round(y.rush_ypg) AS INTEGER), ' per game at ', note_yds(y.yards_per_carry), ' a carry) and ',
                         note_ord(y.pass_ypg_rank), ' in passing yards per game (', CAST(round(y.pass_ypg) AS INTEGER), ').')
           FROM yds y WHERE y.season = f.season AND y.week = f.week AND y.team = f.team AND y.side = 'offense'),
          (SELECT ' ' || string_agg(sentence, ' ' ORDER BY move_no) FROM move_text mt
           WHERE mt.season = f.season AND mt.week = f.week AND mt.team = f.team AND mt.section = 'stop')
        ) AS p1,

        -- 2. The passing game through the top target
        CASE WHEN f.receiver_name IS NOT NULL AND f.targets >= 20 THEN concat(
          CASE WHEN f.share >= 0.30 THEN concat('The passing game runs through ', f.receiver_name, '. He gets ')
               WHEN f.share >= 0.22 THEN concat('The passing game leans on ', f.receiver_name, '. He gets ')
               ELSE concat('They spread the ball around. ', f.receiver_name, ' leads them but gets only ') END,
          note_pct(f.share), ' of their targets (', f.targets, ' of ', f.team_targets, ')',
          CASE WHEN f.tt_rank = 1 THEN ', the highest share of any player in the NFL'
               WHEN f.tt_rank <= 5 THEN concat(', the ', note_ord(f.tt_rank), '-highest share in the NFL') END,
          CASE WHEN f.share_last4 IS NULL OR f.games <= 4 THEN '. '
               WHEN f.share_last4 - f.share >= 0.04 THEN concat(', and it''s growing: ', note_pct(f.share_last4), ' over the last 4 games. ')
               WHEN f.share_last4 - f.share <= -0.04 THEN concat(', though it''s dropped to ', note_pct(f.share_last4), ' over the last 4 games. ')
               ELSE concat(', and it''s held at ', note_pct(f.share_last4), ' over the last 4 games. ') END,
          'He averages ', note_epa(f.epa_per_target), ' EPA per target; everyone else they throw to averages ',
          note_epa(f.others_epa_per_target), '.',
          CASE WHEN f.epa_per_target - f.others_epa_per_target >= 0.30
               THEN concat(' The coverage plan starts with him: take him away and they''re throwing to targets averaging ',
                           note_epa(f.others_epa_per_target), ' EPA.')
               WHEN f.epa_per_target - f.others_epa_per_target <= -0.20
               THEN ' The volume hasn''t turned into production, so his targets are ones to welcome, not take away.' END,
          CASE WHEN f.sit1 IS NOT NULL THEN concat(' They go to him most ', note_sit(f.sit1), ' (', f.sit1_targets, ' of ', f.sit1_team_targets, ')',
               CASE WHEN f.sit2 IS NOT NULL THEN concat(' and ', note_sit(f.sit2), ' (', f.sit2_targets, ' of ', f.sit2_team_targets, ')') END, '.') END
        ) END AS p2,

        -- 3. Where drives end up: 3rd & long, and late in halves. The 3rd & 7+
        -- share and EPA are shown only when far from average (share 8+ points
        -- off the league, about the top and bottom 7 teams; EPA top or bottom 5).
        -- Neither carries over well between halves of a season, so it is
        -- context, not a graded call.
        NULLIF(trim(concat(
          CASE WHEN abs(f.long_share - f.lg_long_share) >= 0.08 THEN concat(
                 CASE WHEN f.long_share > f.lg_long_share
                      THEN concat('They live in 3rd & long: ', note_pct(f.long_share))
                      ELSE concat('They stay ahead of the chains: only ', note_pct(f.long_share)) END,
                 ' of their third downs have been 7+ to go (league ', note_pct(f.lg_long_share), ')',
                 CASE WHEN f.tl_rank <= 5 OR f.tl_rank >= f.teams - 4
                      THEN concat(', and there they are ', note_ord(f.tl_rank), ' at ', note_epa(f.tl_play), ' EPA per play') END,
                 '.')
               WHEN f.tl_rank <= 5 OR f.tl_rank >= f.teams - 4
               THEN concat('On 3rd & 7+ they are ', note_ord(f.tl_rank), ' at ', note_epa(f.tl_play), ' EPA per play.') END,
          (SELECT CASE
             WHEN nl.plays >= 20 AND nl.epa_rank >= nl.ranked_teams - 7
               THEN concat(' Late in halves when tied or trailing, they''ve been ', note_ord(nl.epa_rank), ' of ', nl.ranked_teams,
                           ' (', note_epa(nl.epa_per_play), ' EPA per play on ', nl.plays, ' plays; ', note_epa(nl.epa_wo_best),
                           ' without their best play), so keep everything in front and make one big play the only way out.')
             WHEN nl.plays >= 20 AND nl.epa_rank <= 8
               THEN concat(' Late in halves when tied or trailing, they''ve been dangerous: ', note_ord(nl.epa_rank), ' at ',
                           note_epa(nl.epa_per_play), ' EPA per play on ', nl.plays, ' plays, and ', note_epa(nl.epa_wo_best),
                           ' without their best play.')
             END ||
             CASE WHEN ld.plays >= 8 AND ld.pass_rate <= ld.league_pass_rate - 0.10
               THEN concat(' With a lead they run the clock: ', note_pct(1 - ld.pass_rate), ' runs late in halves (league ',
                           note_pct(1 - ld.league_pass_rate), ').') ELSE '' END
           FROM score_splits nl
           LEFT JOIN score_splits ld ON ld.season = nl.season AND ld.as_of_week = nl.as_of_week AND ld.team = nl.team
                AND ld.side = 'offense' AND ld.situation = 'two_minute' AND ld.score_state = 'leading'
           WHERE nl.season = f.season AND nl.as_of_week = f.week AND nl.team = f.team
             AND nl.side = 'offense' AND nl.situation = 'two_minute' AND nl.score_state = 'not_leading')
        )), '') AS p3,

        -- What to look for
        CASE WHEN f.ed_sg_pct <= 0.25 THEN concat('Under center on 1st and 2nd down: ', note_pct(f.uc_share),
               ' of their early downs. They''ve run on ', note_pct(f.uc_run_rate), ' of those snaps (league ',
               note_pct(f.league_uc_run_rate), ') for ', note_epa(f.uc_epa), ' EPA per play.')
             WHEN f.ed_sg_pct >= 0.75 THEN concat('Shotgun on early downs: ', note_pct(1 - f.uc_share),
               ' of their early downs. They''ve passed on ', note_pct(f.sg_pass_rate), ' of those snaps (league ',
               note_pct(f.league_sg_pass_rate), ').') END AS li_formation,
        CASE WHEN f.share >= 0.22 AND f.sit1 IS NOT NULL THEN concat('Where ', f.receiver_name, ' lines up ', note_sit(f.sit1), ': ',
               f.sit1_targets, ' of their ', f.sit1_team_targets, ' targets there',
               CASE WHEN f.sit1 <> 'deep' AND f.deep_targets >= 4
                    THEN concat('. He also has ', f.deep_targets, ' of their ', f.deep_team_targets, ' deep targets') END, '.') END AS li_target,
        (SELECT names FROM our_def_add d WHERE d.season = f.season AND d.week = f.week AND d.team = f.team) AS our_adds
    FROM f
),

lines AS (
    SELECT season, week, team, 9 AS line, 'p' AS kind,
           concat('Week 1: every number here is from last season''s full regular season, so offseason changes aren''t in it.',
                  (SELECT ' Coaching changes: ' || string_agg(c.role || ' ' || c.name || COALESCE(' (' || c.note || ')', ''), '; ') || '.'
                   FROM coaching_changes c WHERE c.season = mw.season AND c.team = mw.team)) AS text
    FROM matchups mw WHERE week = 1
    UNION ALL SELECT season, week, team, 10, 'h', 'Stopping their offense' FROM paragraphs
    UNION ALL SELECT season, week, team, 11, 'p', p1 FROM paragraphs
    UNION ALL SELECT season, week, team, 12, 'p', p2 FROM paragraphs WHERE p2 IS NOT NULL
    UNION ALL SELECT season, week, team, 13, 'p', p3 FROM paragraphs WHERE p3 IS NOT NULL
    UNION ALL SELECT season, week, team, 14, 'p', p_dir FROM their_dir
    UNION ALL SELECT season, week, team, 15, 'h', 'Attacking their defense' FROM attack
    UNION ALL SELECT season, week, team, 16, 'p', p4 FROM attack
    UNION ALL SELECT season, week, team, 17, 'p', p5 FROM attack WHERE p5 IS NOT NULL
    UNION ALL SELECT season, week, team, 18, 'p', p_attack_dir FROM attack_dir
    UNION ALL SELECT season, week, team, 32, 'li', li_run_lean FROM their_dir
    UNION ALL SELECT season, week, team, 33, 'li', li_short FROM their_dir
    UNION ALL SELECT season, week, team, 70, 'li', li_lane FROM attack_dir
    UNION ALL SELECT season, week, team, 71, 'li', li_zone FROM attack_dir
    UNION ALL SELECT season, week, team, 20, 'h', 'What to look for on defense' FROM paragraphs
    UNION ALL SELECT season, week, team, 50, 'h', 'What to look for on offense' FROM attack
    UNION ALL SELECT season, week, team, 51, 'li', li_early FROM attack WHERE li_early IS NOT NULL
    UNION ALL SELECT season, week, team, 52, 'li', li_position FROM attack WHERE li_position IS NOT NULL
    UNION ALL
    SELECT season, week, team, 52 + move_no, 'li', look_for FROM move_text WHERE kind = 'their_def_in' AND look_for IS NOT NULL
    UNION ALL
    SELECT p.season, p.week, p.team, 20 + mt.move_no, 'li',
           concat(mt.look_for, CASE WHEN p.our_adds IS NOT NULL AND mt.position IN ('G', 'T', 'C', 'OL', 'OT', 'OG', 'RB')
                                    THEN concat(' See whether ', p.our_adds, ' is winning those snaps.') END)
    FROM paragraphs p
    JOIN move_text mt ON mt.season = p.season AND mt.week = p.week AND mt.team = p.team AND mt.kind = 'off_in' AND mt.look_for IS NOT NULL
    UNION ALL SELECT season, week, team, 30, 'li', li_formation FROM paragraphs WHERE li_formation IS NOT NULL
    UNION ALL SELECT season, week, team, 31, 'li', li_target FROM paragraphs WHERE li_target IS NOT NULL
    UNION ALL
    SELECT season, week, team, 40 + ROW_NUMBER() OVER (PARTITION BY season, week, team ORDER BY situation, metric), 'li',
           concat(CASE situation WHEN 'early_down' THEN 'Early-down ' WHEN 'third_short' THEN '3rd & 1-3 '
                                 WHEN 'red_zone' THEN 'Red-zone ' ELSE 'Neutral-down ' END,
                  note_metric(metric), ': ', note_value(metric, season_value), ' for the season, ',
                  note_value(metric, last4_value), ' over the last 4 games (', last4_n,
                  ' plays). Check early whether that''s the new normal.')
    FROM shifts
)

SELECT l.season, l.week, l.team, m.opponent, l.line, l.kind, l.text
FROM lines l
JOIN matchups m USING (season, week, team)
WHERE l.text IS NOT NULL AND l.text <> '';
