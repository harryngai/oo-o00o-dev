# Environment

Generic runtime notes for **Android Termux + `proot-distro` Debian** running `@earendil-works/pi-coding-agent`. Maintained in `oppo-o00o-dev/config/ENVIRONMENT.md` and synced into `~/.pi/agent/ENVIRONMENT.md` by `oppo agents` and `oppo update`. Do not edit the synced copy directly.

## Runtime Boundary

- This session runs inside a `proot-distro` Debian container hosted on Android Termux.
- `root` inside Debian is emulated over an unprivileged Android app UID. There is no `systemd`/`systemctl`, no Docker/Podman kernel namespaces, no privileged mounts, and no direct USB/serial/hardware device access.
- Avoid `sudo` assumptions or service commands (`systemctl`, `service`). Run background processes with `tmux` on the Termux host side.
- `/tmp` is shared with Termux when launched via `proot-distro login debian --shared-tmp`. Use `mktemp` for temporary files.

## Host vs Container Responsibilities

- **Termux host** manages `sshd` (default port `8022`), `tmux`, `termux-wake-lock`, font (`~/.termux/font.ttf`), shortcut keys (`~/.termux/termux.properties`), and GitHub CLI authentication (`gh`).
- **Debian container** runs `pi`, Node.js (`>= 22.19.0` in `/usr/local`), and project dev toolchains.
- Termux `~/projects` is bind-mounted at `/root/projects`. Keep project work under `/root/projects` so it persists cleanly across container updates.

## Network & Background Stability

- Networking and active VPN routing are inherited directly from Android.
- Long-running sessions depend on `termux-wake-lock` and Android battery settings allowing unrestricted background execution. If the OS terminates `proot-distro` or `pi`, check Android battery optimization and child-process limits in Developer Options.

## Installed Tools & Agent Configuration

- Base Debian packages: `ca-certificates`, `curl`, `git`, `ripgrep` (`rg`), `jq`, `build-essential`, `python3`, `python3-venv`, `python3-pip`, `xz-utils`, `tmux`, `openssh-client`.
- Node.js `>= 22.19.0` and global `@earendil-works/pi-coding-agent` (`pi`).
- `~/.pi/agent/AGENTS.md`, `skills/`, `references/`, and `ENVIRONMENT.md` are synced from authoritative sources via `oppo agents` / `oppo update`. User state (`auth.json`, `settings.json`, `models.json`, `mcp.json`, `keybindings.json`, `sessions/`) is preserved untouched.
- Never assume container-only `hihi` paths (such as `/tmp/settings/pi`, `/opt/hihi`, or browser sidecars) exist in this environment.
