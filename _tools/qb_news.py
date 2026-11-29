"""Look up each team's expected starting QB in the news, into config/qb_starters.csv.

Runs on the laptop from _tools/w2_refresh.ps1, after W2 (it needs this week's
games in config/w2_predictions.csv). It asks Claude Code, signed in on the
laptop, to search the web: `claude -p` with only the WebSearch and WebFetch
tools allowed. No API key is used or stored here. From this repo's root:

    python -I _tools/qb_news.py --season 2026 --week 13

Why: W2 doesn't know who starts at QB. The news named the real starter before
kickoff in 30 of 30 sampled games where the depth chart and injury report had
it wrong (project research/qb-status/news_check.md): 1+ days early in 25, 3+
days in 16. So this runs on every W2 run (Tue, Thu, Sat, Sun, Mon).

Each team in this week's games gets one row per run: the newest run's row
replaces the team's older row for that week. A team the answer leaves out keeps
its old row. Nothing is written if the answer can't be read or fails a check,
and the script exits non-zero (w2_refresh.ps1 then pushes W2 without it).

Offline check (no claude call): --from-file <saved answer text>.
"""

import argparse
import csv
import json
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CSV = ROOT / "config" / "qb_starters.csv"
W2 = ROOT / "config" / "w2_predictions.csv"
COLUMNS = ["season", "week", "team", "starter", "status", "source_url", "reported_on", "checked_at"]
STATUSES = {"confirmed", "expected", "unclear"}
TEAMS = {"ARI", "ATL", "BAL", "BUF", "CAR", "CHI", "CIN", "CLE", "DAL", "DEN", "DET", "GB", "HOU",
         "IND", "JAX", "KC", "LA", "LAC", "LV", "MIA", "MIN", "NE", "NO", "NYG", "NYJ", "PHI",
         "PIT", "SEA", "SF", "TB", "TEN", "WAS"}

PROMPT = """You are checking who will start at quarterback in this week's NFL games
(season {season}, week {week}). Today is {today} (UTC).

Games (away @ home, kickoff date):
{games}

For EVERY team listed, search recent news (team sites, ESPN, NFL.com, AP, beat
writers, injury reports) for who is expected to start at QB in that game.
Use only reports dated before kickoff; prefer the newest. Cite a news report
(team site, AP, ESPN, NFL.com, a beat writer, the official inactives list), not
a betting, odds or prediction site. A team's own announcement or the game-day
inactives list counts as "confirmed". Do not guess from
memory: if nothing recent says who starts, say "unclear" and give last game's
starter if you can find it.

status: "confirmed" = the team or the coach named him for this game;
"expected" = reported or clearly implied (e.g. the starter is healthy and
practicing, or a reliable report says he starts); "unclear" = conflicting or no
news (e.g. starter questionable, no decision yet).

Answer with ONLY a JSON array in a ```json code block, one object per team:
{{"team": "<code as listed above>", "starter": "<first and last name>",
  "status": "confirmed|expected|unclear",
  "source_url": "<https link to the report you relied on>",
  "reported_on": "<YYYY-MM-DD the report was published>"}}
"""


def week_games(season, week):
    with W2.open(encoding="utf-8") as f:
        rows = [r for r in csv.DictReader(ln for ln in f if not ln.startswith("#"))]
    games = [r for r in rows if int(r["season"]) == season and int(r["week"]) == week]
    if not games:
        sys.exit(f"No {season} week {week} games in {W2.name}: run W2 first.")
    return games


def ask_claude(prompt, timeout):
    exe = shutil.which("claude") or shutil.which("claude.cmd")
    if not exe:
        sys.exit("Claude Code (`claude`) is not on PATH.")
    # The prompt goes in on stdin: on Windows `claude` is the npm wrapper claude.cmd,
    # and cmd.exe cuts a command line at the first newline (the rest of the prompt
    # and every flag after it were lost).
    res = subprocess.run(
        [exe, "-p", "--allowedTools", "WebSearch", "WebFetch", "--output-format", "json"],
        input=prompt, capture_output=True, text=True, encoding="utf-8", timeout=timeout, cwd=ROOT)
    try:
        out = json.loads(res.stdout)
    except ValueError:
        out = {"result": res.stdout[-500:]}
    if res.returncode != 0 or out.get("is_error"):
        # A failed login or a refused call comes back in stdout's "result", not stderr.
        sys.exit(f"claude exited {res.returncode}: {str(out.get('result', ''))[-500:]} {res.stderr[-300:]}".strip())
    return out["result"]


def parse(answer, teams, season, week, now):
    m = re.search(r"```json\s*(\[.*?\])\s*```", answer, re.S) or re.search(r"(\[\s*\{.*\}\s*\])", answer, re.S)
    if not m:
        sys.exit("No JSON array in the answer.")
    out, problems = {}, []
    for o in json.loads(m.group(1)):
        team = str(o.get("team", "")).strip().upper()
        starter = re.sub(r"\s+", " ", str(o.get("starter") or "")).strip()
        status = str(o.get("status", "")).strip().lower()
        url = str(o.get("source_url") or "").strip()
        day = str(o.get("reported_on") or "").strip()[:10]
        if team not in teams:
            problems.append(f"team {team!r} is not playing this week")
            continue
        if status not in STATUSES:
            problems.append(f"{team}: status {status!r}")
            continue
        if status != "unclear" and (not starter or not url.startswith("https://")):
            problems.append(f"{team}: {status} needs a starter and an https source")
            continue
        if day and not re.fullmatch(r"\d{4}-\d{2}-\d{2}", day):
            day = ""
        out[team] = {"season": season, "week": week, "team": team, "starter": starter,
                     "status": status, "source_url": url, "reported_on": day, "checked_at": now}
    if problems:
        sys.exit("Answer failed checks; nothing written:\n  " + "\n  ".join(problems))
    return out


def write(new):
    header, rows = [], {}
    if CSV.exists():
        lines = CSV.read_text(encoding="utf-8").splitlines()
        header = [ln for ln in lines if ln.startswith("#")]
        for r in csv.DictReader(ln for ln in lines if not ln.startswith("#")):
            rows[(int(r["season"]), int(r["week"]), r["team"])] = r
    for r in new.values():
        rows[(r["season"], r["week"], r["team"])] = r
    with CSV.open("w", newline="", encoding="utf-8") as f:
        for ln in header:
            f.write(ln + "\n")
        w = csv.DictWriter(f, fieldnames=COLUMNS, lineterminator="\n")
        w.writeheader()
        w.writerows(rows[k] for k in sorted(rows))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--season", type=int, required=True)
    ap.add_argument("--week", type=int, required=True)
    ap.add_argument("--from-file", help="parse a saved answer instead of calling claude")
    ap.add_argument("--timeout", type=int, default=900, help="seconds for the claude call")
    a = ap.parse_args()
    games = week_games(a.season, a.week)
    teams = {g["home_team"] for g in games} | {g["away_team"] for g in games}
    if not teams <= TEAMS:
        sys.exit(f"Unknown team codes in {W2.name}: {sorted(teams - TEAMS)}")
    now = datetime.now(timezone.utc)
    if a.from_file:
        answer = Path(a.from_file).read_text(encoding="utf-8")
    else:
        lines = "\n".join(f"  {g['away_team']} @ {g['home_team']}  ({g['game_id']})" for g in games)
        answer = ask_claude(PROMPT.format(season=a.season, week=a.week, today=now.date(), games=lines), a.timeout)
    new = parse(answer, teams, a.season, a.week, now.strftime("%Y-%m-%d %H:%M UTC"))
    write(new)
    missing = sorted(teams - set(new))
    print(f"{CSV.name}: {len(new)} of {len(teams)} teams this run"
          + (f"; no answer for {', '.join(missing)} (older rows kept)" if missing else ""))


if __name__ == "__main__":
    main()
