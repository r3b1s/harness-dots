# paseo

Tracked [Paseo](https://paseo.sh) configuration, installed into `$PASEO_HOME` (default `~/.paseo`). Live state, keys, logs, `daemon.auth`, installed plugins and plugin settings stay in `$PASEO_HOME` and are not tracked.

## Layout

| Path | Role |
|---|---|
| `config.json` | Source merged into `$PASEO_HOME/config.json` (expands `$PASEO_HOME`, `$COI_HOME`, `$HOME`, `$PASEO_TAILNET_HOST`, `$PASEO_TAILNET_SHORTNAME`) |
| `paseo.env.example` | Variables for `install.sh`; copy to `paseo.env` (gitignored) or export them |
| `install.sh` | Deep-merges `config.json` over the live file (keeping live `daemon.auth` and UI-only keys); never symlinks |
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

## Usage

```bash
./gen-pi-providers.py --dry-run       # preview pi provider updates in config.json
./gen-pi-providers.py --check         # verify pi providers are up to date

./install.sh --dry-run                # preview diff against ~/.paseo
./install.sh --reload                 # install config (backup: config.json.bak) and run `paseo reload`
./install.sh --replace                # overwrite live config.json (keeps only live daemon.auth)
```

`paseo reload` applies providers, agent profiles and most UI-level settings; daemon-level settings such as `daemon.listen` need `systemctl --user restart paseo`.

## `coi` providers

This directory tracks no `coi` providers or wrapper scripts. `coi` profiles live in [../coi/](../coi/README.md). Any `*-coi` provider in the live config comes from a Paseo plugin and is managed there.
