# Formatting helpers and labels for the one-pager. Plain-language wording lives
# here so every panel says things the same way.

SITUATION_LABELS <- c(
  early_down     = "Early downs",
  third_short    = "3rd & 1-3",
  third_medium   = "3rd & 4-6",
  third_long     = "3rd & 7+",
  red_zone       = "Red zone",
  two_minute     = "2-minute",
  trailing_8plus = "Trailing by 8+",
  all_neutral    = "All neutral downs"
)

# "... passes {phrase}" in sentences
SITUATION_PHRASES <- c(
  early_down     = "on early downs",
  third_short    = "on 3rd & 1-3",
  third_medium   = "on 3rd & 4-6",
  third_long     = "on 3rd & 7+",
  red_zone       = "in the red zone",
  two_minute     = "in the 2-minute drill",
  trailing_8plus = "when trailing by 8+",
  all_neutral    = "on neutral downs"
)

# "On early downs, ..." at the start of a sentence
SITUATION_LEADS <- c(
  early_down     = "On early downs",
  third_short    = "On 3rd & 1-3",
  third_medium   = "On 3rd & 4-6",
  third_long     = "On 3rd & 7+",
  red_zone       = "In the red zone",
  two_minute     = "In the 2-minute drill",
  trailing_8plus = "Down 8 or more",
  all_neutral    = "On neutral downs"
)

METRIC_LABELS <- c(
  pass_rate    = "Pass rate",
  proe         = "Passes vs. expected",
  shotgun_rate = "In shotgun",
  epa_play     = "EPA per play",
  epa_pass     = "EPA per dropback",
  epa_run      = "EPA per run"
)

MIN_N <- 30  # below this, a number is shown but marked as a small sample

ordinal <- function(x) {
  x <- as.integer(x)
  suffix <- ifelse(x %% 100 %in% 11:13, "th",
            c("th", "st", "nd", "rd", rep("th", 6))[x %% 10 + 1])
  paste0(x, suffix)
}

fmt_value <- function(value, metric) {
  ifelse(is.na(value), "–",
  ifelse(metric %in% c("pass_rate", "shotgun_rate"), sprintf("%.0f%%", 100 * value),
  ifelse(metric == "proe", sprintf("%+.0f pts", 100 * value),
         sprintf("%+.2f", round(value, 2) + 0))))  # + 0 turns -0.00 into 0.00
}

fmt_rank <- function(rank, teams = 32) {
  ifelse(is.na(rank), "–", ordinal(rank))
}

fmt_n <- function(n) {
  ifelse(is.na(n), "–",
  ifelse(n < MIN_N, sprintf('<span class="small-n">%d*</span>', as.integer(n)),
         as.character(as.integer(n))))
}

# Rank 1 = highest value. For tendencies, "highest" is just a direction, not
# good or bad, so sentences say "most" / "fewest" instead of "best" / "worst".
rank_phrase <- function(rank, teams, metric) {
  high <- rank <= teams / 2
  pos <- if (high) rank else teams - rank + 1
  word <- switch(metric,
    pass_rate = if (high) "most pass-heavy" else "most run-heavy",
    proe = if (high) "most pass-heavy vs. expected" else "most run-heavy vs. expected",
    shotgun_rate = if (high) "most shotgun" else "least shotgun",
    epa_play = if (high) "most efficient offense" else "least efficient offense",
    epa_pass = if (high) "most efficient passing game" else "least efficient passing game",
    epa_run  = if (high) "most efficient running game" else "least efficient running game")
  if (pos == 1) paste0("the NFL's ", word) else paste0(ordinal(pos), "-", word)
}

# One plain sentence per "3 things to know" row: what they do, how unusual it
# is, and what it means for the defense. The last part is a fixed phrase per
# metric and direction, so it never says more than the number does.
three_things_sentence <- function(row) {
  lead <- SITUATION_LEADS[[row$situation]]
  val <- fmt_value(row$value, row$metric)
  avg <- fmt_value(row$league_avg, row$metric)
  high <- row$league_rank <= row$league_teams / 2
  what <- switch(row$metric,
    pass_rate    = sprintf("they throw %s of the time", val),
    proe         = sprintf("they pass %.0f pts %s than expected",
                           abs(100 * row$value), if (row$value >= 0) "more" else "less"),
    shotgun_rate = sprintf("they line up in shotgun %s of the time", val),
    epa_play     = sprintf("they gain %s EPA per play", val),
    epa_pass     = sprintf("their passes gain %s EPA per dropback", val),
    epa_run      = sprintf("their runs gain %s EPA per carry", val))
  vs <- if (row$metric == "proe") "" else sprintf(" (league %s)", avg)
  why <- switch(row$metric,
    pass_rate    = if (high) "Expect a pass." else "Expect a run.",
    proe         = if (high) "Expect a pass." else "Expect a run.",
    shotgun_rate = if (high) "Shotgun doesn't tip a pass." else "Under center is common here.",
    "")  # EPA: the rank words already say strength or weakness
  sprintf("<strong>%s, %s</strong>, %s%s.%s <span class=\"n\">%d plays</span>",
          lead, what, rank_phrase(row$league_rank, row$league_teams, row$metric), vs,
          if (nzchar(why)) paste0(" ", why) else "",
          as.integer(row$n))
}

# "Bears favored by 3.5" / "Packers favored by 2" / "Pick'em", from the focal
# team's line in betting notation (favorite negative).
line_phrase <- function(line, focal_nick, opp_nick) {
  if (is.na(line)) return(NA_character_)
  if (line == 0) return("Pick'em")
  sprintf("%s favored by %g", if (line < 0) focal_nick else opp_nick, abs(line))
}

# A 1-32 rank as a small bar: a track from `left` to `right` with a dot at the
# team's percentile (pctile 1 = highest value = right end). `tone` colors the
# dot: "neutral" (team color) for tendencies, "good"/"bad" for efficiency.
rank_bar <- function(pctile, left, right, tone = "neutral") {
  if (is.na(pctile)) return("")
  sprintf('<span class="rankbar"><span class="end">%s</span><span class="track"><span class="dot %s" style="left: %.0f%%;"></span></span><span class="end">%s</span></span>',
          left, tone, 100 * pctile, right)
}

# Efficiency tone, on the same cut-offs as efficiency_word(): top quarter
# good, bottom quarter bad, the middle neutral.
efficiency_tone <- function(pctile) {
  if (is.na(pctile)) "neutral" else if (pctile >= 0.75) "good" else if (pctile <= 0.25) "bad" else "neutral"
}

# One word for how good an offense is from its EPA percentile.
efficiency_word <- function(pctile) {
  if (is.na(pctile)) "Not enough plays" else if (pctile >= 0.75) "Above average" else
    if (pctile <= 0.25) "Below average" else "About average"
}

# Tendency shift rule: last 4 games differ from season to date by at least
# 5 points (rates) or 0.10 (EPA), with at least MIN_N plays in the last 4.
shift_threshold <- function(metric) ifelse(grepl("^epa", metric), 0.10, 0.05)

theme_report <- function() {
  ggplot2::theme_minimal(base_size = 9) +
    ggplot2::theme(
      panel.grid.minor = ggplot2::element_blank(),
      panel.grid.major.y = ggplot2::element_blank(),
      axis.title = ggplot2::element_text(size = 8, colour = "grey35"),
      legend.position = "top",
      legend.title = ggplot2::element_blank(),
      legend.margin = ggplot2::margin(0, 0, 0, 0),
      plot.margin = ggplot2::margin(2, 4, 2, 2),
      panel.spacing.x = ggplot2::unit(14, "pt")
    )
}

MAX_MOVES <- 5
KEY_MARK <- "&#9888;"  # warning sign, as an HTML entity so the R locale doesn't matter

# Roster changes panel. `moves` is trade_impact for this report: every player
# who joined or left either team this season before the game. Trades are all
# listed; moves seen only in weekly rosters are listed when the player was a
# regular, so depth churn doesn't crowd the page.
trades_panel <- function(moves, opp, focal, feed, gameday) {
  moves <- moves[moves$move_type == "trade" | moves$is_key, ]
  out <- character()
  key_opp <- moves[moves$is_key & (moves$from_team == opp | moves$to_team == opp), ]

  key_focal <- moves[moves$is_key & (moves$from_team == focal | moves$to_team == focal), ]
  any_opp <- any(moves$from_team == opp | moves$to_team == opp)
  title <- if (nrow(key_opp) > 0) {
    sprintf("Roster changes: %s %s", opp, paste(move_phrase(key_opp, opp), collapse = ", "))
  } else if (any_opp) {
    sprintf("Roster changes: no %s regulars have moved", opp)
  } else {
    sprintf("Roster changes: no in-season trades for %s", opp)
  }
  if (nrow(key_focal) > 0) {
    title <- paste0(title, "; ", focal, " ", paste(move_phrase(key_focal, focal), collapse = ", "))
  }
  # Unless one of the opponent's regulars moved (then its numbers mix before
  # and after, and the full table matters), the panel is one line.
  if (nrow(key_opp) == 0) {
    shown <- utils::head(moves[order(!moves$is_key, -as.numeric(as.Date(moves$trade_date))), ], 3)
    side <- ifelse(shown$to_team == opp | shown$from_team == opp, opp, focal)
    joined <- shown$to_team == side
    items <- sprintf("%s %s %s%s %s, %s (%s)", side, ifelse(joined, "added", "lost"),
                     ifelse(shown$is_key, paste0('<span class="key" title="regular before the move">', KEY_MARK, "</span> "), ""),
                     ifelse(is.na(shown$position), "", shown$position), shown$player_name,
                     ifelse(joined, paste("from", shown$from_team), paste("to", shown$to_team)),
                     format(as.Date(shown$trade_date), "%b %e"))
    lead <- if (any_opp) sprintf("no %s regulars moved", opp) else sprintf("none for %s", opp)
    more <- nrow(moves) - nrow(shown)
    text <- paste0("<strong>Roster changes:</strong> ", lead,
                   if (nrow(shown) > 0) paste0(". ", paste(items, collapse = "; ")) else "",
                   if (more > 0) sprintf("; %d more in the run log", more) else "", ".")
    if (!isTRUE(as.logical(feed$feeds_ok))) {
      text <- paste(text, '<span class="n">The trade or roster feed failed this run, so this may be incomplete.</span>')
    }
    return(sprintf('<p class="oneline">%s</p>', text))
  }
  out <- c(out, sprintf("<h3>%s</h3>", title))

  # At most MAX_MOVES rows keep the report on one page: regulars first, then
  # the most recent. The run log (check_trades) always lists every move.
  hidden <- max(nrow(moves) - MAX_MOVES, 0)
  moves <- utils::head(moves[order(!moves$is_key, -as.numeric(as.Date(moves$trade_date))), ], MAX_MOVES)

  if (nrow(moves) > 0) {
    # Each row is told from the side of the team in this matchup.
    side <- ifelse(moves$to_team == opp | moves$from_team == opp, opp, focal)
    joined <- moves$to_team == side
    since <- ifelse(joined, moves$to_games_since, moves$from_games_since)
    played <- ifelse(joined, moves$to_games, moves$from_games)
    rows <- data.frame(
      Date = format(as.Date(moves$trade_date), "%b %e"),
      Team = sprintf('<span class="move %s">%s %s</span>', ifelse(joined, "in", "out"),
                     side, ifelse(joined, "in", "out")),
      Player = paste0(ifelse(moves$is_key, sprintf('<span class="key" title="regular before the move">%s</span> ', KEY_MARK), ""),
                      ifelse(is.na(moves$position), "", paste0(moves$position, " ")),
                      moves$player_name),
      Move = paste0(ifelse(joined, paste("from", moves$from_team), paste("to", moves$to_team)),
                    ifelse(moves$move_type == "trade", "",
                           ifelse(moves$move_type == "waivers/FA", " (waivers/FA)", " (roster)"))),
      `Before the move` = vapply(seq_len(nrow(moves)), function(i) usage_phrase(moves[i, ]), ""),
      `Games since` = sprintf("%d of %d", as.integer(since), as.integer(played)),
      check.names = FALSE)
    out <- c(out, knitr::kable(rows, format = "html", escape = FALSE, row.names = FALSE,
                               table.attr = 'class="report-table"'))
  }

  if (nrow(key_opp) > 0) {
    # e.g. "SEA's numbers below cover 7 games, all 7 before Quenton Nelson
    # arrived and Christian Haynes left. The last-4 column has none after."
    joined <- key_opp$to_team == opp
    games <- max(ifelse(joined, key_opp$to_games, key_opp$from_games))
    since <- ifelse(joined, key_opp$to_games_since, key_opp$from_games_since)
    who <- paste(key_opp$player_name, ifelse(joined, "arrived", "left"))
    text <- if (length(unique(since)) == 1) {
      sprintf("%s's numbers below cover %d games, %s before %s. %s",
              opp, as.integer(games),
              if (since[1] == 0) paste("all", games) else as.character(games - since[1]),
              paste(who, collapse = " and "),
              if (since[1] == 0) "The last-4 column has none after." else
                sprintf("The last-4 column has %d after.", min(since[1], 4L)))
    } else {
      sprintf("%s's numbers below cover %d games: %s.", opp, as.integer(games),
              paste(sprintf("%d before %s", as.integer(games - since), who), collapse = "; "))
    }
    out <- c(out, sprintf('<p class="stale">%s %s</p>', KEY_MARK, text))
  }

  notes <- character()
  if (hidden > 0) notes <- c(notes, sprintf("%d more move%s in the run log.", hidden, if (hidden > 1) "s" else ""))
  if (!isTRUE(as.logical(feed$feeds_ok))) notes <- c(notes, "The trade or roster feed failed this run, so this list may be incomplete.")
  if (length(notes) > 0) out <- c(out, sprintf('<p class="n">%s</p>', paste(notes, collapse = " ")))
  paste(out, collapse = "\n")
}

# Footer sentence when nflverse's trade feed has gone quiet (over 30 days
# before the game): newer trades then come only from the other two sources.
stale_feed_note <- function(feed, gameday) {
  latest <- as.Date(feed$latest_feed_trade)
  if (is.na(latest) || gameday - latest <= 30) return("")
  sprintf(" nflverse's trade feed has nothing after %s, so newer trades come from the hand-kept list and weekly rosters.",
          format(latest, "%b %e, %Y"))
}

# "added G Quenton Nelson" / "lost WR Marvin Harrison Jr."
move_phrase <- function(m, team) {
  paste(ifelse(m$to_team == team, "added", "lost"),
        ifelse(is.na(m$position), m$player_name, paste(m$position, m$player_name)))
}

# How much the player was used by the team he left, before the move.
usage_phrase <- function(m) {
  if (is.na(m$games_before) || m$games_before == 0) {
    return(sprintf("no snaps for %s", m$from_team))
  }
  pct <- if (m$side == "defense") m$def_snap_pct_before else m$off_snap_pct_before
  parts <- sprintf("%.0f%% of %s %s snaps, %d games", 100 * pct, m$from_team,
                   if (m$side == "defense") "def." else "off.", as.integer(m$games_before))
  share <- c(
    if (isTRUE(m$dropback_share >= 0.05)) sprintf("%.0f%% of dropbacks", 100 * m$dropback_share),
    if (isTRUE(m$target_share >= 0.05)) sprintf("%.0f%% of targets", 100 * m$target_share),
    if (isTRUE(m$carry_share >= 0.05)) sprintf("%.0f%% of carries", 100 * m$carry_share))
  paste(c(parts, share), collapse = ", ")
}
