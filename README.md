# harness-dots

Configuration for coding-agent harnesses: [Pi](https://pi.dev) in `pi/` and [oh-my-pi](https://github.com/can1357/oh-my-pi) (`omp`) in `omp/`. Each of those directories is that harness's global config home; `~/.pi` and `~/.omp` are not used. Harness-agnostic pieces (`system-prompts/`, `skills/`) and the shared bash glue (`bash/`, `install.sh`) sit at the root. See [AGENTS.md](AGENTS.md) for the full conventions.

`omp` is a pi derivative and reads many of the same environment variables (`PI_CODING_AGENT_DIR` above all). Launched carelessly, one harness pollutes the other's config and session history. The launchers here scrub those variables before every run, so launch through them rather than with hand-set variables.

## Launching from bash

Each harness has entry points in `<harness>/bash/`:

| Command | Harness | Profile |
|---|---|---|
| `vpi` | pi | `pi/agent`, no appended prompt |
| `pi-ctf` | pi | `pi/agent_ctf` + `system-prompts/append_ctf_0.md` |
| `vomp` | omp | `omp/agent` (omp's default profile), no appended prompt |

Use them either way:

- **Run:** `./install.sh` symlinks every entry point onto PATH (`~/.local/bin`, or `--bin-dir DIR` / `PI_BIN_DIR`; `--harness omp` or `--only vomp` to narrow it). They then work in scripts, cron and other non-interactive shells too. `./install.sh --uninstall` removes only the links it made.
- **Source:** add `source ~/Dotfiles/harness-dots/bash/rc.bash` to `~/.bashrc`. It sources `pi/bash/rc.bash` and `omp/bash/rc.bash`, which define the same commands as shell functions.

Harness subcommands work through any of them: `pi-ctf install npm:pkg`, `vpi list`, `vomp config list`.

Everything specific to a profile (profile, prompt file, extra environment variables in `env_extra`) sits in the marked `PROFILE` block of its file. The real `pi` / `omp` binary must be on PATH; with mise, that means `mise activate` or its shims.

## Paseo and coi

`paseo/config.json` is the tracked source for Paseo's `~/.paseo/config.json`: daemon settings, agent profiles (`daemon.agentProfiles`, all on Paseo's built-in providers), built-in provider `enabled` flags, voice settings, and one provider per pi profile. `paseo/install.sh` expands `$PASEO_HOME`/`$COI_HOME`/`$HOME` placeholders, plus `$PASEO_TAILNET_HOST`/`$PASEO_TAILNET_SHORTNAME` from the environment or the gitignored `paseo/paseo.env` (see `paseo/paseo.env.example`), so the tailnet name never reaches the repo. It then merges the result over the live copy in `$PASEO_HOME` (default `~/.paseo`), so the daemon password and UI edits never reach the repo either; `--dry-run` shows the diff, and `paseo reload` applies it. `paseo/gen-pi-providers.py` adds one Paseo provider per pi profile (`pi`, `pi-ctf`), each launched through its entry point.

`coi/` tracks `coi` profiles (`agy`, `claude`, plus the desktop profiles `desktop`, `claude-desktop`, `agy-desktop`, `commandcode-desktop`) defining image builds (`coi-agy`, `coi-desktop`, `coi-agy-desktop`) and isolated `$COI_HOME/state/` mounts, alongside `coi/bin/coi-desktop` for managing named Chromium login seeds and active desktop URLs. `coi/install.sh` expands placeholders in `profiles/*`, copies `profiles/*` and `bin/*` into `$COI_HOME` (default `~/.coi`) without running `coi build`. Details in [AGENTS.md](AGENTS.md#paseo), [coi/README.md](coi/README.md) and [paseo/README.md](paseo/README.md).

## Shared logins

- **pi:** `/login` in one profile (e.g. `vpi`), then run `pi/copy-auth.sh`. It copies that profile's `auth.json` and `models.json` into every other pi profile (`--from`/`--to` to choose; a replaced file is kept as `.bak`). The files stay untracked.
- **omp:** each profile keeps its own logins in its `agent.db`; log in with `/login` or `vomp login <provider>`.

## Runtime state

Both harnesses keep sessions, credentials and caches inside their config home, so inside this repo. `pi/.gitignore` and `omp/.gitignore` keep that out of git (omp's is an allowlist, since omp writes far more), and each pi profile keeps its own tracked `settings.json` (with its own extensions: `pi-ctf install npm:pkg`).
