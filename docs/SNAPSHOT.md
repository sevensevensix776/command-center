# The snapshot contract

Command Center reads one JSON document from `source` (see the config table in the README) every `refreshSeconds`.
It collects nothing itself. Any server, script or file that returns this shape works. One private assistant
service is a known implementation; this document is the contract, not that service.

- `source` is `http://`, `https://` or `file://`. A `file://` source is re-read on each refresh.
- Every field is optional unless marked **required**. A section that is absent is hidden in the UI, never shown as an error.
- Any section can carry its own `error` string: the app shows the text where the section would be and keeps the rest.
- Times are **unix milliseconds**. A section whose `asOf` is older than 2 minutes shows "N ago" in grey.
- Unknown fields are ignored, so a server can add its own.
- If a poll fails, the app keeps the last good snapshot, greys it out and shows its age.

A complete example with neutral data: [`snapshot.example.json`](snapshot.example.json). `Tests/run.sh` decodes it.
To try the app against it with live-looking times: `go run ./tools/demo`, then launch the app with the default config.

`tools/snapshot` is the reference implementation: it produces `machines` (read-only batch, here or over ssh) and `claude.codex`, plus a merged `claude` fragment. Its output is pinned in `tools/snapshot/testdata/snapshot.golden.json`, which `Tests/run.sh` decodes with the app's own decoder. See the README section "See your other Macs".

## Top level

| Field | Type | Meaning |
|---|---|---|
| `asOf` | ms | When the snapshot was built. |
| `claude` | object | Claude Code and Codex usage, below. |
| `machines` | array | One entry per computer. The UI builds its tabs and table columns from these (or from `machines` in the config). |
| `machinesError` | string | Why the machine list is missing. |
| `sessions` | array | Open coding sessions. When this key is absent the Sessions tab is hidden. |
| `sessionsError` | string | Why the session list is missing. |
| `parity` | object | Optional health line for the Sessions tab: `ok` (bool, **required** if present), `detail`, `error`. |
| `agent` | object | Optional usage block for one more coding agent. The key name is `agentKey` in the config (default `agent`). |
| `deploys` | object | Recent and running deploys. |
| `models` | object | Local models currently loaded in memory. |
| `nameRules` | array | Friendly process names, below. |

## `claude`

| Field | Type | Meaning |
|---|---|---|
| `fiveHour`, `weekly` | window | Usage windows: `{ "pct": 0-100, "resetsAt": ms }`. `resetsAt` may be absent or 0. |
| `codex` | object | `{ fiveHour?, weekly?, asOf? }`, same window shape. `asOf` (ms) is when Codex reported it; the app shows the age once it is over 30 minutes. |
| `codexBlocked` | object | Set instead of `codex` while Codex refuses runs: `{ reason, since, clearsBy, exact, weekly?, asOf? }`. Codex says "out of credits" even when only the 5-hour window is used up, so `reason` is `5-hour limit` or `weekly limit`. `clearsBy` (ms) is the reset, or with `exact: false` the latest it can be. |
| `asOf` | ms | When the usage was read. |
| `error`, `codexError` | string | A read failure for Claude only, or for Codex only. |
| `history` | array | Weekly percent over the last 7 days, one `{ "t": ms, "pct": 0-100 }` point per change. Drives the chart. |
| `historyError` | string | Why `history` is missing. |

## `machines[]`

| Field | Type | Meaning |
|---|---|---|
| `name` | string, **required** | The machine id. Matches `machines[].id` in the config and `thisMachine`. |
| `reachable` | bool, **required** | `false` shows the machine as "off" and greys its numbers. |
| `cpuPct` | 0-100 | CPU busy. |
| `memUsedPct` | 0-100 | RAM used. If absent the app uses `100 - memFreePct`. |
| `memFreePct` | 0-100 | RAM free. |
| `swapGB` | GB | Swap in use. |
| `diskUsedPct` | 0-100 | Startup disk used. |
| `diskFreeGB` | GB | Startup disk free. |
| `uptimeS` | seconds | Time since boot. |
| `load` | 3 numbers | Load average over 1, 5 and 15 minutes. |
| `cores` | count | Logical CPU cores (`sysctl -n hw.ncpu`). The app shows load against it and colours the row by 15-minute load per core. |
| `top`, `topCpu` | array | Biggest programs by RAM and by CPU: `{ "name", "rssGB" (GB), "cpuPct", "raw"? }`. `raw` is the unmerged process names, shown on hover. |
| `asOf` | ms | When this machine was sampled. |
| `error` | string | Why the machine is unreachable. |

For the machine the app runs on ("this Mac"), the app shows its own live readings instead and uses the snapshot only for
the other machines.

## `sessions[]`

| Field | Type | Meaning |
|---|---|---|
| `name` | string, **required** | Session name. |
| `machine` | string | Which machine it runs on. |
| `alive` | bool | Default `true`. A dead session shows a red dot. |
| `idleMin` | minutes | Time since last activity. Over 60 dims the row. |
| `terminal` | string | The terminal tab or window it lives in. The key is `terminalKey` in the config. Empty shows "no terminal" (`labels.noTerminal`). |
| `cwd` | string | Working directory. Available to the open command as `{cwd}`. |
| `pin` | bool | A pinned (long-lived) session. May use `pinOpenCommand`. |
| `status` | string | `"busy"` shows a green dot. |

A row is clickable only when `sessionOpenCommand` is set in the config.

## `deploys`

`{ "items": [ ... ], "asOf": ms, "error": string }`. Each item:

| Field | Type | Meaning |
|---|---|---|
| `service` | string | What was deployed. |
| `sha` | string | Short revision. |
| `startedMs`, `endedMs` | ms | Start and end (`endedMs` absent while running). |
| `state` | string | `running`, `failed`, or anything else (shown as done). A running deploy shows in the menu bar; orange after 10 minutes. |

## `models`

`{ "items": [ ... ], "totalGB": GB, "ramGB": GB, "asOf": ms, "error": string, "machine": string }`. Each item: `name`,
`sizeGB`, `contextLength`, `expiresInS` (seconds until unload), `idleS`, `idleKnown`. `machine` says which machine's tab
lists them; without it the config's `modelsMachine` decides, else this Mac. The total turns orange above 60 GB.

## `agent`

Prompts and quota for one more coding agent. `promptsToday`, `lastActiveMs` (ms), `rateLimited` (bool), `asOf`, `error`,
and `quota`: array of `{ "group", "window" ("weekly"), "remainingPct" (0-100), "resetsAt" (ms) }`, plus `quotaError`.
Shown as a usage bar of percent used (100 minus `remainingPct`). The label is `labels.agent` in the config.
A plan whose limits are not published (for example a team seat an administrator manages) sends no `quota`; put the
reason in `quotaError` and the app shows it as text.

Optional burn, shown under the bars on every plan when present: `tokens5h`, `tokens7d` (input + cache + output tokens in
the last 5 hours and 7 days), `turns5h`, `turns7d` (model calls), `ledgerAsOf` (ms, newest call counted) and
`ledgerError`. `lastLimitHit`: `{ "at": ms, "tokens5h", "tokens7d" }`, the burn when the agent last reported a rate
limit, so you learn the real ceiling of a plan with no published limits.

## `nameRules[]`

`{ "match": string, "name": string }`, first match wins. `match` is a case-insensitive substring of the process name; a
leading `=` makes it an exact match. A `%d` in `name` becomes the number of processes grouped under it. A process with no
matching rule keeps its own name. The app applies the same rules to its own machine's processes.

## Where each field could come from

The app does not care how you build the snapshot. These are common sources for a small script or server that runs on
each machine, or on one machine that can ssh to the others.

| Field | Could come from |
|---|---|
| `machines[].cpuPct`, `load` | `top -l 2 -n 0` or `iostat`; `sysctl -n vm.loadavg`; `cores`: `sysctl -n hw.ncpu` |
| `machines[].memUsedPct`, `memFreePct` | `memory_pressure` (free percentage) or `vm_stat` |
| `machines[].swapGB` | `sysctl vm.swapusage` |
| `machines[].diskUsedPct`, `diskFreeGB` | `df -k /` |
| `machines[].uptimeS` | `sysctl -n kern.boottime` |
| `machines[].top`, `topCpu` | `ps -axo rss,pcpu,comm`, sorted and cut to 5 |
| `claude.fiveHour`, `weekly`, `history` | Your own usage reader; Claude Code keeps local session logs under `~/.claude`. Plan limits and reset times are not in a public API, so keep your own tally. |
| `claude.codex` | The same idea for Codex logs under `~/.codex` |
| `agent.tokens5h`, `tokens7d`, `lastLimitHit` | The agent's own logs: count tokens per call by time; record the totals when it logs a rate limit |
| `sessions[]` | `tmux ls`, your terminal's session list, or a file your tools write |
| `deploys.items[]` | Your CI or deploy tool's list of runs (`gh run list --json` for GitHub Actions) |
| `models.items[]` | The local model server's "loaded models" call (for example Ollama `GET /api/ps`) |
| `nameRules[]` | A list you write once |

For this Mac the app reads CPU, RAM, swap, disk, uptime, load, temperature and fan itself, so a snapshot only needs the
other machines. `tools/demo` shows a server that returns a complete snapshot.
