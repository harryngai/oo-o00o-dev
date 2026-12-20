# oo-o00o-dev

Termux setup for an Android device running `proot-distro` Debian as a local-LAN remote `@earendil-works/pi-coding-agent` development host. Managed via the `oo` CLI.

## Quick Install (on Termux)

Install Termux from F-Droid or GitHub Releases, then run:

```bash
curl -fsSL https://oo.o00o.dev | bash
```

Prefer inspecting or running without a pipe:

```bash
curl -fsSL https://oo.o00o.dev/install.sh -o install.sh && bash install.sh
```

Or without the bootstrap Worker:

```bash
pkg update -y && pkg upgrade -y && pkg install -y ca-certificates openssl git
git clone https://github.com/harryngai/oo-o00o-dev.git ~/oo-o00o-dev
bash ~/oo-o00o-dev/setup.sh
```

Re-running `curl -fsSL https://oo.o00o.dev | bash` on an already installed device pulls the latest `main` (when the checkout is clean) and re-runs `setup.sh` to update `oo`, `VERSION`, Termux helpers, and the Debian shell configuration without overwriting existing SSH keys or custom fonts.

## Layout

- `VERSION` — Single source of truth for the `oo` CLI version.
- `scripts/install.sh` — Public, secret-free Termux bootstrap script (single source of truth served by the Worker). Verifies Termux, upgrades Termux packages and `openssl`, installs `git`, clones or pulls `harryngai/oo-o00o-dev`, and invokes `setup.sh`.
- `setup.sh` — Idempotent Termux setup: installs `openssh` (port `8022`), `tmux`, `proot-distro`, `xz-utils`, `python`, `termux-api`, optional `mosh` (`--with-mosh`), Termux font (`JetBrainsMonoNL Nerd Font Mono v3.5.1`), the `oo` CLI plus `oo-*` wrappers, and runs Debian provisioning.
- `bin/oo` — Unified colorful CLI (respects `NO_COLOR` and TTY detection) for checking full status (`oo` / `oo status`), printing the version (`oo version`), and managing `start`, `stop`, `debian`, `pi`, `font`, `keys`, `agents`, `jobs`, and `update`.
- `scripts/oo-jobs.py` — Stdlib-only Python scheduler for recurring (5-field cron) and one-off (`--in`, `--at`, `--once`) `pi --print` jobs inside a detached `tmux` session (`oo-jobs`).
- `config/debian-color.sh` — Colorful interactive bash prompt (with git branch and exit-code indicator) and `--color=auto` aliases for `proot-distro` Debian.
- `config/ENVIRONMENT.md` — Device-agnostic runtime notes for Android Termux + `proot-distro` Debian, synced into `/root/.pi/agent/ENVIRONMENT.md` (replaces the container-only `hihi` `ENVIRONMENT.md`).
- `config/AGENTS.local.md.example` — Default local rules example (seeded once to `/root/.pi/agent/AGENTS.local.md` if missing, then preserved untouched on updates).
- `config/termux.properties` — Managed 2×7 Termux `extra-keys` shortcut layout tailored for `pi`, `tmux`, and shell work (with swipe-up popups, `bell-character = ignore`, and `terminal-transcript-rows = 10000`).
- `scripts/install-font.sh` — Downloads and SHA-256-verifies `JetBrainsMonoNLNerdFontMono-Regular.ttf` (`nerd-fonts v3.5.1`) into `~/.termux/font.ttf` and runs `termux-reload-settings` to replace Android Termux's default font.
- `scripts/install-keys.sh` — Installs or updates the managed `oo` block in `~/.termux/termux.properties` and runs `termux-reload-settings` (preserves unmanaged custom `extra-keys` unless `--force`).
- `scripts/install-agents.sh` — Fetches public `AGENTS.md`, `skills/`, and `references/` from `harryngai/hihi` (sparse `agents/` checkout) on Termux (without duplicating shared rules inside this repo).
- `scripts/sync-debian-agents.sh` — Syncs the fetched `AGENTS.md`, `references/`, and `skills/` plus `config/ENVIRONMENT.md` into Debian's `/root/.pi/agent/` without touching `auth.json`, `settings.json`, or `sessions/`. Seeds `AGENTS.local.md` from `config/AGENTS.local.md.example` only if missing, and always appends it to `AGENTS.md` (edit or clear freely). Excludes container-only files (`hihi`'s `ENVIRONMENT.md`, `extensions/local-providers.ts`).
- `scripts/debian-setup.sh` — Runs inside `proot-distro` Debian: installs base dev packages, Node.js 22 (`>= 22.19.0`, SHA-256 verified official tarball), `@earendil-works/pi-coding-agent`, optional `cf`/`wrangler` (10s interactive prompt at startup defaulting to No, skipped during fast `oo update`), `config/debian-color.sh`, and synced `hihi` agents when mounted.
- `config/tmux.conf` — Minimal `tmux` defaults sourced from `~/.tmux.conf`.
- `bootstrap/` — Cloudflare Worker serving `scripts/install.sh` when `User-Agent` starts with `curl/` or on `/install.sh`, and a minimal HTML info page for browsers.
- `tests/test_worker.mjs` — Node tests for the bootstrap Worker routing and headers.

## Commands (in Termux)

- `oo` / `oo status` — Shows device/Termux info, battery (when `termux-api` is installed), tracked wake lock, storage, memory, Termux font, Wi-Fi IP, Internet IP, `sshd` state/port/keys/PasswordAuth, `mosh`, `tmux` sessions, jobs runner, repo/projects status, and Debian `node`/`pi` versions (add `--fast` to skip the Internet IP and Debian probes).
- `oo start` (`oo-start`) — Acquires `termux-wake-lock`, starts `sshd` on port `8022` (and `oo-jobs` if enabled jobs exist), and prints the LAN SSH command.
- `oo stop` (`oo-stop`) — Stops `sshd` and `oo-jobs`, and releases the wake lock.
- `oo debian` (`oo-debian`) — Opens a shell inside `proot-distro` Debian with `~/projects` mounted at `/root/projects`.
- `oo pi` (`oo-pi`) — Acquires wake lock and creates/attaches the `pi` `tmux` session running `pi` inside Debian.
- `oo font [--force]` — Installs or replaces `~/.termux/font.ttf` (`JetBrainsMonoNL Nerd Font Mono v3.5.1`).
- `oo keys [--force]` — Installs or updates the `pi`/`tmux` Termux `extra-keys` layout in `~/.termux/termux.properties`.
- `oo agents [--skip-pull]` — Fetches public `harryngai/hihi` (`agents/`) and syncs `AGENTS.md`, `skills/`, and `references/` into Debian's `/root/.pi/agent/` (appends optional `/root/.pi/agent/AGENTS.local.md` if present, so personal preferences survive updates without a separate repo).
- `oo jobs [add|list|run|logs|enable|disable|rm|start|stop]` — Schedules recurring (5-field cron) and one-off (`--in`, `--at`, `--once`) `pi --print` jobs (`oo jobs --help` includes cron examples and safety notes).
- `oo doctor [--check-only]` — Runs observable background checks (`sshd`, wake lock, battery if `termux-api` exists, jobs runner, readable Phantom Process Killer status, Debian) and walks through the 3 Android UI keep-alive steps.
- `oo update [--full] [--update-pi] [--force-keys] [--skip-agents]` — Pulls the latest `main`, runs a fast sync (skips repeated `pkg`/apt/font/Node/`pi` downloads and interactive SSH prompts; use `--full` for full setup or `--update-pi` to upgrade `pi`), and reports available updates for Termux packages, Debian apt, Node.js 22, `pi`, and installed `wrangler`/`cf`.
- `oo version` (`-v`, `--version`) — Prints the installed `oo` version from `VERSION`.

### Termux Extra Keys Layout (`oo keys`)

Swipe up on a button for the popup action:

| Row | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Row 1 | `ESC` (`^C`) | `/` (`\|`) | `-` (`_`) | `~` (`$`) | `HOME` (`END`) | `UP` (`PGUP`) | `KEYBOARD` (`DRAWER`) |
| Row 2 | `S-TAB` (`TAB`) | `NL` (`PASTE`) | `CTRL` (`ALT`) | `^B` (`DET`) | `LEFT` (`◀W`) | `DOWN` (`PGDN`) | `RIGHT` (`W▶`) |

`NL` sends `Ctrl+J` (Pi's universal newline binding, since Termux maps `Shift+Enter` to plain `\r`), `^B` sends the `tmux` prefix (`Ctrl+B`), and `DET` sends `Ctrl+B` then `d` to detach `tmux`. `ALT` works as a swipe-up sticky modifier without a separate button highlight.

## `setup.sh` Options

```bash
bash ~/oo-o00o-dev/setup.sh --skip-upgrade
bash ~/oo-o00o-dev/setup.sh --with-mosh
bash ~/oo-o00o-dev/setup.sh --update-pi
bash ~/oo-o00o-dev/setup.sh --skip-font
bash ~/oo-o00o-dev/setup.sh --force-font
bash ~/oo-o00o-dev/setup.sh --skip-keys
bash ~/oo-o00o-dev/setup.sh --force-keys
bash ~/oo-o00o-dev/setup.sh --skip-agents
```

## Bootstrap Worker (`bootstrap/`)

The Worker contains no secrets. It only serves `scripts/install.sh` to `curl` clients and `/install.sh`, and a minimal HTML info page to browsers.

```bash
node --test tests/test_worker.mjs
```

Custom domain routing (`oo.o00o.dev`) is configured in `bootstrap/wrangler.jsonc`. When deploying on Cloudflare, make sure Bot Fight Mode or WAF challenges do not intercept `curl/` requests on `oo.o00o.dev`.

## Android Keep-Alive & Background Guide

Complete these one-time settings on each Android device so `sshd`, `tmux`, `proot-distro`, `pi`, and `oo jobs` stay alive in the background:

1. **Battery & background activity**: In Android Settings -> Apps -> Termux -> Battery usage, allow unrestricted background activity and turn off "Pause app activity if unused" (exact wording varies on ColorOS, One UI, HyperOS, etc.).
2. **Lock Termux in Recents**: Open the Android Recents switcher and lock Termux so RAM cleanup or "Clear all" does not close it.
3. **Disable Phantom Process Killer (Android 12+)**:
   - Preferred (no PC needed): enable **Developer options** (tap Build number 7 times in About device), then turn on **Disable child process restrictions**.
   - Fallback (older Android 12 without that toggle): temporarily enable USB debugging and run these commands from a computer via `adb`, then turn USB/Wireless debugging back **off**:

     ```bash
     adb shell "/system/bin/device_config set_sync_disabled_for_tests persistent"
     adb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647"
     adb shell "settings put global settings_enable_monitor_phantom_procs false"
     ```

4. **Wake lock & power**: `oo start` and `oo pi` acquire `termux-wake-lock` automatically. Keep the device plugged in for long or overnight `oo jobs` schedules.
5. **Quick health check**: Run `oo doctor` (or `oo doctor --check-only`) in Termux to verify observable background state and walk through the steps above. If Termux previously showed `[Process completed (signal 9)]`, re-check step 3 after any major Android OS update.

## Notes

- Configure `@earendil-works/pi-coding-agent` provider credentials inside Debian (`oo-debian`, then `pi`).
- Remote access is LAN-only OpenSSH on port `8022` for now; Tailscale can be added later via the Android app if needed outside home Wi-Fi.
