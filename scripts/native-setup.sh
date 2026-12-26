#!/usr/bin/env bash
# Install into the current user's home only. Never modify system services or shell profiles.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$REPO_DIR/scripts/platform.sh"
source "$REPO_DIR/scripts/node.sh"
if [[ "$OO_PLATFORM" == termux ]]; then
  printf 'Error: use setup.sh on Termux.\n' >&2
  exit 1
fi

skip_agents=0
update_pi=0
for arg in "$@"; do
  case "$arg" in
    --skip-agents) skip_agents=1 ;;
    --update-pi) update_pi=1 ;;
    -h|--help)
      printf 'Usage: bash setup.sh [--skip-agents] [--update-pi]\n\nInstall oo, Node.js (if needed) and Pi for this user. Requires Git, curl, Python 3.9+ and tmux.\n'
      exit 0 ;;
    *) printf 'Error: unsupported option on %s: %s\n' "$OO_PLATFORM" "$arg" >&2; exit 2 ;;
  esac
done

bin_dir="$HOME/.local/bin"
link="$bin_dir/oo"
if [[ -e "$link" || -L "$link" ]]; then
  if [[ ! -L "$link" || "$(readlink "$link")" != "$REPO_DIR/bin/oo" ]]; then
    printf 'Error: refusing to replace unrelated %s. Move it first.\n' "$link" >&2
    exit 1
  fi
fi

missing=()
for tool in git curl tar tmux python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then missing+=("$tool"); fi
done
if [[ ${#missing[@]} -gt 0 ]]; then
  printf 'Missing required tools: %s\n' "${missing[*]}" >&2
  if [[ "$OO_PLATFORM" == macos ]]; then
    printf 'Install with Homebrew: brew install git tmux python\n' >&2
  else
    printf 'Install via your package manager, e.g. Debian/Ubuntu: sudo apt install git curl tar tmux python3\n' >&2
  fi
  exit 1
fi
if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))'; then
  printf 'Error: Python 3.9 or later is required.\n' >&2
  exit 1
fi

printf 'Setting up oo for %s (%s)...\n' "$OO_PLATFORM" "$(uname -m)"
if ! command -v pi >/dev/null 2>&1; then update_pi=1; fi
if ! node_version_ok || { [[ "$update_pi" -eq 1 ]] && ! command -v npm >/dev/null 2>&1; }; then
  install_node_22 "$RUNTIME_DIR"
  hash -r
fi
if [[ "$update_pi" -eq 1 ]]; then
  npm install --global --prefix "$RUNTIME_DIR" "$PI_PACKAGE"
  hash -r
fi
if ! command -v pi >/dev/null 2>&1; then
  printf 'Error: Pi is not available after installation.\n' >&2
  exit 1
fi

mkdir -p "$bin_dir" "$PROJECTS_DIR"
if [[ ! -L "$link" ]]; then ln -s "$REPO_DIR/bin/oo" "$link"; fi
if [[ "$skip_agents" -eq 0 ]]; then
  if ! bash "$REPO_DIR/scripts/install-agents.sh"; then
    printf 'Warning: could not sync agents. Retry with oo agents.\n' >&2
  fi
fi

"$link" version
printf 'Installed %s. If needed, add this to your shell profile:\n  export PATH="$HOME/.local/bin:$PATH"\n' "$link"
printf 'Run oo doctor, then oo pi. Projects: %s\n' "$PROJECTS_DIR"
printf 'No SSH settings or background services were changed. Use oo start to resume enabled jobs.\n'
