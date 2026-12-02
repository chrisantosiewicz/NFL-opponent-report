"""Snapshot this week's NFL game lines into config/line_snapshots.csv (runs on the laptop).

The edge alert (sql/models/41_edge_alerts.sql) compares W2 with the lines as
they stand early in the week and follows each line to kickoff. Every run of
_tools/w2_refresh.ps1 (Tue 8:00, Thu, Sat, Sun 7:00, Mon) takes one snapshot,
so the Tuesday row is the early line and the later rows show where it moved.

Uses the betting repo's Odds API key, client, snapshot store and credit ledger
(`take_snapshot`), so the key never leaves the laptop, every credit counts
against the same monthly budget as its game-line logger and props, and the raw
response lands in the betting repo's odds store like its own snapshots. One
call covers every game: 3 credits (spreads, totals, moneylines; one bookmaker
group), about 15 credits a week. Run with the betting repo's environment, from
this repo's root, after _tools/w2_to_csv.py:

    uv run --project C:/Betting_Algorithm python _tools/lines_to_csv.py --season 2026 --week 13

Each row also copies W2's numbers for the game as they stand in
config/w2_predictions.csv at the time (W2 keeps only its newest run), so the
alert is judged against what W2 said when the line was taken, not later.

Offline check (no API call): --from-file <saved /odds JSON>.
"""

import argparse
import csv
import json
import re
import statistics
import sys
from datetime import UTC, datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CSV = ROOT / "config" / "line_snapshots.csv"
W2_CSV = ROOT / "config" / "w2_predictions.csv"
SPORT = "americanfootball_nfl"
# Books whose lines form the consensus: the betting repo's requested sportsbooks,
# exchanges left out (its books.CONSENSUS_BOOKS). Bettable: books Chris can bet in
# Illinois (its books.BETTABLE_BOOKS); only these set the price an alert quotes.
CONSENSUS = {"pinnacle", "fanduel", "draftkings", "betmgm", "espnbet", "betrivers", "ballybet", "lowvig"}
BETTABLE = ("draftkings", "fanduel")
# The Tuesday of week 1 (weeks turn over on Tuesdays), as in w2_refresh.ps1.
WEEK1_TUESDAY = {2026: datetime(2026, 9, 8, tzinfo=UTC)}

HEADER = """\
# Game-line snapshots for the edge alert (sql/models/41_edge_alerts.sql), one row per game per
# snapshot. Written on the laptop by _tools/lines_to_csv.py (The Odds API through the betting
# repo's key and ledger) on every W2 run; never typed by hand. Lines are in betting notation from
# the home side: home_spread -3.5 = home favored by 3.5. home_spread / total = median across the
# sportsbooks (exchanges left out); *_pin = Pinnacle; best_* = the best line at DraftKings or
# FanDuel for that side (highest spread for the side, lowest total for the over, highest for the
# under; ties go to the better price), with its American price and book. w2_* = W2's numbers in
# config/w2_predictions.csv when the snapshot was taken (blank if W2 had no row for the game).
# fetched_at: when the snapshot was taken (UTC). commence_time: kickoff (UTC)."""
COLUMNS = ["season", "week", "game_id", "fetched_at", "commence_time", "books",
           "home_spread", "total", "home_spread_pin", "total_pin",
           "best_home_spread", "best_home_price", "best_home_book",
           "best_away_spread", "best_away_price", "best_away_book",
           "best_over", "best_over_price", "best_over_book",
           "best_under", "best_under_price", "best_under_book",
           "w2_home_margin", "w2_total", "w2_fit_run_id", "w2_run_at"]

# The Odds API's team names -> nflverse abbreviations (game_id is season_week_away_home).
TEAMS = {
    "Arizona Cardinals": "ARI", "Atlanta Falcons": "ATL", "Baltimore Ravens": "BAL",
    "Buffalo Bills": "BUF", "Carolina Panthers": "CAR", "Chicago Bears": "CHI",
    "Cincinnati Bengals": "CIN", "Cleveland Browns": "CLE", "Dallas Cowboys": "DAL",
    "Denver Broncos": "DEN", "Detroit Lions": "DET", "Green Bay Packers": "GB",
    "Houston Texans": "HOU", "Indianapolis Colts": "IND", "Jacksonville Jaguars": "JAX",
    "Kansas City Chiefs": "KC", "Las Vegas Raiders": "LV", "Los Angeles Chargers": "LAC",
    "Los Angeles Rams": "LA", "Miami Dolphins": "MIA", "Minnesota Vikings": "MIN",
    "New England Patriots": "NE", "New Orleans Saints": "NO", "New York Giants": "NYG",
    "New York Jets": "NYJ", "Philadelphia Eagles": "PHI", "Pittsburgh Steelers": "PIT",
    "San Francisco 49ers": "SF", "Seattle Seahawks": "SEA", "Tampa Bay Buccaneers": "TB",
    "Tennessee Titans": "TEN", "Washington Commanders": "WAS",
}


def week_of(season, kickoff):
    return (kickoff - WEEK1_TUESDAY[season]).days // 7 + 1


def best(quotes, better):
    """The best (point, price, book) of quotes [(point, price, book)]: `better` orders points."""
    if not quotes:
        return None
    return max(quotes, key=lambda q: (better(q[0]), q[1]))


def game_row(season, event, fetched_at, w2):
    kickoff = datetime.fromisoformat(event["commence_time"].replace("Z", "+00:00"))
    away, home = TEAMS.get(event["away_team"]), TEAMS.get(event["home_team"])
    if not away or not home:
        raise ValueError(f"unknown team in {event['away_team']} @ {event['home_team']}")
    week = week_of(season, kickoff)
    gid = f"{season}_{week:02d}_{away}_{home}"
    spreads, totals, pin = [], [], {}
    side = {"home": [], "away": [], "over": [], "under": []}
    for book in event.get("bookmakers", []):
        key = book.get("key")
        for m in book.get("markets", []):
            for o in m.get("outcomes", []):
                point, price = o.get("point"), o.get("price")
                if point is None or price is None:
                    continue
                if m["key"] == "spreads" and o["name"] == event["home_team"]:
                    if key in CONSENSUS:
                        spreads.append(point)
                    if key == "pinnacle":
                        pin["spread"] = point
                    if key in BETTABLE:
                        side["home"].append((point, price, key))
                elif m["key"] == "spreads" and o["name"] == event["away_team"]:
                    if key in BETTABLE:
                        side["away"].append((point, price, key))
                elif m["key"] == "totals" and o["name"] in ("Over", "Under"):
                    if o["name"] == "Over":
                        if key in CONSENSUS:
                            totals.append(point)
                        if key == "pinnacle":
                            pin["total"] = point
                    if key in BETTABLE:
                        side[o["name"].lower()].append((point, price, key))
    if not spreads and not totals:
        return None
    b = {
        "home": best(side["home"], lambda p: p),
        "away": best(side["away"], lambda p: p),
        "over": best(side["over"], lambda p: -p),
        "under": best(side["under"], lambda p: p),
    }
    books = {bk["key"] for bk in event.get("bookmakers", []) if bk.get("key") in CONSENSUS}
    w = w2.get(gid, {})
    row = {
        "season": season, "week": week, "game_id": gid,
        "fetched_at": fetched_at.astimezone(UTC).strftime("%Y-%m-%d %H:%M UTC"),
        "commence_time": kickoff.strftime("%Y-%m-%d %H:%M UTC"),
        "books": len(books),
        "home_spread": statistics.median(spreads) if spreads else "",
        "total": statistics.median(totals) if totals else "",
        "home_spread_pin": pin.get("spread", ""), "total_pin": pin.get("total", ""),
        "w2_home_margin": w.get("w2_home_margin", ""), "w2_total": w.get("w2_total", ""),
        "w2_fit_run_id": w.get("fit_run_id", ""), "w2_run_at": w.get("run_at", ""),
    }
    for s, q in b.items():
        row[f"best_{s}_spread" if s in ("home", "away") else f"best_{s}"] = q[0] if q else ""
        row[f"best_{s}_price"] = int(q[1]) if q else ""
        row[f"best_{s}_book"] = q[2] if q else ""
    return row


def read_w2():
    if not W2_CSV.exists():
        return {}
    body = [ln for ln in W2_CSV.read_text(encoding="utf-8").splitlines() if not ln.startswith("#")]
    return {r["game_id"]: r for r in csv.DictReader(body)}


def rows_for(season, events, fetched_at, week=None):
    w2 = read_w2()
    out = []
    for ev in sorted(events, key=lambda e: e["commence_time"]):
        if datetime.fromisoformat(ev["commence_time"].replace("Z", "+00:00")) <= fetched_at:
            continue  # started: a live line is no early line
        r = game_row(season, ev, fetched_at, w2)
        if r and (week is None or r["week"] == week):
            out.append(r)
    return out


def write_csv(new_rows):
    rows = []
    if CSV.exists():
        body = [ln for ln in CSV.read_text(encoding="utf-8").splitlines() if not ln.startswith("#")]
        rows = list(csv.DictReader(body)) if body else []
    seen = {(r["game_id"], r["fetched_at"]) for r in new_rows}
    rows = [r for r in rows if (r["game_id"], r["fetched_at"]) not in seen] + new_rows
    rows.sort(key=lambda r: (int(r["season"]), int(r["week"]), r["game_id"], r["fetched_at"]))
    with CSV.open("w", newline="", encoding="utf-8") as f:
        f.write(HEADER + "\n")
        w = csv.DictWriter(f, fieldnames=COLUMNS, lineterminator="\n")
        w.writeheader()
        w.writerows(rows)
    print(f"{CSV.name}: {len(rows)} rows ({len(new_rows)} games in this snapshot)")


def pull():
    # The betting repo's own modules: settings (.env), client, snapshot store, ledger and spend rules.
    from betting.config import load_settings
    from betting.odds.budget import Priority
    from betting.odds.client import OddsClient
    from betting.odds.snapshot import take_snapshot

    settings = load_settings()
    client = OddsClient(settings.require_odds_api_key())
    result = take_snapshot(settings.data_dir, client, SPORT, Priority.NFL_DECISION,
                           manifest_extra={"source": "nfl-opponent-report lines_to_csv"})
    if result is None:
        sys.exit("snapshot skipped by the betting repo's budget rules (see its odds ledger)")
    print(f"{result.events} games, {result.usage.last} credits ({result.usage.remaining} left)")
    path = Path(result.path)
    if not path.is_absolute():
        path = settings.data_dir / path
    return json.loads(path.read_bytes()), client.now()


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--season", type=int, required=True)
    ap.add_argument("--week", type=int, help="keep only this week's games (default: every game listed)")
    ap.add_argument("--from-file", help="a saved /odds JSON; no API call (taken at the time in its file name, else its file time)")
    a = ap.parse_args()
    if a.from_file:
        events = json.loads(Path(a.from_file).read_text(encoding="utf-8"))
        stamp = re.search(r"(\d{8}T\d{6})Z", Path(a.from_file).name)  # the store's file names carry it
        fetched_at = (datetime.strptime(stamp.group(1), "%Y%m%dT%H%M%S").replace(tzinfo=UTC) if stamp
                      else datetime.fromtimestamp(Path(a.from_file).stat().st_mtime, UTC))
    else:
        events, fetched_at = pull()
    rows = rows_for(a.season, events, fetched_at, a.week)
    if not rows:
        sys.exit("no game lines in the snapshot; config/line_snapshots.csv left as is")
    write_csv(rows)


if __name__ == "__main__":
    main()
