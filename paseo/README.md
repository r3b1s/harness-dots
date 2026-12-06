# paseo

Tracked [Paseo](https://paseo.sh) configuration, installed into `$PASEO_HOME` (default `~/.paseo`). Live state, keys, logs, `daemon.auth`, installed plugins and plugin settings stay in `$PASEO_HOME` and are not tracked.

## Layout

| Path | Role |
|---|---|
| `config.json` | Source merged into `$PASEO_HOME/config.json` (expands `$PASEO_HOME`, `$COI_HOME`, `$HOME`, `$PASEO_TAILNET_HOST`, `$PASEO_TAILNET_SHORTNAME`) |
| `paseo.env.example` | Variables for `install.sh`; copy to `paseo.env` (gitignored) or export them |
| `install.sh` | Deep-merges `config.json` over the live file (keeping live `daemon.auth` and UI-only keys); never symlinks. `--tailscale-serve` exposes the daemon over HTTPS on the tailnet |
| `gen-pi-providers.py` | Updates `pi` / `pi-*` entries in `config.json` from `../pi/bash/` |

## What `config.json` holds

- **Daemon settings:** `listen`, `hostnames`, `cors`, `mcp`, `browserTools`, `relay`; `app.baseUrl`.
- **Agent profiles** (`daemon.agentProfiles`, merged by `id`): `WRK_*` for delegated coding, `EXPL_*` for exploring codebases and docs, `ADV_*` for `/paseo-advisor`. They all use Paseo's built-in providers (`claude`, `codex`, `antigravity`, `muse`, `omp`).
- **Providers** (`agents.providers`): `enabled` flags for built-in providers, plus one provider per pi profile written by `gen-pi-providers.py` (`pi` overrides the built-in; `pi-<name>` extends it).
- **Features:** dictation and voice mode, with local TTS (`kokoro-en-v0_19`, speed 1.25).

## Tailnet hostname

The real tailnet name is never tracked. `config.json` uses placeholders:

- `daemon.hostnames`: `$PASEO_TAILNET_SHORTNAME`, `$PASEO_TAILNET_HOST`
- `daemon.cors.allowedOrigins`: `https://$PASEO_TAILNET_HOST:6767`

`install.sh` takes `PASEO_TAILNET_HOST` (the MagicDNS name, e.g. `machine.tailnet-name.ts.net`) from the environment, or else from `paseo.env`; the short name is its first label. If the variable is unset, `install.sh` warns and leaves those two keys out of the merge, so the live values stay as they are.

```bash
cp paseo.env.example paseo.env   # then edit PASEO_TAILNET_HOST
```

## HTTPS on the tailnet (`tailscale serve`)

The daemon listens on loopback only (`daemon.listen`: `127.0.0.1:6767`). `install.sh --tailscale-serve` puts Tailscale's HTTPS proxy in front of it, after installing the config (and reloading, with `--reload`):

```bash
tailscale serve --bg --https=6767 http://127.0.0.1:6767
```

Clients then connect to `https://$PASEO_TAILNET_HOST:6767` (CLI: `paseo --host wss://$PASEO_TAILNET_HOST:6767`). That HTTPS origin is what `daemon.cors.allowedOrigins` and `daemon.hostnames` already allow, and it lets `https://app.paseo.sh` reach the daemon, since browsers block a plain `ws://` connection from an https page. The port comes from the main `daemon.listen` address. The mapping is reachable from the tailnet only (no Funnel) and persists in tailscaled across reboots, and rerunning the flag is a no-op once it is in place. The daemon password (`daemon.auth`) still applies to proxied connections.

Before changing anything, the flag checks that:

- `PASEO_TAILNET_HOST` is this node's MagicDNS name, and the tailnet has HTTPS certificates enabled;
- the main listener is loopback, and `daemon.listen` binds no tailnet address on the same port. The Paseo app's Tailscale toggle adds one, and that would collide with the serve listener, so leave the toggle off. If the running daemon still has it, `paseo reload` drops it;
- `tailscale serve` has nothing else on that port. A different config there is shown and left alone.

`install.sh --tailscale-serve-off` removes the mapping, and only if it is exactly the one above. With `--dry-run`, both flags query tailscale but change nothing.

## Usage

```bash
./gen-pi-providers.py --dry-run       # preview pi provider updates in config.json
./gen-pi-providers.py --check         # verify pi providers are up to date

./install.sh --dry-run                # preview diff against ~/.paseo
./install.sh --reload                 # install config (backup: config.json.bak) and run `paseo reload`
./install.sh --replace                # overwrite live config.json (keeps only live daemon.auth)
./install.sh --reload --tailscale-serve   # install, reload, then serve HTTPS on the tailnet
./install.sh --tailscale-serve-off    # remove the tailscale serve mapping
```

`paseo reload` applies providers, agent profiles, most UI-level settings and the extra (comma-separated) `daemon.listen` addresses; other daemon-level settings, such as the main `daemon.listen` address, need `systemctl --user restart paseo`.

## `coi` providers

This directory tracks no `coi` providers or wrapper scripts. `coi` profiles live in [../coi/](../coi/README.md). Any `*-coi` provider in the live config comes from a Paseo plugin and is managed there.
