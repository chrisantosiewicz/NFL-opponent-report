# Code quality checks

Two Claude Code plugins, set up for this repo in `.claude/settings.json`. Claude Code offers to install both the first time you open the repo and trust its settings.

| Tool | What it checks | Run in Claude Code |
|---|---|---|
| [Ponytail](https://github.com/DietrichGebert/ponytail) | bugs, security, missing tests, slow paths, code to delete; ranked, read-only | `/ponytail:ponytail-audit` (whole repo), `/ponytail:ponytail-review` (current diff) |
| [EGM](https://github.com/google/elephant-goldfish-model) (Google's Elephant-Goldfish Model) | drift between the `CONTEXT.md` contracts and the code | `/egm:egm-drift-report .` |

Ponytail's always-on "write less code" mode is off here (`PONYTAIL_DEFAULT_MODE=off`), so it only runs when asked. Turn it on for a session with `/ponytail:ponytail full`. Its hooks need `node` on the PATH.

Manual install, if the prompt doesn't appear:

```
/plugin marketplace add DietrichGebert/ponytail
/plugin install ponytail@ponytail
/plugin marketplace add google/elephant-goldfish-model
/plugin install egm@egm
```

## Last runs

- [2026-12-10_PONYTAIL_AUDIT.md](2026-12-10_PONYTAIL_AUDIT.md): 8 findings, 2 must fix.
- [2026-12-10_DRIFT_REPORT.md](2026-12-10_DRIFT_REPORT.md): 8 drifts, 2 high.

Reports are dated and kept; a new run adds a new file.
