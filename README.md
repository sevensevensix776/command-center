# Command Center

A macOS menu bar app that shows, in one popover: your Claude and Codex usage, how each of your Macs is doing (CPU, RAM,
swap, disk, temperature, the programs using the most memory), running deploys, local models in memory, and your open
coding sessions.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-dark.png">
  <img alt="Overview tab with example data" src="docs/screenshot-light.png" width="340">
</picture>

## What it reads by itself, and what it needs

| Part | Source |
|---|---|
| Menu bar title: this Mac's CPU, RAM, disk and temperature. The "This Mac" numbers in the popover: CPU, RAM, swap, disk, uptime, load, network, fan, top processes. Last 24 h of temperature and fan. | Read **locally** by the app, no network and no setup. History is saved once a minute to `telemetry.db`. |
| Claude and Codex usage, your other machines, deploys, local models, coding sessions | Needs a **snapshot source**: one JSON document at a URL or file. The app does not collect this itself. |

Without a snapshot the popover shows the source it tried, the config path and the "This Mac" numbers
(screenshot below). Sections the snapshot does not have are hidden. To feed the app real data, produce a snapshot with
the shape in [docs/SNAPSHOT.md](docs/SNAPSHOT.md); that file is the contract and lists where each field could come from.

![No snapshot: the source, the config path and this Mac's own readings](docs/no-snapshot.png)

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture-dark.png">
  <img alt="Architecture: a snapshot source feeds the poller, which drives the menu bar title and popover tabs; config.json shapes it; sensors on this Mac feed the title and telemetry.db" src="docs/architecture-light.png">
</picture>

The poller fetches the snapshot every `refreshSeconds`. The popover has an Overview tab, one tab per machine and a
Sessions tab. `config.json` sets the machines, thresholds and the command a session click runs.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/poll-flow-dark.png">
  <img alt="One poll: the snapshot goes to the poller, which updates the title and popover; this Mac's sensors feed the app live and telemetry.db" src="docs/poll-flow-light.png">
</picture>

## See your other Macs

`tools/snapshot` is a small Go program (standard library only) that builds the snapshot for you. Run it on one Mac. It
runs one read-only shell batch on each Mac in your list (here, or over ssh), merges Codex usage, and serves the result
for every menu bar app to poll.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/snapshot-flow-dark.png">
  <img alt="One Mac runs tools/snapshot, which runs a read-only batch over ssh on your other Macs and serves the JSON at /command-center; the menu bar app on each Mac polls it" src="docs/snapshot-flow-light.png">
</picture>

1. **ssh keys.** From the Mac that runs snapshot, `ssh <alias> true` must work with no password prompt (a host alias in
   `~/.ssh/config`, key login). The program uses `BatchMode`, so a missing key shows as an error on that machine, never a hang.
2. **Write `snapshot.json`.** Copy [docs/snapshot-config.example.json](docs/snapshot-config.example.json). One entry per
   Mac: `id` (matches `machines[].id` in the app's `config.json`), `label`, and `ssh` (`""` for the Mac that runs
   snapshot, else the alias). Other keys: `listen` (default `127.0.0.1:8777`), `refreshSeconds` (30), `timeoutSeconds`
   per machine (25), `token`, `usageFile`, `codexDir`.
3. **Run it and point the app at it.** `go run ./tools/snapshot -config snapshot.json`, then set `"source":
   "http://127.0.0.1:8777/command-center"` in the app's config (the app does not send a token yet, so keep the default loopback address and run snapshot on the Mac whose
   app reads it, or reach it through an ssh tunnel; set `token` only if you serve other clients on a LAN or tailnet, where
   they send `Authorization: Bearer ...`). To keep it running, wrap it in a LaunchAgent (`go build -o snapshot ./tools/snapshot`, then a plist that
   runs `snapshot -config /path/snapshot.json` with `RunAtLoad` and `KeepAlive`). With `-out file.json` it writes the
   file every `refreshSeconds` (atomically) instead of serving, and `-once` writes once; use `file:///path/file.json` as the source.

What it reads on each Mac: `uptime`, `top`, `vm_stat`, `memory_pressure`, `sysctl`, `df` and `ps`. That gives CPU, RAM,
swap, disk, uptime, load and the top programs. A Mac that does not answer is shown as off with the reason, never as zeros.
Codex usage comes from the newest rollout files under `~/.codex/sessions` of the Mac that runs snapshot. Claude Code
usage has no public API, so `usageFile` names a JSON file your own tool writes (`fiveHour`, `weekly`, `asOf`,
`history`, same shapes as [docs/SNAPSHOT.md](docs/SNAPSHOT.md)); snapshot merges it into `claude`. A source that is absent
leaves its section out. Sessions, deploys and models are not collected; add them in your own fork if you want them.

Security: the batch only reads (no sudo, no writes, nothing installed on the other Macs). The server binds `127.0.0.1`
by default and refuses to start on any other address without a `token`, because the snapshot lists each Mac's running
programs.

## Prerequisites

- macOS 14 or later.
- Xcode Command Line Tools (`xcode-select --install`): `build.sh` calls `swiftc`. No Xcode project is needed.
- Go 1.22 or later, only for `tools/demo` and `tools/snapshot`.

## Try it in a minute

```sh
./build.sh                                  # swiftc -> bin/Command Center.app
go run ./tools/demo -addr 127.0.0.1:8770 &  # serves docs/snapshot.example.json with fresh timestamps
sleep 3                                     # wait for the demo server to start
open "bin/Command Center.app"               # default source is http://127.0.0.1:8770/command-center
```

If the app opened before the server was up, press `R` in the popover. Or serve nothing and point `source` at the
example file: `{ "source": "file:///path/to/docs/snapshot.example.json" }` (a `file://` source is re-read on each refresh).
In the demo the machine named like your hostname is "this Mac"; if none matches, the first machine is used and the
popover says so. Set `thisMachine` to fix it.

## Install

`./install.sh` builds the app and installs it as the LaunchAgent `io.github.commandcenter`: it runs now and at login.
`./install.sh uninstall` removes it. `CC_APP="$HOME/Applications/Command Center.app" ./install.sh` keeps the bundle
outside the repo.

## Configure

`~/.config/command-center/config.json` (override the path with `CC_CONFIG`). Every field is optional; a missing or empty
file works. Copy [config.example.json](config.example.json) to start. Restart the app after editing: `launchctl kickstart -k gui/$(id -u)/io.github.commandcenter`.

| Field | Default | Meaning |
|---|---|---|
| `source` | `http://127.0.0.1:8770/command-center` | Snapshot URL (`http`, `https` or `file`). `CC_HOST=host:port` in the environment overrides it. |
| `refreshSeconds` | `30` | Poll interval (minimum 5). |
| `machines` | the machines in the snapshot, in its order | Ordered list of `{ "id", "label" }`. `id` matches a machine's `name` in the snapshot. Sets the tabs and table columns. |
| `thisMachine` | the machine whose id is in this Mac's hostname, else the first | Which machine is "this Mac" (shown live). `CC_ME` in the environment overrides it. |
| `thresholds` | see below | `{ "ram": { "warn": 70, "bad": 90 }, ... }`. A missing key or bound keeps its default. |
| `sessionOpenCommand` | none: sessions are not clickable | argv to run when a session row is clicked. Placeholders: `{name}` `{pin}` `{cwd}` `{terminal}` `{machine}`. `~` in the first word is expanded. |
| `pinOpenCommand` | `sessionOpenCommand` | Same, for pinned sessions. |
| `tabs` | `overview`, every machine, `sessions` | Which tabs show, in order. A tab with no data is skipped. |
| `modelsMachine` | the snapshot's `models.machine`, else this Mac | Which machine's tab lists the loaded local models. |
| `agentKey` | `agent` | Optional. Name of the snapshot key that holds usage for one more coding agent besides Claude and Codex. Leave it out if you have none. |
| `terminalKey` | `terminal` | Optional. Name of the session field that holds the terminal tab a session lives in. |
| `labels` | `agent`: "Agent", `parity`: "Parity", `noTerminal`: "no terminal" | Display texts: `agent` names the extra-agent usage bar, `parity` titles the snapshot's optional health line on the Sessions tab ("ok" or "drift"), `noTerminal` is shown for a session with no terminal. |

Default thresholds (warn / bad): `ram` 70 / 90 and `cpu` 70 / 90 (percent used), `usage` 70 / 90 (percent of a Claude or
Codex window), `ssd` 85 / 95 (percent used), `swap` 4 / 8 (GB), `temp` 80 / 90 (degrees C; shown in F). Colour carries
state only: orange for warn, red for bad.

## The snapshot

[docs/SNAPSHOT.md](docs/SNAPSHOT.md) lists every field, its unit and whether it is optional.
[docs/snapshot.example.json](docs/snapshot.example.json) is a complete example; `Tests/run.sh` decodes it.

## Use

- Click the menu bar item for the popover. Keys: `1`-`9` pick a tab, `R` refreshes, `Esc` closes.
- Endpoint down: the last snapshot stays, greyed, with its age.
- Screenshots without opening the popover: `bin/Command Center.app/Contents/MacOS/command-center --shot DIR` writes one
  PNG per tab plus the title bar. With `CC_HOST` or a config `source` it draws that data. `--no-local` leaves out this Mac's live readings (the README shots use it with `CC_ME` set to a name not in the snapshot).
- History: one row a minute in `~/Library/Application Support/command-center/telemetry.db` (CPU, RAM, temperature, fan,
  load; the app is the only writer; rows older than 90 days are pruned hourly). Print the last 24 h with `--dump`
  (`--dump 6` for 6 h). Each Mac keeps its own file.
- Temperature comes from the IOHID thermal sensors and fan speed from AppleSMC, with no sudo and no helper
  (`Sources/Sensors.swift`). A Mac with no fan shows "no fan".

## Develop

- Tests: `Tests/run.sh` (fan rule, die-mean filter, 90-day prune, config defaults, snapshot decoding incl. tools/snapshot output, session command).
- Before publishing a copy: `docs/PUBLISH-CHECK.sh` fails if a private string appears in a published file.
- `tools/mkicon` regenerates the app icon; `tools/demo` is the demo server; `tools/snapshot` builds a real snapshot (`go test ./tools/snapshot`).

## License

MIT, see [LICENSE](LICENSE).
