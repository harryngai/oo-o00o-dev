# oo-o00o-dev

Run [Pi](https://www.npmjs.com/package/@earendil-works/pi-coding-agent) interactively or on a schedule with one CLI on Android Termux, native Linux and macOS. Sessions, workspaces and jobs stay on the host. The Cloudflare Worker only serves the installer and landing page.

## Install

| Host | Before installing | Where Pi runs |
| --- | --- | --- |
| Android | Open Termux from F-Droid or GitHub Releases. Use a trusted network. | Debian via `proot-distro` |
| Linux | Install Git, curl, tar, Python 3.9+ and tmux. For example, `sudo apt install git curl tar tmux python3` on Debian/Ubuntu. | Native, as your current user |
| macOS | Install Git, Python 3.9+ and tmux, e.g. `brew install git python tmux`. The system Bash is supported. | Native, as your current user |

Run in the target host's shell, **without sudo**:

```bash
curl -fsSL https://oo.o00o.dev | bash
```

To inspect first or pass options:

```bash
curl -fsSL https://oo.o00o.dev/install.sh -o install.sh
less install.sh
bash install.sh
```

Alternatively, clone the repo into `~/oo-o00o-dev` and run `bash ~/oo-o00o-dev/setup.sh`. Set `OO_DIR` to an absolute path to change the checkout location. Keep the checkout, since the CLI uses its scripts at runtime.

**Linux and macOS:** Setup links `~/.local/bin/oo` to the checkout, creates `~/projects` and reuses existing Node.js (>= 22.19.0) and Pi commands. If needed, it installs a SHA-256-verified Node.js 22 distribution (arm64 or x64) and Pi under `~/.local/share/oo/runtime`. On other CPUs or non-glibc Linux, provide compatible Node.js and npm first. No system packages, SSH settings, shell profiles or tmux config are changed. If necessary add `export PATH="$HOME/.local/bin:$PATH"` to your shell profile and reopen the terminal.

**Android Termux:** Setup upgrades Termux packages, configures tmux, font and shortcut keys, installs Debian and starts Termux OpenSSH (default port 8022) and the wake lock. SSH is intended for trusted networks, **not** restricted to LAN interfaces by oo. Check your network and authentication settings. Pass `--skip-start` to avoid starting services. Termux:API, installed from the same source as Termux, enables battery and Wi-Fi diagnostics.

## First session

```bash
oo doctor
oo pi
```

Use `/login` inside Pi to configure a provider. Detach with Ctrl+B then D and reconnect using `oo pi`. A lost SSH connection does not close tmux. Exiting Pi leaves a shell in the session. Inside another tmux session, `oo pi` switches clients instead of nesting tmux. Inside the `pi` session it starts Pi in the current window.

| Command | Behavior |
| --- | --- |
| `oo` or `oo status [--fast]` | Host, tmux, jobs, checkout, projects and runtime versions. Fast mode skips version probes and Termux public-IP lookups. |
| `oo doctor [--check-only]` | Native dependencies and helper availability, or Android diagnostics and optional setup walkthrough. |
| `oo start` / `oo stop` | Resume enabled jobs or stop scheduling. On Termux also start/stop sshd and acquire/release the wake lock. Native SSH is always OS-managed. Neither command closes the interactive Pi session. |
| `oo jobs --help` | Recurring and one-off jobs, latest logs and runner controls. |
| `oo agents [--skip-pull]` | Sync shared resources or use the cached checkout offline. |
| `oo update [--update-pi] [--skip-agents]` | Fast-forward a clean checkout and reapply setup without starting services. Pi upgrades are opt-in. Native upgrades use oo's private prefix, not your system installation. |
| `oo version` | Print the checkout's `VERSION`. |

### Scheduled jobs

```bash
oo jobs add '0 9 * * 1-5' ./report.md --dir ~/projects/demo --no-start
oo jobs list
oo jobs start
oo jobs add --in 30m 'Summarize the local changes without editing files'
oo jobs logs JOB_ID
```

The dedicated `oo-jobs` tmux session runs the Python scheduler. Scheduling uses local time. `add` starts the runner unless given `--no-start` (which does not pause an existing runner). The runner reads prompt files again at execution time. New cron jobs first become eligible in a future minute. Missed cron minutes are not replayed. Overdue `--at` and `--in` jobs run when scheduling resumes. Stop scheduling before maintenance and check for in-flight jobs separately.

Jobs run `pi --print` with tool access and may incur provider charges. Use trusted prompts and workspaces. `--dir` must stay under `~/projects`, mapped to `/root/projects` on Termux. This is not a security sandbox. Keep prompts, job definitions and logs in `~/.local/state/oo` private. After a reboot, use `oo start` to resume. Native Pi sessions and the runner request sleep prevention with `caffeinate` or `systemd-inhibit` where available. OS policy may still suspend the machine.

### Shared agents

Setup and updates sync [harryngai/hihi-sh/agents](https://github.com/harryngai/hihi-sh/tree/main/agents) unless given `--skip-agents`. The active Pi directory defaults to `~/.pi/agent` on native hosts and `/root/.pi/agent` in Debian. On native hosts `PI_CODING_AGENT_DIR` can select another absolute path.

- `AGENTS.md` combines shared rules with `AGENTS.local.md`, seeded once from the local example. Edit the local file, then run `oo agents`.
- `ENVIRONMENT.md` describes the actual host instead of the upstream container environment.
- Skills and references are synced per file. A checksum manifest protects local edits. Unknown conflicting files are kept and reported, not overwritten. Files removed upstream are not automatically deleted.
- The sync does not install hihi extensions or modify authentication, settings or sessions.

### Termux-only commands

- `oo debian` opens a guest shell in `/root/projects`. Pass commands after `--`, e.g. `oo debian -- node -v`.
- `oo font [--force]` installs JetBrainsMonoNL Nerd Font Mono v3.5.1. `oo keys [--force]` manages the Termux extra keys. Both preserve custom settings by default and back up forced replacements.
- `oo update --full` runs full provisioning, including package and SSH prompts. `--force-keys` replaces unmanaged shortcut keys. The default update uses fast provisioning and reports available Termux, Debian, Node.js and Pi updates.
- The compatibility commands `oo-start`, `oo-stop`, `oo-debian` and `oo-pi` remain available.

### Termux Extra Keys Layout (`oo keys`)

Swipe up on a button for the popup action:

| Row | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Row 1 | `ESC` (`^C`) | `/` (`\|`) | `-` (`_`) | `~` (`$`) | `HOME` (`END`) | `UP` (`PGUP`) | `KEYBOARD` (`DRAWER`) |
| Row 2 | `S-TAB` (`TAB`) | `NL` (`PASTE`) | `CTRL` (`ALT`) | `^B` (`DET`) | `LEFT` (`◀W`) | `DOWN` (`PGDN`) | `RIGHT` (`W▶`) |

`NL` sends `Ctrl+J` (Pi's universal newline binding, since Termux maps `Shift+Enter` to plain `\r`), `^B` sends the `tmux` prefix (`Ctrl+B`), and `DET` sends `Ctrl+B` then `d` to detach `tmux`. `ALT` works as a swipe-up sticky modifier without a separate button highlight.

### Termux `setup.sh` options

```bash
bash ~/oo-o00o-dev/setup.sh --skip-upgrade
bash ~/oo-o00o-dev/setup.sh --skip-start
bash ~/oo-o00o-dev/setup.sh --with-mosh
bash ~/oo-o00o-dev/setup.sh --update-pi
bash ~/oo-o00o-dev/setup.sh --skip-font
bash ~/oo-o00o-dev/setup.sh --force-font
bash ~/oo-o00o-dev/setup.sh --skip-keys
bash ~/oo-o00o-dev/setup.sh --force-keys
bash ~/oo-o00o-dev/setup.sh --skip-agents
```

## Development and bootstrap Worker

The Worker contains no secrets. It only serves `scripts/install.sh` to `curl` clients and `/install.sh`, and a minimal HTML info page to browsers.

```bash
python3 -m unittest discover -s tests
cd bootstrap
npm install
npm test
npm run typecheck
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
