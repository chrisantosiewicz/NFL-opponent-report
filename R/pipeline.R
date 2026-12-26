# Pipeline steps. run_pipeline.R calls these in order:
#   load_raw_data() -> build_models() -> run_data_tests() -> find_next_game()
#   -> export_site_data() -> render_report() -> build_site()

library(DBI)
library(duckdb)

# Only the play-by-play columns the models use, so the database stays small.
PBP_COLUMNS <- c(
  "game_id", "play_id", "season", "season_type", "week", "posteam", "defteam",
  "play_type", "pass", "rush", "shotgun", "no_huddle", "down", "ydstogo",
  "yardline_100", "half_seconds_remaining", "score_differential", "wp",
  "xpass", "epa", "success",
  # gsis ids of the dropback QB (incl. sacks and scrambles), ball carrier on
  # designed runs, and target: the trade check measures a player's usage with them
  "passer_id", "rusher_id", "receiver_id",
  # depth of the target, for the top-receiver model (deep = 20+ air yards),
  # and yards gained, for production allowed by position on defense
  "air_yards", "yards_gained",
  # completions and touchdowns, for the player trends behind the prop angles
  # on the attack view (22_player_trends.sql)
  "complete_pass", "pass_touchdown", "rush_touchdown",
  # where the play went: run lane (left/middle/right x end/tackle/guard) and
  # pass area (left/middle/right x short/deep), for play_direction
  "run_location", "run_gap", "pass_location", "pass_length",
  # win probability added (nflverse's model with the betting line) and what
  # each play was, for the report card's big moments (44_big_moments.sql)
  "vegas_wpa", "qtr", "time", "passer_player_name", "receiver_player_name",
  "rusher_player_name", "interception", "fumble_lost", "sack", "qb_scramble",
  # the gamebook's kickoff weather text ("Rain Temp: 45° F, ..."), for the
  # rain and snow history next to the forecast (36_game_weather.sql)
  "weather",
  # EPA up to the moment a receiver lost a fumble after a completed catch
  # (nflverse qb_epa; equals epa on every other play), so the report card can
  # grade coverage on the catch, not the fumble (31_report_card.sql)
  "qb_epa",
  # field goals (kicker, distance, made or missed), so a game-winning or
  # missed kick can be one of the game recap's big moments (45_game_recap.sql)
  "field_goal_result", "kick_distance", "kicker_player_name",
  # the running score, the game clock and touchdowns of every kind (returns
  # too), for the recap's scoring flow and late go-ahead scores
  "total_home_score", "total_away_score", "game_seconds_remaining", "touchdown", "td_team"
)

# Side feeds for the trade check. Each has a fixed column list so a failed
# download can still write an empty table with the right shape.
TRADE_COLUMNS <- c("trade_id", "season", "trade_date", "gave", "received",
                   "pick_season", "pick_round", "pfr_id", "pfr_name")
SNAP_COLUMNS <- c("game_id", "season", "week", "player", "pfr_player_id", "position",
                  "team", "offense_snaps", "offense_pct", "defense_snaps", "defense_pct")
PLAYER_COLUMNS <- c("gsis_id", "pfr_id", "display_name", "position")
ROSTER_COLUMNS <- c("season", "week", "game_type", "team", "status", "full_name",
                    "position", "gsis_id", "pfr_id")
# The official injury report (latest version of each week's), for the injury
# flag on the scouting page (sql/models/08_stg_injuries.sql).
INJURY_COLUMNS <- c("season", "game_type", "team", "week", "gsis_id", "position", "full_name",
                    "report_primary_injury", "report_status", "practice_primary_injury",
                    "practice_status")
# FTN charting (in season, within 48 hours of each game): blitzers, pass
# rushers, box count and play action per play, for the attack plan's coverage
# box (sql/models/09_stg_charting.sql). Attribution: FTN Data via nflverse.
FTN_COLUMNS <- c("nflverse_game_id", "nflverse_play_id", "n_blitzers", "n_pass_rushers",
                 "n_defense_box", "is_play_action")
# Participation for last season only: man/zone and coverage shell per play.
# FTN releases it after the postseason, so the current season has none.
PARTICIPATION_COLUMNS <- c("nflverse_game_id", "play_id", "defense_man_zone_type",
                           "defense_coverage_type")
# Hourly forecast rows for upcoming games (fetch_weather()); times are US Eastern.
WEATHER_COLUMNS <- c("game_id", "time", "temp_f", "wind_mph", "gust_mph", "precip_prob",
                     "precip_in", "fetched_at")

connect_db <- function(path = "data/nfl.duckdb", read_only = FALSE) {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  con <- dbConnect(duckdb(), dbdir = path, read_only = read_only)
  # duckdb 2.0.0 crashes R when a query with current_date auto-loads its ICU
  # extension, so load ICU first. (2.0.1 passed 2/2 runs without this.)
  dbExecute(con, "INSTALL icu")
  dbExecute(con, "LOAD icu")
  con
}

# Pull nflverse data and write it to raw_* tables. Nothing is transformed here:
# all logic lives in the SQL models.
load_raw_data <- function(con, seasons) {
  message("Loading play-by-play for ", paste(seasons, collapse = ", "))
  pbp <- nflreadr::load_pbp(seasons)
  pbp <- as.data.frame(pbp)[, PBP_COLUMNS]
  if (nrow(pbp) == 0) stop("load_pbp() returned no rows")

  schedules <- as.data.frame(nflreadr::load_schedules(seasons))
  # Every season since 2017, for the Elo ratings (sql/models/32_elo_ratings.sql).
  schedules_history <- as.data.frame(nflreadr::load_schedules(2017:max(seasons)))
  teams <- as.data.frame(nflreadr::load_teams(current = TRUE))

  dbWriteTable(con, "raw_pbp", pbp, overwrite = TRUE)
  dbWriteTable(con, "raw_schedules", schedules, overwrite = TRUE)
  dbWriteTable(con, "raw_schedules_history", schedules_history, overwrite = TRUE)
  dbWriteTable(con, "raw_teams", teams, overwrite = TRUE)

  feeds <- rbind(
    load_side_feed(con, "raw_trades", TRADE_COLUMNS, function() {
      trades <- nflreadr::load_trades()
      trades[trades$season %in% seasons, ]
    }),
    load_side_feed(con, "raw_snap_counts", SNAP_COLUMNS, function() nflreadr::load_snap_counts(seasons)),
    load_side_feed(con, "raw_players", PLAYER_COLUMNS, function() nflreadr::load_players()),
    load_side_feed(con, "raw_rosters_weekly", ROSTER_COLUMNS, function() nflreadr::load_rosters_weekly(seasons)),
    load_side_feed(con, "raw_injuries", INJURY_COLUMNS, function() nflreadr::load_injuries(seasons)),
    load_side_feed(con, "raw_ftn_charting", FTN_COLUMNS, function() nflreadr::load_ftn_charting(seasons)),
    load_side_feed(con, "raw_participation", PARTICIPATION_COLUMNS,
                   function() nflreadr::load_participation(max(seasons) - 1))
  )
  dbWriteTable(con, "raw_feed_status", feeds, overwrite = TRUE)
  message(sprintf("raw_pbp: %s plays, raw_schedules: %s games",
                  format(nrow(pbp), big.mark = ","), nrow(schedules)))
  invisible(TRUE)
}

# The trade check's feeds are not worth stopping the weekly report for: if one
# fails to download, write an empty table with the same columns, and record the
# failure in raw_feed_status so the report can say the check was incomplete.
load_side_feed <- function(con, table, columns, fetch) {
  df <- tryCatch(as.data.frame(fetch()), error = function(e) {
    message("WARNING: ", table, " feed failed: ", conditionMessage(e))
    NULL
  })
  ok <- !is.null(df) && all(columns %in% names(df))
  if (!is.null(df) && !ok) {
    message("WARNING: ", table, " feed is missing columns: ",
            paste(setdiff(columns, names(df)), collapse = ", "))
  }
  df <- if (ok) df[, columns, drop = FALSE] else
    as.data.frame(setNames(replicate(length(columns), character(), simplify = FALSE), columns))
  dbWriteTable(con, table, df, overwrite = TRUE)
  message(sprintf("%s: %s rows%s", table, format(nrow(df), big.mark = ","), if (ok) "" else " (feed failed)"))
  data.frame(feed = table, ok = ok, rows = nrow(df), loaded_at = Sys.time())
}

# Trades nflverse hasn't published yet, typed in by hand (config/trades_manual.csv),
# and each season's trade deadline (config/trade_deadlines.csv).
# Loaded on every run, including --skip-load, because the file lives in the repo.
# Once nflverse has a trade, its manual row is ignored (see 06_stg_trades.sql).
load_manual_trades <- function(con, path = "config/trades_manual.csv") {
  manual <- read.csv(path, colClasses = "character", na.strings = "", comment.char = "#")
  dbWriteTable(con, "raw_trades_manual", manual, overwrite = TRUE)
  message("raw_trades_manual: ", nrow(manual), " rows")
  deadlines <- read.csv("config/trade_deadlines.csv", colClasses = "character", comment.char = "#")
  dbWriteTable(con, "raw_trade_deadlines", deadlines, overwrite = TRUE)
  message("raw_trade_deadlines: ", nrow(deadlines), " seasons")
  invisible(manual)
}

# Stadium locations and roof types (config/stadiums.csv), for the weather
# forecast. Loaded on every run, like the manual trades.
load_stadiums <- function(con, path = "config/stadiums.csv") {
  stadiums <- read.csv(path, na.strings = "", comment.char = "#",
                       colClasses = c("character", "character", "numeric", "numeric", "character"))
  dbWriteTable(con, "raw_stadiums", stadiums, overwrite = TRUE)
  message("raw_stadiums: ", nrow(stadiums), " rows")
  invisible(stadiums)
}

# W2 predictions from Chris's betting repo (config/w2_predictions.csv, written on
# his laptop by _tools/w2_to_csv.py). Loaded on every run, like the manual
# trades; 38_w2_predictions.sql keeps the rows for games in the schedule.
load_w2_predictions <- function(con, path = "config/w2_predictions.csv") {
  w2 <- read.csv(path, na.strings = "", comment.char = "#",
                 colClasses = c("integer", "integer", "character", "character", "character",
                                "numeric", "numeric", "numeric", "character", "character"))
  dbWriteTable(con, "raw_w2_predictions", w2, overwrite = TRUE)
  message("raw_w2_predictions: ", nrow(w2), " games")
  # Backfill (config/w2_backfill.csv): W2 run after the fact for weeks with no
  # live run, for the backfilled star-pick record only.
  bf <- read.csv("config/w2_backfill.csv", na.strings = "", comment.char = "#",
                 colClasses = c("integer", "integer", "character", "character", "character",
                                "numeric", "numeric", "numeric", "character", "character"))
  dbWriteTable(con, "raw_w2_backfill", bf, overwrite = TRUE)
  message("raw_w2_backfill: ", nrow(bf), " games")
  invisible(w2)
}

# Player prop lines (config/prop_lines.csv), pulled on the laptop by
# _tools/props_to_csv.py. Header-only until the first pull: an empty table.
load_prop_lines <- function(con, path = "config/prop_lines.csv") {
  props <- read.csv(path, na.strings = "", comment.char = "#",
                    colClasses = c("integer", "integer", "character", "character", "character",
                                   "numeric", "integer", "character"))
  dbWriteTable(con, "raw_prop_lines", props, overwrite = TRUE)
  message("raw_prop_lines: ", nrow(props), " lines")
  invisible(props)
}

# Game-line snapshots for the edge alert (config/line_snapshots.csv), taken on
# the laptop by _tools/lines_to_csv.py on every W2 run. Header-only until the
# first snapshot: an empty table.
load_line_snapshots <- function(con, path = "config/line_snapshots.csv") {
  lines <- read.csv(path, na.strings = "", comment.char = "#",
                    colClasses = c("integer", "integer", "character", "character", "character", "integer",
                                   rep("numeric", 4),
                                   rep(c("numeric", "numeric", "character"), 4),
                                   "numeric", "numeric", "character", "character"))
  dbWriteTable(con, "raw_line_snapshots", lines, overwrite = TRUE)
  message("raw_line_snapshots: ", nrow(lines), " game snapshots")
  invisible(lines)
}

# Expected starting QBs from the laptop's news check (config/qb_starters.csv,
# _tools/qb_news.py). Header-only until the first check: an empty table.
load_qb_starters <- function(con, path = "config/qb_starters.csv") {
  qb <- read.csv(path, na.strings = "", comment.char = "#",
                 colClasses = c("integer", "integer", "character", "character", "character",
                                "character", "character", "character"))
  dbWriteTable(con, "raw_qb_starters", qb, overwrite = TRUE)
  message("raw_qb_starters: ", nrow(qb), " team-weeks")
  invisible(qb)
}

# Gamebook kickoff weather for 2017-2023, the seasons load_raw_data() doesn't
# pull (reference/gamebook_weather_2017_2023.csv, from nflverse play-by-play).
# Later seasons come from raw_pbp's weather column. Fixed history: never edited.
load_gamebook_weather <- function(con, path = "reference/gamebook_weather_2017_2023.csv") {
  wx <- read.csv(path, colClasses = c("character", "integer", "character"), na.strings = "",
                 encoding = "UTF-8")
  dbWriteTable(con, "raw_gamebook_weather", wx, overwrite = TRUE)
  message("raw_gamebook_weather: ", nrow(wx), " games")
  invisible(wx)
}

# GET a URL, trying up to `tries` times with a pause between (Open-Meteo has
# timed out on a single connect attempt; one blip shouldn't blank the forecast).
fetch_with_retry <- function(url, tries = 3, pause = c(5, 15)) {
  for (i in seq_len(tries)) {
    res <- tryCatch({
      r <- curl::curl_fetch_memory(url, handle = curl::new_handle(timeout = 60, connecttimeout = 20))
      if (r$status_code != 200) stop("HTTP ", r$status_code)
      r
    }, error = function(e) e)
    if (!inherits(res, "error")) return(res)
    if (i == tries) stop(conditionMessage(res), " (", tries, " tries)")
    message("Fetch failed (try ", i, " of ", tries, "): ", conditionMessage(res), "; retrying")
    Sys.sleep(pause[min(i, length(pause))])
  }
}

# Hourly forecast (Open-Meteo, free, no key) at each stadium with a game in the
# next `days` days, written to raw_weather_hourly. Domes are fetched too; the
# SQL (36_game_weather.sql) marks them neutral. Like the side feeds, a failed
# fetch is a warning, not a stopped run: the table is left empty and the page
# shows no forecast. Only coordinates and dates are sent.
fetch_weather <- function(con, run_date, days = 7) {
  run_date <- as.Date(run_date)
  empty <- as.data.frame(setNames(replicate(length(WEATHER_COLUMNS), character(), simplify = FALSE),
                                  WEATHER_COLUMNS))
  games <- dbGetQuery(con, "
    SELECT s.game_id, CAST(s.gameday AS VARCHAR) AS gameday, s.stadium_id, st.lat, st.lon
    FROM raw_schedules s
    LEFT JOIN raw_stadiums st ON st.stadium_id = s.stadium_id
    WHERE CAST(s.gameday AS DATE) BETWEEN ? AND ?",
    params = list(run_date, run_date + days))
  missing <- unique(games$stadium_id[is.na(games$lat)])
  if (length(missing) > 0) warn_run(paste("No stadium location in config/stadiums.csv for",
                                          paste(missing, collapse = ", ")), title = "Weather")
  games <- games[!is.na(games$lat), ]
  rows <- empty
  if (nrow(games) > 0) {
    rows <- tryCatch({
      spots <- unique(games[, c("lat", "lon")])
      url <- paste0(
        "https://api.open-meteo.com/v1/forecast",
        "?latitude=", paste(spots$lat, collapse = ","),
        "&longitude=", paste(spots$lon, collapse = ","),
        "&hourly=temperature_2m,wind_speed_10m,wind_gusts_10m,precipitation_probability,precipitation",
        "&temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch",
        "&timezone=America%2FNew_York",
        "&start_date=", min(games$gameday), "&end_date=", format(as.Date(max(games$gameday)) + 1))
      res <- fetch_with_retry(url)
      body <- jsonlite::fromJSON(rawToChar(res$content), simplifyVector = FALSE)
      if (!is.null(body$hourly)) body <- list(body)  # one location comes back unwrapped
      fetched <- format(Sys.time(), "%Y-%m-%d %H:%M UTC", tz = "UTC")
      num <- function(x) vapply(x, function(v) if (is.null(v)) NA_real_ else as.numeric(v), numeric(1))
      per_spot <- lapply(seq_len(nrow(spots)), function(i) {
        h <- body[[i]]$hourly
        ids <- games$game_id[games$lat == spots$lat[i] & games$lon == spots$lon[i]]
        do.call(rbind, lapply(ids, function(id) data.frame(
          game_id = id, time = unlist(h$time), temp_f = num(h$temperature_2m),
          wind_mph = num(h$wind_speed_10m), gust_mph = num(h$wind_gusts_10m),
          precip_prob = num(h$precipitation_probability), precip_in = num(h$precipitation),
          fetched_at = fetched)))
      })
      do.call(rbind, per_spot)
    }, error = function(e) {
      warn_run(paste("Weather forecast fetch failed:", conditionMessage(e)), title = "Weather")
      empty
    })
  }
  rows <- lock_weather(con, rows)
  dbWriteTable(con, "raw_weather_hourly", rows, overwrite = TRUE)
  message("raw_weather_hourly: ", nrow(rows), " rows for ", length(unique(rows$game_id)), " games")
  invisible(rows)
}

# Kept forecasts (site/data/weather-locked.csv, committed with the site data):
# each game's kickoff-window hours (kickoff and the two hours after, as
# 36_game_weather.sql reads them) from the last fetch that had them. A game
# that has kicked off keeps its kept forecast, so its page shows the last
# forecast before kickoff; a game the fetch missed (a failed fetch) keeps its
# last one too. Only upcoming games the fetch returned are replaced.
lock_weather <- function(con, rows, path = "site/data/weather-locked.csv") {
  kick <- dbGetQuery(con, "
    SELECT game_id, CAST(gameday AS VARCHAR) || ' ' || left(CAST(gametime AS VARCHAR), 5) AS kickoff
    FROM raw_schedules WHERE gametime IS NOT NULL")
  kick$at <- as.POSIXct(kick$kickoff, format = "%Y-%m-%d %H:%M", tz = "America/New_York")
  in_window <- function(r) {
    k <- kick$at[match(r$game_id, kick$game_id)]
    t <- as.POSIXct(r$time, format = "%Y-%m-%dT%H:%M", tz = "America/New_York")
    !is.na(k) & !is.na(t) & t >= trunc(k, "hours") & t < trunc(k, "hours") + 3 * 3600
  }
  kept <- if (file.exists(path)) read.csv(path, colClasses = "character") else rows[0, ]
  kept <- kept[, WEATHER_COLUMNS]
  started <- kick$game_id[!is.na(kick$at) & kick$at <= Sys.time()]
  fresh <- rows[in_window(rows) & !(rows$game_id %in% started), ]
  kept <- kept[!(kept$game_id %in% fresh$game_id), ]
  out <- rbind(kept, fresh)
  out <- out[out$game_id %in% kick$game_id, ]  # seasons still loaded only
  out <- out[order(out$game_id, out$time), ]
  write.csv(out, path, row.names = FALSE)
  # The page reads only the kickoff window, so the kept hours stand in for a game's fetch.
  rbind(rows[!(rows$game_id %in% out$game_id), ], out)
}

# Run every .sql file in a folder, in file-name order (01_, 02_, 10_, ...).
build_models <- function(con, dir = "sql/models") {
  files <- sort(list.files(dir, pattern = "\\.sql$", full.names = TRUE))
  for (f in files) {
    sql <- paste(readLines(f, warn = FALSE), collapse = "\n")
    dbExecute(con, sql)
    message("built ", basename(f))
  }
  invisible(files)
}

# A data test is a query that must return zero rows. Any rows are failures.
run_data_tests <- function(con, dir = "sql/tests") {
  files <- sort(list.files(dir, pattern = "\\.sql$", full.names = TRUE))
  failed <- character()
  for (f in files) {
    sql <- paste(readLines(f, warn = FALSE), collapse = "\n")
    bad_rows <- dbGetQuery(con, sql)
    if (nrow(bad_rows) == 0) {
      message("PASS ", basename(f))
    } else {
      message("FAIL ", basename(f), " (", nrow(bad_rows), " rows)")
      print(utils::head(bad_rows, 10))
      failed <- c(failed, basename(f))
    }
  }
  if (length(failed) > 0) {
    stop(length(failed), " data test(s) failed: ", paste(failed, collapse = ", "))
  }
  invisible(TRUE)
}

# The focal team's next game on or after `on_date`. The report for that game
# uses the snapshot as of its week, i.e. only games from earlier weeks.
find_next_game <- function(con, team = "CHI", on_date = Sys.Date()) {
  game <- dbGetQuery(con, "
    SELECT game_id, season, week, game_type, gameday, team, opponent, is_home
    FROM stg_team_games
    WHERE team = ? AND gameday >= ?
    ORDER BY gameday
    LIMIT 1", params = list(team, as.Date(on_date)))
  if (nrow(game) == 0) {
    stop("No upcoming game for ", team, " on or after ", on_date,
         ". Season over? Pass --opponent=XXX --week=N to pick a matchup.")
  }
  game
}

# When the focal team has no game left (eliminated or season over), scout both
# sides of every game in the next scheduled week instead, so reports keep
# publishing through the playoffs.
find_next_week_matchups <- function(con, on_date = Sys.Date()) {
  dbGetQuery(con, "
    WITH next_week AS (
      SELECT season, week
      FROM stg_team_games
      WHERE gameday >= ?
      ORDER BY gameday
      LIMIT 1
    )
    SELECT g.game_id, g.season, g.week, g.game_type, g.gameday, g.team, g.opponent, g.is_home
    FROM stg_team_games g
    JOIN next_week w ON w.season = g.season AND w.week = g.week
    ORDER BY g.gameday, g.game_id, g.is_home", params = list(as.Date(on_date)))
}

# The league's current week: the week of the next game on or after `on_date`,
# whoever plays in it. The live page is for every team, so this week is
# published even when the focal team is on bye (its report jumps ahead to the
# focal team's next game). Empty off-season.
find_league_week <- function(con, on_date = Sys.Date()) {
  dbGetQuery(con, "
    SELECT season, week
    FROM stg_team_games
    WHERE gameday >= ?
    ORDER BY gameday
    LIMIT 1", params = list(as.Date(on_date)))
}

# The week an update run refreshes: the newest week already published in
# site/data (the Tuesday run's), as long as one of its games is still to be
# played on or after `on_date`. Empty when there is nothing left to refresh.
find_update_week <- function(con, on_date = Sys.Date(), site_dir = "site") {
  files <- list.files(file.path(site_dir, "data"), pattern = "^\\d{4}-week\\d{2}\\.json$")
  none <- data.frame(season = integer(), week = integer())
  if (length(files) == 0) return(none)
  latest <- sort(files, decreasing = TRUE)[1]
  season <- as.integer(substr(latest, 1, 4))
  week <- as.integer(substr(latest, 10, 11))
  open <- dbGetQuery(con, "SELECT count(*) AS n FROM stg_team_games
                           WHERE season = ? AND week = ? AND gameday >= ?",
                     params = list(season, week, as.Date(on_date)))$n
  if (open == 0) return(none)
  data.frame(season = season, week = week)
}

# Fill {{name}} placeholders in a .sql file and run it. Values are integers,
# team abbreviations checked by the caller, or strings built here, never free text.
run_sql_template <- function(con, file, ...) {
  sql <- paste(readLines(file, warn = FALSE), collapse = "\n")
  vals <- list(...)
  for (k in names(vals)) sql <- gsub(paste0("{{", k, "}}"), vals[[k]], sql, fixed = TRUE)
  dbExecute(con, sql)
}

# "Updated" stamp for the JSON exports, made in R rather than SQL: DuckDB's
# timestamp formatting failed to bind in CI (first Actions run, Nov 5, 2026).
updated_stamp <- function() format(Sys.time(), "%Y-%m-%d %H:%M UTC", tz = "UTC")

# Data for the live page (site/scout.html): one JSON file per report week with
# every team's numbers, plus data/index.json listing the weeks on disk. Runs
# after the data tests, so it only ever exports tested tables.
export_site_data <- function(con, season, week, focal_team, site_dir = "site") {
  stopifnot(grepl("^[A-Z]{2,3}$", focal_team))
  data_dir <- file.path(site_dir, "data")
  dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(normalizePath(data_dir), sprintf("%d-week%02d.json", as.integer(season), as.integer(week)))
  before <- if (file.exists(path)) jsonlite::fromJSON(path, simplifyVector = FALSE) else NULL
  run_sql_template(con, "sql/export/site_week.sql",
                   season = as.integer(season), week = as.integer(week),
                   focal_team = focal_team, path = path, updated = updated_stamp())
  freeze_started_games(con, season, week, path, before)
  run_sql_template(con, "sql/export/site_index.sql", dir = normalizePath(data_dir))
  message("exported ", path)
  export_private_stars(con, season, week)
  export_bets(con, season, week, site_dir)
  invisible(path)
}

# The Trends page (site/bets.html): the week's star picks with the trend checks
# behind them, and the prop streaks -> site/data/bets-<season>-week<NN>.json.
# Started games are frozen as the last run before kickoff wrote them, like the
# week file.
export_bets <- function(con, season, week, site_dir = "site") {
  data_dir <- file.path(site_dir, "data")
  dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(normalizePath(data_dir), sprintf("bets-%d-week%02d.json", as.integer(season), as.integer(week)))
  before <- if (file.exists(path)) jsonlite::fromJSON(path, simplifyVector = FALSE) else NULL
  run_sql_template(con, "sql/export/site_bets.sql", season = as.integer(season), week = as.integer(week),
                   path = path, updated = updated_stamp())
  freeze_started_games(con, season, week, path, before)
  message("exported ", path)
  invisible(path)
}

# Star picks and prop leans stay off the live page while they are tested
# (_shared/definitions.md, "Pick stars"): written to records/, outside site/.
RECORDS_DIR <- "records"
export_private_stars <- function(con, season, week, records_dir = RECORDS_DIR) {
  dir.create(records_dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(normalizePath(records_dir), sprintf("stars-%d-week%02d.json", as.integer(season), as.integer(week)))
  run_sql_template(con, "sql/export/private_stars.sql", season = as.integer(season),
                   week = as.integer(week), path = path, updated = updated_stamp())
  message("exported ", path, " (not published)")
  invisible(path)
}

# Game freeze: once a game kicks off, its two teams' rows on the week page
# stay as the last run before kickoff wrote them (scouting numbers, notes,
# lines, injuries, trends), so a run after the game can't rewrite what the
# page said going in. Team list, schedule, weather history and weather (kept
# by lock_weather()) are not frozen.
FREEZE_SKIP <- c("teams", "games", "weather_history", "weather")
freeze_started_games <- function(con, season, week, path, before) {
  if (is.null(before)) return(invisible())
  kick <- dbGetQuery(con, "
    SELECT game_id, home_team, away_team,
           CAST(gameday AS VARCHAR) || ' ' || left(CAST(gametime AS VARCHAR), 5) AS kickoff
    FROM raw_schedules WHERE CAST(season AS INTEGER) = ? AND CAST(week AS INTEGER) = ? AND gametime IS NOT NULL",
    params = list(as.integer(season), as.integer(week)))
  at <- as.POSIXct(kick$kickoff, format = "%Y-%m-%d %H:%M", tz = "America/New_York")
  kick <- kick[!is.na(at) & at <= Sys.time(), ]
  if (nrow(kick) == 0) return(invisible())
  teams <- c(kick$home_team, kick$away_team)
  hit <- function(r) isTRUE(r$team %in% teams) || isTRUE(r$game_id %in% kick$game_id) ||
    isTRUE(r$home_team %in% teams) || isTRUE(r$away_team %in% teams)
  after <- jsonlite::fromJSON(path, simplifyVector = FALSE)
  for (k in setdiff(names(after), FREEZE_SKIP)) {
    new <- after[[k]]; old <- before[[k]]
    if (!is.list(new) || !is.list(old) || !length(old) || !is.list(old[[1]])) next
    keep_new <- Filter(function(r) !(is.list(r) && hit(r)), new)
    keep_old <- Filter(function(r) is.list(r) && hit(r), old)
    after[[k]] <- c(keep_new, keep_old)
  }
  writeLines(jsonlite::toJSON(after, auto_unbox = TRUE, null = "null", na = "null", digits = NA), path)
  message("froze ", length(unique(teams)), " teams whose games have started")
  invisible()
}

# Writes site/data/predictions-<season>.json: the model's win % for every game,
# locked. The report week's games are added the first time a run sees them
# before game day, and a locked row is never rewritten, so a later run (or a
# model change) can't change a call after the fact. Results and grades are
# filled in from the schedule on every run.
export_predictions <- function(con, season, week, run_date, site_dir = "site", records_dir = RECORDS_DIR) {
  data_dir <- file.path(site_dir, "data")
  dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)
  dir.create(records_dir, showWarnings = FALSE, recursive = TRUE)
  public_path <- file.path(normalizePath(data_dir), sprintf("predictions-%d.json", as.integer(season)))
  # The full file, star picks included, is kept in records/ and is the lock
  # source; the site gets a copy. Before the first records/ copy exists, the
  # site's file is the lock source.
  path <- file.path(normalizePath(records_dir), sprintf("predictions-%d.json", as.integer(season)))
  if (!file.exists(path) && file.exists(public_path)) file.copy(public_path, path)
  if (file.exists(path)) {
    dbExecute(con, sprintf("CREATE OR REPLACE TABLE raw_prediction_locks AS
      SELECT game_id, model_home_win, market_home_win, home_line, total_line, model_version, locked_at
      FROM (SELECT unnest(games, recursive := true) FROM read_json('%s'))", path))
  } else {
    dbExecute(con, "CREATE OR REPLACE TABLE raw_prediction_locks (game_id VARCHAR, model_home_win DOUBLE,
      market_home_win DOUBLE, home_line DOUBLE, total_line DOUBLE, model_version VARCHAR, locked_at VARCHAR)")
  }
  # W2's calls are locked the same way, on their own clock (W2 arrived after
  # Elo's week 11 calls were locked). Files written before W2 have no w2 fields.
  # The star picks (39_pick_stars.sql) ride along; files written before them have none.
  dbExecute(con, "CREATE OR REPLACE TABLE raw_w2_locks (game_id VARCHAR, w2_home_win DOUBLE,
    w2_home_margin DOUBLE, w2_total DOUBLE, w2_fit_run_id VARCHAR, w2_locked_at VARCHAR,
    w2_ml_pick VARCHAR, w2_ml_price DOUBLE, w2_ml_chance DOUBLE, w2_ml_stars INTEGER,
    w2_total_pick VARCHAR, w2_total_line DOUBLE, w2_total_stars INTEGER)")
  if (file.exists(path)) {
    has_w2 <- tryCatch(nrow(dbGetQuery(con, sprintf("SELECT 1 FROM (SELECT unnest(games) AS g FROM read_json('%s'))
      WHERE g.w2_home_win IS NOT NULL LIMIT 1", path))) > 0, error = function(e) FALSE)
    if (has_w2) dbExecute(con, sprintf("INSERT INTO raw_w2_locks BY NAME
      SELECT COLUMNS(lambda c: c IN ('game_id', 'w2_home_win', 'w2_home_margin', 'w2_total', 'w2_fit_run_id',
                                'w2_locked_at', 'w2_ml_pick', 'w2_ml_price', 'w2_ml_chance', 'w2_ml_stars',
                                'w2_total_pick', 'w2_total_line', 'w2_total_stars'))
      FROM (SELECT unnest(games, recursive := true) FROM read_json('%s'))
      WHERE w2_home_win IS NOT NULL", path))
  }
  run_sql_template(con, "sql/export/site_predictions.sql", season = as.integer(season),
                   week = as.integer(week), run_date = format(as.Date(run_date)), path = path,
                   lock_before = lock_before(run_date), updated = updated_stamp())
  message("exported ", path)
  # Public copy: the same file. The stars went live with the Trends page
  # (site/bets.html), which shows their record by star level from it.
  file.copy(path, public_path, overwrite = TRUE)
  message("exported ", public_path)
  invisible(public_path)
}

# A game is locked only if it has not kicked off yet. Kickoff times are US
# Eastern (nflverse schedules), so "now" is too. A pretend --date runs as of
# that day's midnight.
lock_before <- function(run_date) {
  if (as.Date(run_date) == Sys.Date()) {
    return(format(Sys.time(), "%Y-%m-%d %H:%M", tz = "America/New_York"))
  }
  paste(format(as.Date(run_date)), "00:00")
}

# Report-card locks (site/data/report-card-locks-<season>.json): what each
# call said before a game, and the pregame numbers its grade uses. Loaded on
# every run (like the manual trades) so 31_report_card.sql grades a game from
# its locked rows; written by export_report_card_locks() after the models build.
REPORT_CARD_LOCK_COLUMNS <- c(
  season = "INTEGER", week = "INTEGER", team = "VARCHAR", game_id = "VARCHAR", call_no = "INTEGER",
  side = "VARCHAR", kind = "VARCHAR", call = "VARCHAR", said = "VARCHAR",
  p_rank = "INTEGER", p_teams = "INTEGER", p_flag = "BOOLEAN", p_id = "VARCHAR", p_name = "VARCHAR",
  p_bucket = "VARCHAR", p_bucket_type = "VARCHAR", p_bucket2 = "VARCHAR", p_num = "DOUBLE",
  p_prior_sum = "DOUBLE", p_prior_n = "INTEGER", locked_at = "VARCHAR")

load_report_card_locks <- function(con, site_dir = "site") {
  files <- sort(Sys.glob(file.path(site_dir, "data", "report-card-locks-*.json")))
  cols <- paste(sprintf("%s %s", names(REPORT_CARD_LOCK_COLUMNS), REPORT_CARD_LOCK_COLUMNS), collapse = ", ")
  dbExecute(con, sprintf("CREATE OR REPLACE TABLE raw_report_card_locks (%s)", cols))
  if (length(files) > 0) {
    spec <- paste(sprintf("'%s': '%s'", names(REPORT_CARD_LOCK_COLUMNS), REPORT_CARD_LOCK_COLUMNS), collapse = ", ")
    for (f in files) {
      dbExecute(con, sprintf("INSERT INTO raw_report_card_locks BY NAME
        SELECT * FROM read_json('%s', format = 'array', columns = {%s})", normalizePath(f), spec))
    }
  }
  n <- dbGetQuery(con, "SELECT COUNT(DISTINCT game_id || team) AS n FROM raw_report_card_locks")$n
  message("raw_report_card_locks: ", n, " locked matchups")
  invisible(n)
}

# Rewrites each season's lock file: rows already in it for games that have
# kicked off stay exactly as they are; every game that hasn't kicked off gets
# this run's calls, so the rows kept are the last run's before kickoff. Only a
# run for today writes (a pretend --date would lock today's data as the past).
export_report_card_locks <- function(con, run_date, site_dir = "site") {
  if (as.Date(run_date) != Sys.Date()) {
    message("report-card locks: not written for a pretend --date")
    return(invisible(NULL))
  }
  data_dir <- file.path(site_dir, "data")
  dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)
  cutoff <- lock_before(run_date)
  started <- sprintf("(SELECT game_id FROM raw_schedules
      WHERE gametime IS NOT NULL
        AND strptime(CAST(gameday AS VARCHAR) || ' ' || left(CAST(gametime AS VARCHAR), 5), '%%Y-%%m-%%d %%H:%%M')
            <= strptime('%s', '%%Y-%%m-%%d %%H:%%M'))", cutoff)
  cols <- paste(names(REPORT_CARD_LOCK_COLUMNS), collapse = ", ")
  dbExecute(con, sprintf("CREATE OR REPLACE TEMP TABLE report_card_locks_next AS
    SELECT %s FROM raw_report_card_locks WHERE game_id IN %s
    UNION ALL BY NAME
    SELECT f.* EXCLUDE (locked_at), COALESCE(
             -- keep the stamp of a pending row whose calls haven't changed
             (SELECT any_value(l.locked_at) FROM raw_report_card_locks l
              WHERE l.game_id = f.game_id AND l.team = f.team AND l.call_no = f.call_no AND l.said = f.said),
             '%s') AS locked_at
    FROM (SELECT *, NULL AS locked_at FROM report_card_pregame_fresh) f
    WHERE f.game_id NOT IN %s
      AND f.game_id IN (SELECT game_id FROM raw_schedules WHERE result IS NULL)",
    cols, started, updated_stamp(), started))
  seasons <- dbGetQuery(con, "SELECT DISTINCT season FROM report_card_locks_next ORDER BY 1")$season
  for (season in seasons) {
    path <- file.path(normalizePath(data_dir), sprintf("report-card-locks-%d.json", as.integer(season)))
    dbExecute(con, sprintf("COPY (SELECT %s FROM report_card_locks_next WHERE season = %d
      ORDER BY week, game_id, team, call_no) TO '%s' (FORMAT JSON, ARRAY true)", cols, as.integer(season), path))
    message("exported ", path)
  }
  invisible(seasons)
}

# Writes site/data/report-cards-<season>.json: every graded matchup of the
# season (the condensed notes and what happened) for the archive page.
export_report_cards <- function(con, season, site_dir = "site") {
  data_dir <- file.path(site_dir, "data")
  dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(normalizePath(data_dir), sprintf("report-cards-%d.json", as.integer(season)))
  run_sql_template(con, "sql/export/site_report_cards.sql", season = as.integer(season), path = path,
                   updated = updated_stamp())
  message("exported ", path)
  invisible(path)
}

# Writes site/data/recap-<season>.json: every completed game of the season,
# with its big moments, leaders and breakouts, the pregame calls next to the
# result, and each week's game of the week, for the Game recap page.
export_recap <- function(con, season, site_dir = "site") {
  data_dir <- file.path(site_dir, "data")
  dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(normalizePath(data_dir), sprintf("recap-%d.json", as.integer(season)))
  run_sql_template(con, "sql/export/site_recap.sql", season = as.integer(season), path = path,
                   updated = updated_stamp())
  message("exported ", path)
  invisible(path)
}

# The generated first draft of the staff notes for one opponent, as Markdown in
# site/notes/drafts/. The wording comes from sql/models/30_draft_notes.sql. To
# publish your own version, copy it to site/notes/ (same file name) and edit;
# the live page shows site/notes/ first and falls back to the draft.
write_draft_notes <- function(con, game, dir = "site/notes/drafts") {
  stopifnot(grepl("^[A-Z]{2,3}$", game$opponent))
  lines <- dbGetQuery(con, "
    SELECT kind, text FROM draft_notes
    WHERE season = ? AND week = ? AND team = ?
    ORDER BY line", params = list(game$season, game$week, game$opponent))
  if (nrow(lines) == 0) {
    message("No draft notes for ", game$opponent, " (no games yet this season)")
    return(invisible(NULL))
  }
  body <- ifelse(lines$kind == "h", paste("##", lines$text),
          ifelse(lines$kind == "li", paste("-", lines$text), lines$text))
  dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  path <- file.path(dir, paste0(report_slug(game$season, game$week, game$opponent), ".md"))
  writeLines(c(sprintf("# %s, Week %d (draft)", game$opponent, as.integer(game$week)),
               "Draft: generated from the data. Edit it and save it as site/notes/<same name> to publish your version.",
               body), path)
  message("draft notes: ", path)
  invisible(path)
}

# The trade check, printed to the run log. Lists every player who joined or
# left either team this season before this game (trades, plus moves seen in
# weekly rosters), and warns when one was a regular for the opponent: the
# report's season (and maybe last-4) numbers were built with a roster that no
# longer exists. On GitHub Actions the warnings also show as annotations on
# the run's summary page. Same rows as the report's Roster changes box.
check_trades <- function(con, game) {
  moves <- dbGetQuery(con, "
    SELECT * FROM trade_impact
    WHERE season = ? AND as_of_week = ? AND trade_date < ?
      AND (from_team IN (?, ?) OR to_team IN (?, ?))
    ORDER BY trade_date, player_name",
    params = list(game$season, game$week, as.Date(game$gameday),
                  game$team, game$opponent, game$team, game$opponent))
  status <- dbGetQuery(con, "SELECT * FROM trade_feed_status")
  if (!isTRUE(as.logical(status$feeds_ok))) {
    warn_run("Trade check incomplete: the trade or roster feed failed (see raw_feed_status)")
  }
  if (nrow(moves) == 0) {
    message("Trade check: no in-season moves involving ", game$team, " or ", game$opponent)
    return(invisible(moves))
  }
  for (i in seq_len(nrow(moves))) {
    m <- moves[i, ]
    message(sprintf("Trade check: %s %s %s %s -> %s (%s)%s", format(as.Date(m$trade_date)),
                    ifelse(is.na(m$position), "", m$position), m$player_name,
                    m$from_team, m$to_team, m$move_type, if (isTRUE(as.logical(m$is_key))) " [regular]" else ""))
  }
  key <- moves[moves$is_key & (moves$from_team == game$opponent | moves$to_team == game$opponent), ]
  if (nrow(key) > 0) {
    warn_run(sprintf("%s week %d: %s changed teams; %s's tendencies are partly from before",
                     game$opponent, game$week, paste(key$player_name, collapse = ", "), game$opponent))
  }
  roster_only <- moves[moves$move_type == "roster move" & moves$is_key, ]
  if (nrow(roster_only) > 0) {
    warn_run(sprintf("Seen in weekly rosters but not in any trade list: %s. If it was a trade, add it to config/trades_manual.csv",
                     paste(sprintf("%s (%s -> %s)", roster_only$player_name, roster_only$from_team,
                                   roster_only$to_team), collapse = ", ")))
  }
  invisible(moves)
}

# The league-wide roster check, on every run (Tuesday's report and the
# Thu/Sat/Sun/Mon updates). check_trades() only looks at the two teams in the
# report's game; this lists every team switch in the weekly rosters, for all
# 32 teams, that no trade list explains yet, first seen in the last `days`
# days. Each one is either a trade to add to config/trades_manual.csv or a
# waiver claim/signing to leave alone. Only moves on or before the season's
# trade deadline are listed: after it, stg_trades calls every switch
# 'waivers/FA', so the list empties and the issue closes itself. A move drops off this list once its
# trade is in the CSV (stg_trades keeps the listed trade instead).
# Writes the list to `out` (Markdown) for the workflow's "Trades to confirm"
# issue, and to the run's summary page on GitHub Actions.
check_league_moves <- function(con, run_date, days = 14, out = "data/roster-moves-to-confirm.md") {
  moves <- dbGetQuery(con, "
    SELECT trade_date, from_team, to_team, player_name, position
    FROM stg_trades
    WHERE move_type = 'roster move'   -- after the deadline it's 'waivers/FA', never a trade
      AND trade_date >= ?
    ORDER BY trade_date, to_team, player_name",
    params = list(as.Date(run_date) - days))
  dir.create(dirname(out), showWarnings = FALSE, recursive = TRUE)
  if (nrow(moves) == 0) {
    message("League roster check: no possible trades to confirm (every team switch in the last ", days,
            " days is on a trade list or came after the trade deadline)")
    writeLines(character(), out)
    return(invisible(moves))
  }
  rows <- sprintf("| %s | %s | %s | %s | %s |", format(as.Date(moves$trade_date)),
                  ifelse(is.na(moves$position), "", moves$position), moves$player_name,
                  moves$from_team, moves$to_team)
  body <- c(
    sprintf("Run of %s: %d team switch%s in the weekly rosters (last %d days) that no trade list has.",
            format(as.Date(run_date)), nrow(moves), if (nrow(moves) == 1) "" else "es", days),
    "If one was a trade, add a row to `config/trades_manual.csv` (date from the NFL.com tracker).",
    "Waiver claims and signings need nothing: they already show in the Roster changes box as roster moves.",
    "Dates are the day after the old team's last game with him, not the trade date.",
    "", "| Seen from | Pos | Player | From | To |", "|---|---|---|---|---|", rows)
  writeLines(body, out)
  summary <- Sys.getenv("GITHUB_STEP_SUMMARY")
  if (nzchar(summary)) cat(c("## Trades to confirm", "", body, ""), file = summary, sep = "\n", append = TRUE)
  warn_run(sprintf("Seen in weekly rosters but not in any trade list (all teams, last %d days): %s. If any was a trade, add it to config/trades_manual.csv",
                   days, paste(sprintf("%s (%s -> %s)", moves$player_name, moves$from_team, moves$to_team),
                               collapse = ", ")),
           title = "League roster check")
  invisible(moves)
}

# Edge alerts (sql/models/41_edge_alerts.sql): writes every alert of the season
# to records/edge-alerts-<season>.json (not published, like the star picks), and
# the open alerts for games not yet played to `out` (Markdown) for the
# workflow's "Edge alerts" issue, so they reach Chris by email. The keys line
# (game|market|pick, one per open alert of tier 'alert' or 'strong') lets the
# workflow comment only when a new alert appears. Rules: _shared/definitions.md,
# "Edge alerts".
write_edge_alerts <- function(con, run_date, out = "data/edge-alerts.md", records_dir = RECORDS_DIR) {
  dir.create(dirname(out), showWarnings = FALSE, recursive = TRUE)
  seasons <- dbGetQuery(con, "SELECT DISTINCT season FROM edge_alerts ORDER BY season")$season
  for (season in seasons) {
    dir.create(records_dir, showWarnings = FALSE, recursive = TRUE)
    path <- file.path(normalizePath(records_dir), sprintf("edge-alerts-%d.json", as.integer(season)))
    run_sql_template(con, "sql/export/private_edge_alerts.sql", season = as.integer(season),
                     path = path, updated = updated_stamp())
    message("exported ", path, " (not published)")
  }
  open <- dbGetQuery(con, "
    SELECT * FROM edge_alerts
    WHERE tier IS NOT NULL AND NOT is_complete AND kickoff > now()::TIMESTAMP
    ORDER BY CASE tier WHEN 'strong' THEN 1 WHEN 'alert' THEN 2 ELSE 3 END, market DESC, edge_pts DESC")
  rec <- dbGetQuery(con, "
    SELECT market, tier, count(*) AS n,
           count(*) FILTER (WHERE clv_pts > 0) AS beat_close, count(*) FILTER (WHERE clv_pts < 0) AS lost_close,
           avg(clv_pts) AS avg_clv,
           count(*) FILTER (WHERE result_at_pick = 'W') AS w, count(*) FILTER (WHERE result_at_pick = 'L') AS l,
           count(*) FILTER (WHERE result_at_pick = 'P') AS p
    FROM edge_alerts WHERE tier IS NOT NULL AND is_complete
    GROUP BY market, tier ORDER BY market DESC, CASE tier WHEN 'strong' THEN 1 WHEN 'alert' THEN 2 ELSE 3 END")
  if (nrow(open) == 0) {
    message("Edge alerts: none open")
    writeLines(character(), out)
    return(invisible(open))
  }
  fmt_price <- function(p) ifelse(is.na(p), "", ifelse(p > 0, paste0("+", p), as.character(p)))
  fmt_kick <- function(k) format(as.POSIXct(k, tz = "UTC"), "%a %b %d %H:%M", tz = "America/Chicago")
  row <- function(r) sprintf("| %s | %s | %s @ %s | **%s** (%s, %s) | %s | %s | %s | %s |",
                             r$tier, fmt_kick(r$kickoff), r$away_team, r$home_team, r$pick_label,
                             fmt_price(r$price), ifelse(is.na(r$book), "consensus", r$book),
                             r$w2_number, sprintf("%.1f", r$edge_pts),
                             ifelse(is.na(r$latest_line), "", sprintf("%s (%.1f left)", r$latest_line, r$edge_now_pts)),
                             paste(grep("^Now ", r$reasons[[1]][-1], invert = TRUE, value = TRUE), collapse = "; "))
  rows <- vapply(seq_len(nrow(open)), function(i) row(open[i, ]), character(1))
  bet <- open$tier %in% c("strong", "alert")
  keys <- sort(paste(open$game_id[bet], open$market[bet], open$pick[bet], sep = "|"))
  record <- if (nrow(rec) == 0) "No graded alerts yet: the record starts with the first finished game." else
    c("| Market | Tier | Alerts | Beat the close | Lost to it | Avg CLV (pts) | W-L-P at the early line |",
      "|---|---|---|---|---|---|---|",
      sprintf("| %s | %s | %d | %d | %d | %+.1f | %d-%d-%d |", rec$market, rec$tier, rec$n, rec$beat_close,
              rec$lost_close, rec$avg_clv, rec$w, rec$l, rec$p))
  body <- c(
    sprintf("Run of %s. W2 vs the early-week line for games not yet played (times Central).", format(as.Date(run_date))),
    "**strong** / **alert** = total 9+ / 6+ points off W2 at a line you can bet (DraftKings or FanDuel). **watch** = total 4-6 off, or spread 3+ off (tracked, not a bet: W2's spreads showed no edge against closing lines).",
    "The early line is the week's first snapshot with W2 (Tuesday 8 AM). \"Now\" is the newest snapshot: the edge left if you bet today.",
    "", "| Tier | Kickoff | Game | Early pick (price, book) | W2 | Edge (pts) | Now | Notes |",
    "|---|---|---|---|---|---|---|---|", rows,
    "", "### Record so far (graded at the early line; CLV = points the line moved toward W2 by the close)", "",
    record, "",
    "Not financial advice. Rules: `_shared/definitions.md`, \"Edge alerts\". Full list: `records/edge-alerts-<season>.json`.",
    sprintf("<!-- edge-alert-keys: %s -->", paste(keys, collapse = " ")))
  writeLines(body, out)
  summary <- Sys.getenv("GITHUB_STEP_SUMMARY")
  if (nzchar(summary)) cat(c("## Edge alerts", "", body, ""), file = summary, sep = "\n", append = TRUE)
  message("Edge alerts: ", sum(bet), " to bet, ", sum(!bet), " to watch")
  invisible(open)
}

warn_run <- function(text, title = "Trade check") {
  message("WARNING: ", text)
  if (identical(Sys.getenv("GITHUB_ACTIONS"), "true")) cat("::warning title=", title, "::", text, "\n", sep = "")
}

# TRUE once the game's kickoff (schedule time, US Eastern) has passed.
game_started <- function(game_id, db_path = "data/nfl.duckdb") {
  if (is.null(game_id) || is.na(game_id)) return(FALSE)
  con <- DBI::dbConnect(duckdb::duckdb(), db_path, read_only = TRUE)
  on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
  k <- DBI::dbGetQuery(con, "SELECT CAST(gameday AS VARCHAR) || ' ' || left(CAST(gametime AS VARCHAR), 5) AS kickoff
                             FROM raw_schedules WHERE game_id = ? AND gametime IS NOT NULL", params = list(game_id))
  if (nrow(k) == 0) return(FALSE)
  at <- as.POSIXct(k$kickoff[1], format = "%Y-%m-%d %H:%M", tz = "America/New_York")
  !is.na(at) && at <= Sys.time()
}

report_slug <- function(season, week, opponent) {
  sprintf("%d-week%02d-%s", as.integer(season), as.integer(week), opponent)
}

# Render the one-pager for one opponent. Writes site/reports/<slug>.html (and
# .pdf when Chrome is available) and returns the slug.
render_report <- function(game, db_path = "data/nfl.duckdb", out_dir = "site/reports", force = FALSE) {
  slug <- report_slug(game$season, game$week, game$opponent)
  dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
  # Report freeze: once the game kicks off, the one-pager stays as the last
  # render before kickoff (like the live page). A manual --opponent run forces it.
  if (!force && file.exists(file.path(out_dir, paste0(slug, ".html"))) && game_started(game$game_id, db_path)) {
    message("kept ", slug, ": the game has started")
    return(slug)
  }

  args <- c(
    "render", "opponent_report.qmd",
    "--output", paste0(slug, ".html"),
    "-P", paste0("opponent:", game$opponent),
    "-P", paste0("focal_team:", game$team),
    "-P", paste0("season:", game$season),
    "-P", paste0("week:", game$week),
    "-P", paste0("gameday:", format(as.Date(game$gameday))),
    "-P", paste0("is_home:", tolower(as.character(game$is_home))),
    "-P", paste0("db_path:", normalizePath(db_path))
  )
  # Render from inside report/ so Quarto finds report.css and the figures.
  old_wd <- setwd("report")
  on.exit(setwd(old_wd), add = TRUE)
  status <- system2("quarto", args)
  setwd(old_wd)
  if (status != 0) stop("quarto render failed for ", slug)

  html <- file.path(out_dir, paste0(slug, ".html"))
  file.rename(file.path("report", paste0(slug, ".html")), html)
  print_pdf(html)
  message("rendered ", html)
  slug
}

# One-pagers for every team in the live page's week, so any fan can print one
# from the scouting page: each offense, scouted for the team it plays. They go
# to site/reports/teams/ (the Bears archive in site/reports/ is untouched) and
# only this week's are kept, so the repo doesn't grow by 32 files a week.
# `games` is one row per team per game (stg_team_games); each row renders its
# opponent, like render_report(). Rows in `skip` (already rendered for the
# archive) are left out. One failed render is a warning, not a stopped run.
render_league_reports <- function(games, db_path = "data/nfl.duckdb", skip = NULL,
                                  out_dir = "site/reports/teams") {
  if (nrow(games) == 0) return(invisible(character()))
  key <- function(g) paste(g$season, g$week, g$team, g$opponent)
  if (!is.null(skip) && nrow(skip) > 0) games <- games[!key(games) %in% key(skip), ]
  want <- report_slug(games$season, games$week, games$opponent)
  dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
  old <- list.files(out_dir, pattern = "\\.(html|pdf)$", full.names = TRUE)
  unlink(old[!sub("\\.(html|pdf)$", "", basename(old)) %in% want])
  done <- character()
  for (i in seq_len(nrow(games))) {
    slug <- tryCatch(render_report(games[i, ], db_path, out_dir), error = function(e) {
      warn_run(conditionMessage(e), title = "Team one-pager")
      NA_character_
    })
    done <- c(done, slug)
  }
  message(sprintf("team one-pagers: %d of %d rendered in %s", sum(!is.na(done)), nrow(games), out_dir))
  invisible(done[!is.na(done)])
}

# PDF = the same HTML printed by headless Chrome, so both formats match.
# Skipped (with a message) if no Chrome is installed.
print_pdf <- function(html) {
  chrome <- Sys.getenv("CHROME_PATH", unset = "")
  if (chrome == "") {
    candidates <- c("google-chrome", "google-chrome-stable", "chromium", "chromium-browser")
    found <- Sys.which(candidates)
    chrome <- unname(found[found != ""][1])
  }
  if (is.na(chrome) || chrome == "") {
    message("no Chrome found; skipping PDF")
    return(invisible(NULL))
  }
  pdf <- sub("\\.html$", ".pdf", html)
  system2(chrome, c("--headless", "--disable-gpu", "--no-sandbox",
                    "--no-pdf-header-footer",
                    paste0("--print-to-pdf=", normalizePath(dirname(pdf)), "/", basename(pdf)),
                    paste0("file://", normalizePath(html))),
          stdout = FALSE, stderr = FALSE)
  invisible(pdf)
}

# Rebuild the landing page (latest report + archive) from the reports folder.
# The archive is just every report file on disk, newest first. `latest` is the
# report the landing page features; by default the newest file by name.
build_site <- function(site_dir = "site", latest = NULL) {
  files <- list.files(file.path(site_dir, "reports"), pattern = "\\.html$")
  if (length(files) == 0) stop("no reports to publish")
  slugs <- sort(sub("\\.html$", "", files), decreasing = TRUE)
  parts <- regmatches(slugs, regexec("^(\\d{4})-week(\\d{2})-([A-Z]+)$", slugs))
  rows <- vapply(seq_along(slugs), function(i) {
    p <- parts[[i]]
    pdf <- file.exists(file.path(site_dir, "reports", paste0(slugs[i], ".pdf")))
    sprintf('<li><a href="reports/%s.html">%s Week %d: %s</a>%s</li>',
            slugs[i], p[2], as.integer(p[3]), p[4],
            if (pdf) sprintf(' · <a href="reports/%s.pdf">PDF</a>', slugs[i]) else "")
  }, character(1))
  if (is.null(latest)) latest <- slugs[1]
  if (!latest %in% slugs) stop("latest report ", latest, " not found in ", site_dir, "/reports")

  template <- paste(readLines(file.path(site_dir, "index_template.html"), warn = FALSE),
                    collapse = "\n")
  page <- gsub("{{LATEST}}", latest, template, fixed = TRUE)
  page <- sub("{{ARCHIVE}}", paste(rows, collapse = "\n"), page, fixed = TRUE)
  page <- sub("{{UPDATED}}", format(Sys.time(), "%Y-%m-%d %H:%M UTC", tz = "UTC"), page, fixed = TRUE)
  writeLines(page, file.path(site_dir, "index.html"))
  message("site index: latest = ", latest, ", ", length(slugs), " report(s) in archive")
  invisible(latest)
}
