#!/usr/bin/env bash
# Fetches public hihi shared AGENTS.md/skills/references on Termux, then
# optionally syncs them into Debian's /root/.pi/agent directory.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENTS_SRC_DIR="${AGENTS_SRC_DIR:-$HOME/.local/share/oo/sources}"
HIHI_SLUG="harryngai/hihi"
HIHI_DIR="$AGENTS_SRC_DIR/hihi"
META_FILE="$AGENTS_SRC_DIR/.sync-meta"

SKIP_PULL=0
SYNC_DEBIAN=1

usage() {
  cat <<'EOF'
Usage: bash scripts/install-agents.sh [options]

Options:
  --skip-pull       Skip fetching from GitHub and reuse local cached checkout
  --no-sync-debian  Only fetch/update source repo on Termux
  -h, --help        Show this help message
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --skip-pull) SKIP_PULL=1 ;;
      --no-sync-debian) SYNC_DEBIAN=0 ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        printf 'Error: unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
  done
}

check_termux() {
  if [[ -z "${TERMUX_VERSION:-}" && "${PREFIX:-}" != "/data/data/com.termux/files/usr" ]]; then
    printf 'Error: install-agents.sh must run inside Android Termux.\n' >&2
    exit 1
  fi
}

sync_repo() {
  local slug="$1"
  local dest="$2"
  local sparse_dir="$3"
  local status_out=""

  if [[ -d "$dest/.git" ]]; then
    status_out="$(git -C "$dest" status --porcelain)"
    if [[ -n "$status_out" ]]; then
      printf 'Warning: local changes in %s; skipping pull.\n' "$dest" >&2
      return 0
    fi
    if ! git -C "$dest" pull --ff-only; then
      printf 'Warning: failed to update %s; keeping existing checkout.\n' "$slug" >&2
    fi
  elif [[ -e "$dest" ]]; then
    printf 'Error: %s already exists and is not a git repository.\n' "$dest" >&2
    return 1
  else
    git clone --depth 1 --filter=blob:none --sparse "https://github.com/${slug}.git" "$dest"
    git -C "$dest" sparse-checkout set "$sparse_dir"
  fi
}

main() {
  local hihi_sha="unknown"

  parse_args "$@"
  check_termux

  mkdir -p "$AGENTS_SRC_DIR"

  if [[ "$SKIP_PULL" -eq 0 ]]; then
    printf 'Fetching %s (agents/)...\n' "$HIHI_SLUG"
    sync_repo "$HIHI_SLUG" "$HIHI_DIR" "agents"
  fi

  if [[ ! -f "$HIHI_DIR/agents/AGENTS.md" ]]; then
    printf 'Error: shared AGENTS.md not found at %s/agents/AGENTS.md.\n' "$HIHI_DIR" >&2
    printf 'Check network access to %s and re-run "oo agents".\n' "$HIHI_SLUG" >&2
    return 1
  fi

  if [[ -d "$HIHI_DIR/.git" ]]; then
    hihi_sha="$(git -C "$HIHI_DIR" rev-parse --short HEAD 2>/dev/null || printf 'unknown')"
  fi

  printf 'HIHI_SHA=%s\n' "$hihi_sha" > "$META_FILE"

  if [[ "$SYNC_DEBIAN" -eq 1 ]]; then
    proot-distro login debian \
      --shared-tmp \
      --bind "$REPO_DIR:/mnt/oo" \
      --bind "$AGENTS_SRC_DIR:/mnt/oo-agents" \
      -- bash /mnt/oo/scripts/sync-debian-agents.sh /mnt/oo-agents
  fi
}

main "$@"
