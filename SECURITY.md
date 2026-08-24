# Security

## Threat model

RDC Control is a small menu-bar app that starts, stops, and reports the state
of one per-user launchd agent (`com.desktopcommander.device`) that runs the
[Remote Desktop Commander](https://github.com/desktop-commander/remote-desktop-commander)
device agent.

The app itself:

- **Has no network listener** — it never opens a port, and it is not a server.
  The web-based alternative (a localhost HTTP widget) was deliberately avoided
  in this native version.
- **Stores no credentials.** The pairing token / OAuth session belongs to the
  Remote Desktop Commander device agent, not to this app.
- **Never elevates privileges.** All `launchctl` calls target the per-user
  `gui/<uid>` domain; no `sudo`, no root daemons.
- **Shells out without a shell.** `/bin/launchctl` is executed with an argument
  array via `Process`, so there is no shell interpolation and no command
  injection surface.

## What this app controls

The Remote Desktop Commander device agent is, by design, **remote code
execution** on this machine for any AI assistant authorized on your account
(filesystem + shell access). RDC Control only flips the service on/off; it
adds no new permissions.

Practical recommendations for anyone using the underlying agent:

1. Enable **MFA** on the account used to sign in to Remote Desktop Commander
   (and on your AI-provider account).
2. Treat connected AI accounts as credentials — revoke devices you no longer
   use from the [dashboard](https://mcp.desktopcommander.app).
3. Review `blockedCommands` / `allowedDirectories` in the device agent
   configuration before delegating privileged work.

## Reporting a vulnerability

Open a GitHub issue with the `security` label, or reach out directly.
Please do not include live pairing codes or session tokens in reports.
