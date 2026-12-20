# oppo-o00o-dev

Termux setup for an Oppo Android device running `proot-distro` Debian as a local-LAN remote `@earendil-works/pi-coding-agent` development host.

## Quick Install (on Termux)

Install Termux from F-Droid or GitHub Releases, then run:

```bash
curl -fsSL https://oppo.o00o.dev | bash
```

Prefer inspecting or running without a pipe:

```bash
curl -fsSL https://oppo.o00o.dev/install.sh -o install.sh && bash install.sh
```

Or without the bootstrap Worker:

```bash
pkg update -y && pkg install -y ca-certificates git gh
gh auth login --hostname github.com --git-protocol https --web
gh repo clone harryngai/oppo-o00o-dev ~/oppo-o00o-dev
bash ~/oppo-o00o-dev/setup.sh
```

## Layout

- `scripts/install.sh` — Public, secret-free Termux bootstrap script (single source of truth served by the Worker). Verifies Termux, installs `git`/`gh`, prompts `gh auth login --web`, clones this private repo, and invokes `setup.sh`.
- `setup.sh` — Idempotent Termux setup: installs `openssh` (port `8022`), `tmux`, `proot-distro`, optional `mosh` (`--with-mosh`), helper commands (`oppo-debian`, `oppo-pi`, `oppo-start`, `oppo-stop`), and runs Debian provisioning.
- `scripts/debian-setup.sh` — Runs inside `proot-distro` Debian: installs base dev packages, Node.js 22 (`>= 22.19.0`, SHA-256 verified official tarball), and `@earendil-works/pi-coding-agent`.
- `config/tmux.conf` — Minimal `tmux` defaults sourced from `~/.tmux.conf`.
- `bootstrap/` — Cloudflare Worker serving `scripts/install.sh` when `User-Agent` starts with `curl/` or on `/install.sh`, and a minimal HTML info page for browsers.
- `tests/test_worker.mjs` — Node tests for the bootstrap Worker routing and headers.

## Helper Commands (in Termux)

- `oppo-start` — Acquires `termux-wake-lock`, starts `sshd` on port `8022`, and prints the LAN SSH command.
- `oppo-stop` — Stops `sshd` and releases the wake lock.
- `oppo-debian` — Opens a shell inside `proot-distro` Debian with `~/projects` mounted at `/root/projects`.
- `oppo-pi` — Acquires wake lock and creates/attaches the `pi` `tmux` session running `pi` inside Debian.

## `setup.sh` Options

```bash
bash ~/oppo-o00o-dev/setup.sh --skip-upgrade
bash ~/oppo-o00o-dev/setup.sh --with-mosh
bash ~/oppo-o00o-dev/setup.sh --update-pi
```

## Bootstrap Worker (`bootstrap/`)

The Worker does **not** proxy this private repository and contains no secrets. It only serves `scripts/install.sh` to `curl` clients and `/install.sh`.

```bash
node --test tests/test_worker.mjs
```

Custom domain routing (`oppo.o00o.dev`) is configured in `bootstrap/wrangler.jsonc`. When deploying on Cloudflare, make sure Bot Fight Mode or WAF challenges do not intercept `curl/` requests on `oppo.o00o.dev`.

## Oppo / ColorOS Notes

- Allow background activity (unrestricted battery usage) for Termux in ColorOS Settings.
- Lock Termux in the Android Recents switcher so the system does not terminate `sshd` or `tmux`.
- On Android 12+, disable child process restrictions in Developer Options if the Phantom Process Killer stops `proot-distro` or `pi`.
- Configure `@earendil-works/pi-coding-agent` provider credentials inside Debian (`oppo-debian`, then `pi`).
- Remote access is LAN-only OpenSSH on port `8022` for now; Tailscale can be added later via the Android app if needed outside home Wi-Fi.
