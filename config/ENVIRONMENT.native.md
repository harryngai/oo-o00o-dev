# Environment

This is a native **{{platform}}** Pi session started with `oo`. It uses the current account's permissions and files, not an isolated Debian guest or Docker container. Do not assume root, passwordless sudo, container sidecars, or Termux commands are available.

- The default workspace is `~/projects`. Scheduled jobs use their selected project directory. A working directory is not a sandbox.
- `oo pi` uses the `pi` tmux session. `oo jobs` uses a separate `oo-jobs` scheduler. The OS manages SSH and system services.
- `oo` puts its optional per-user Node.js and Pi installation in `~/.local/share/oo/runtime`. Prefer the system's existing package manager for other developer tools.
- `oo agents` syncs shared rules, skills and references. Keep personal instructions in `AGENTS.local.md` alongside this file and credentials out of instructions and logs.
