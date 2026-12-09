# FanPilot

**English** | [한국어](README.ko.md)

A lightweight, open-source macOS fan controller driven by the average CPU temperature — an alternative to [Macs Fan Control](https://crystalidea.com/macs-fan-control).
It ships with both a CLI and a menu bar app, and **one hotkey switches to a "meeting mode"** (e.g. a fixed 3000 rpm).

```
$ fanpilot status
CPU avg   52.3°C
Profile   default — curve 45°→0% 55°→40% 65°→55% 75°→75% 85°→100%  [⌃⌥⌘1]
Fan 0      2620 rpm  (target 2620, range 2317~6550, manual)
Daemon    running
```

## Features

| Feature | Description |
|---|---|
| **Temperature curve** | Draw a graph of fan speed against the average CPU temperature, e.g. "30% at 50°C, 50% from 60°C". Values between points are interpolated linearly. |
| **Fixed RPM** | Run at a set RPM (or full speed) regardless of temperature. |
| **Multiple tracks (profiles)** | Keep several rules — everyday, meeting, max — and switch between them. |
| **Global hotkeys** | Press `⌃⌥⌘M` to switch to meeting mode, press it again to go back. It can also revert automatically after 30 minutes or an hour. |
| **Always on** | A root LaunchDaemon starts at boot and launchd restarts it if it dies. Settings are re-applied when the SMC resets after waking from sleep. |
| **CLI + GUI** | Everything is available from the terminal — handy for Raycast, Shortcuts and scripts. |
| **Languages** | English (default) and Korean, for the CLI, the menu bar app and the daemon log. |
| **Low memory** | The daemon uses a few MB and the menu bar app about 16 MB (phys_footprint). No external dependencies. |

## Install

### Build from source (recommended)

Requires Xcode or the Command Line Tools (Swift 5.9+).

```bash
git clone https://github.com/XionWCFM/fanpilot.git
cd fanpilot
./scripts/install.sh      # build → install /Applications/FanPilot.app → register the daemon (admin password)
```

### Download the release zip

Download `FanPilot.zip` from [Releases](https://github.com/XionWCFM/fanpilot/releases) and move it into `/Applications`.
The app is only ad-hoc signed, so remove the quarantine attribute before the first launch.

```bash
xattr -dr com.apple.quarantine /Applications/FanPilot.app
open /Applications/FanPilot.app        # choose "Install daemon" in the menu; it asks for the admin password
```

> ⚠️ **Don't run it alongside another fan controller (Macs Fan Control, TG Pro, Stats fan control, …).** They overwrite each other's fan settings.
> The installer warns you if one is running.

### Uninstall

```bash
./scripts/uninstall.sh    # remove the daemon + return fans to macOS control + delete the app
```

## Usage

### GUI (menu bar)

- The menu bar shows a fan icon and the average CPU temperature. During a temporary switch the profile name is added, e.g. `48° · meeting`.
- **Everyday profile** is the rule you normally use.
- **Temporary switch** is for short periods such as meetings. Choose how long it lasts: until turned off, 30 minutes, 1 hour or 2 hours.
- In **Settings…** drag points on the graph, click an empty spot to add one, or type the numbers. The current temperature is shown as an orange line, and hotkeys are recorded by pressing them.

### CLI

```bash
fanpilot status                       # current state
fanpilot profiles                     # list profiles (● everyday, ▶ temporarily active)
fanpilot preview default              # table of the rpm each temperature will produce

# create / edit profiles
fanpilot curve default 50:30 60:50 80:100   # 50°C→30%, 60°C→50%, 80°C→100%
fanpilot fixed meeting 3000                  # fixed 3000 rpm
fanpilot fixed turbo max                     # always full speed
fanpilot hotkey meeting ctrl+opt+cmd+m       # global hotkey (works while the menu bar app is running)

# switch
fanpilot use default                  # change the everyday profile
fanpilot override meeting --for 1h    # meeting mode for an hour
fanpilot toggle meeting               # off if on, on if off (for Raycast/Shortcuts)
fanpilot override off                 # back to the everyday profile
```

Run `fanpilot help` for every command.

### Language

English is the default. To switch to Korean:

- CLI: `fanpilot language ko` (back: `fanpilot language en`)
- Menu bar app: **Settings… → General → Language / 언어**, then Save
- Config file: `"language": "ko"`

The setting is stored in the config file, so the CLI, the menu bar app and the daemon log all follow it. To use another language for a single command, set an environment variable: `FANPILOT_LANG=ko fanpilot status`.

### Curve rules

- Percentages are **relative to the fan's maximum RPM**. An M4 MacBook Pro ranges from 2317 to 6550, so 50% is 3275 rpm. The speed never goes below the fan's minimum RPM.
- **0% means "leave it to macOS"**, so the fan may stop at low temperatures as usual. A 3°C hysteresis keeps it from flapping at the boundary.
- Below the first point the first value is used; above the last point the last value is used.

### Config file

Settings live in `~/Library/Application Support/FanPilot/config.json` and can be edited by hand. The daemon picks up changes within 2 seconds. An invalid config is ignored and the previous one is kept.

```json
{
  "activeProfile": "default",
  "intervalSeconds": 2,
  "emergencyTemp": null,
  "language": "en",
  "override": { "profile": "meeting", "until": "2026-12-10T10:00:00Z" },
  "profiles": [
    { "name": "default", "mode": "curve",
      "curve": [ { "temp": 45, "percent": 0 }, { "temp": 60, "percent": 50 }, { "temp": 85, "percent": 100 } ],
      "hotkey": "ctrl+opt+cmd+1" },
    { "name": "meeting", "mode": "fixed", "rpm": 3000, "hotkey": "ctrl+opt+cmd+m" },
    { "name": "auto", "mode": "auto" }
  ]
}
```

- `mode`: `curve` (temperature based), `fixed` (fixed RPM) or `auto` (macOS default).
- `language`: `en` (default) or `ko`.
- `emergencyTemp`: at or above this temperature every profile runs at full speed. **Off (`null`) by default**, so settings such as meeting mode are kept as they are. Apple Silicon throttles itself when it overheats.

## How it works

```
┌──────────────┐  edits config.json  ┌────────────────────────┐  SMC write  ┌─────────┐
│ menu bar app │ ──────────────────▶ │ fanpilot daemon (root) │ ──────────▶ │ fans    │
│ CLI          │ ◀────────────────── │ every 2s: temp → apply │ ◀────────── │ sensors │
└──────────────┘  /var/run/...status └────────────────────────┘  SMC read   └─────────┘
```

- Controlling the fans (writing to the SMC) needs root. So **only the LaunchDaemon (`com.xionwcfm.fanpilot`) controls the fans**, while the GUI and CLI just edit the config file with normal privileges. The privilege boundary stays simple and control continues even when the GUI is closed.
- The average CPU temperature is the mean of the CPU core sensors for each chip generation (M1–M5, Intel), smoothed with an exponential moving average. On an unknown chip the SMC keys are discovered automatically; if no temperature can be read, control is safely left to macOS.
- On Apple Silicon (M1–M4) the daemon releases thermalmonitord with `Ftst=1`, then writes `F0Md=1` and `F0Tg=<rpm>`. Taking over takes a few seconds; the new profile is reported in the status file right away. When the daemon exits (SIGTERM/SIGINT) the fans are always returned to macOS.
- Changes smaller than 50 rpm are ignored to reduce SMC writes.

```
Sources/
  FanPilotCore/   SMC.swift (IOKit), Sensors.swift (CPU average), Fans.swift (fan control),
                  Config.swift (config & curves), Controller.swift (control loop), Hotkey.swift, Installer.swift,
                  L10n.swift (languages: each message is written as L("English", "한국어"))
  fanpilot/       CLI + daemon entry point
  FanPilotBar/    SwiftUI menu bar app, curve editor, Carbon global hotkeys
```

## Development

```bash
swift build
swift test                                   # unit tests: curves, decisions, config, hotkeys, languages
.build/debug/fanpilot daemon --dry-run       # print decisions without touching the fans (no root needed)
./scripts/build-app.sh                       # dist/FanPilot.app (universal)
```

## Roadmap

- [ ] Per-fan curves (models with two fans)
- [ ] Choose other source sensors such as GPU or hottest-core temperature
- [ ] Developer ID signing + notarization, Homebrew cask
- [ ] Verify on a real Intel Mac

## Thanks

The sensor key list and the Apple Silicon fan unlock sequence are based on [exelban/stats](https://github.com/exelban/stats) (MIT).

## License

MIT
