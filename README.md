# RDC Control

A tiny native **menu-bar app for macOS** that starts, stops, and monitors the
[Remote Desktop Commander](https://github.com/desktop-commander/remote-desktop-commander)
device agent on your Mac — no terminal commands, no web page.

The device agent (a launchd service running `desktop-commander remote
--persist-session`) is what lets ChatGPT/Claude/Cursor reach your computer's
filesystem and shell from the web. RDC Control gives you a clean on/off switch
in the menu bar plus live status.

## Preview

Menu-bar status icon (with the green dot when the service is running):

![Menu bar icon](assets/menubar-status.png)

Dropdown menu (actual capture):

![Menu dropdown](assets/menu-dropdown.png)

## Features

- **Menu-bar status** — green/red dot shows whether the service is running;
  shows PID, device name, account, and online/offline state
- **Start / Stop / Restart** with a confirmation dialog before stopping
- **Pairing code alert** — when the agent waits for device verification, the
  current code is shown right in the menu (with copy + open-verify-page)
- **Recent log viewer** — last 12 lines of the agent log, plus open the full
  log file
- **Auto-refresh** every 5 seconds
- Native Swift/AppKit, **zero dependencies**, no network listener

## Requirements

- macOS 13+
- [Remote Desktop Commander](https://github.com/desktop-commander/remote-desktop-commander)
  device agent paired on this machine (see below)
- Xcode Command Line Tools to build from source

## Install (prebuilt)

1. Download the latest release from the Releases page.
2. Copy `RDCControl.app` to `/Applications` (or anywhere you like).
3. Launch it — the menu-bar icon appears. Done.

## Install (build from source)

```bash
git clone https://github.com/misternay/rdc-control.git
cd rdc-control
make build        # or: ./build.sh
make run          # opens build/RDCControl.app
```

## Pairing the device agent (if not done yet)

The launchd service that RDC Control manages must exist first:

```bash
npx --yes @wonderwhy-er/desktop-commander@latest remote --persist-session
```

Follow the device-flow verification once. To keep it always-on (and reachable
again after reboot), install it as a LaunchAgent at
`~/Library/LaunchAgents/com.desktopcommander.device.plist` with
`RunAtLoad` + `KeepAlive` — RDC Control then manages that service for you.
See the Remote Desktop Commander README for details.

## Usage

Click the menu-bar icon:

| Item | Action |
| --- | --- |
| ●/○ status line | Current service state (running/stopped) |
| ▶ Start service | `launchctl bootstrap gui/<uid> <plist>` |
| ■ Stop service | `launchctl bootout gui/<uid>/<label>` (asks first) |
| ↻ Restart service | Stop, then start |
| ⚠️ Verify code: XXXX-XXXX | Click to open the verify page; "Copy verify code" copies it |
| Recent log ▸ | Last 12 log lines + open the log file |
| Open Dashboard | Remote Desktop Commander web dashboard |

## How it works

```
┌────────────┐   launchctl print/bootstrap/bootout   ┌─────────────────────┐
│ RDC Control│ ─────────────────────────────────────▶ │ launchd            │
│ (menu bar) │ ◀───────────────────────────────────── │ gui/<uid>          │
└────────────┘        state + pid                     │ com.desktopcommander│
                                                      │ .device            │
                                                      └─────────────────────┘
```

The app reads the agent's log
(`~/Library/Logs/desktop-commander-device.log`) to derive device info, online
status, and any pending pairing code. All operations stay inside the per-user
launchd domain; no administrator rights are required.

## Security

See [SECURITY.md](SECURITY.md). Highlights: no network listener, no stored
credentials, no privilege elevation, no shell interpolation.

## Project layout

```
RDCControl.swift     # entire app (ServiceController logic + AppDelegate UI)
packaging/Info.plist # app bundle metadata (LSUIElement = menu-bar only)
build.sh             # compile + assemble RDCControl.app
Makefile             # make build | make run
```

## License

[MIT](LICENSE)
