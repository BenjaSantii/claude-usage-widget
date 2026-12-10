# usage-alerts

Claude Code mod (function hooks) that sends a native macOS notification when a rate-limit
window crosses a threshold, so you see it even when Claude Code is not in front.

| Window | Thresholds |
|---|---|
| 5h (`five_hour`) | 50%, 80%, 95% |
| 7d (`seven_day`) | 80%, 95% |

- Hooks `session.measure`; also shows an in-app toast.
- One alert per threshold per window, shared across sessions through `$.store`
  (keyed by the window's reset time; stale keys are pruned).
- Inside Superset the subtitle is the workspace name (`superset ws get $SUPERSET_WORKSPACE_ID`),
  and clicking the notification brings Superset to the front.
- Notifications go through [`terminal-notifier`](https://github.com/julienXX/terminal-notifier)
  (`brew install terminal-notifier`, then allow it in System Settings → Notifications), with
  Claude's icon attached: extracted once from `/Applications/Claude.app` into
  `~/Library/Caches/agent-kit/claude.png`, never shipped here. Without it they fall back to
  `osascript` (no icon, listed as "Script Editor").

Thresholds live in `THRESHOLDS` in `hooks/register.ts`.

## Install / check

```bash
claude plugin install usage-alerts@claude-usage-widget
claude plugin validate plugins/usage-alerts
claude plugin test plugins/usage-alerts
```
