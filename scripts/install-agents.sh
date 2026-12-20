#!/usr/bin/env bash
# Fetches authoritative hihi shared AGENTS.md/skills/references and the private
# overlay repo on Termux using gh auth, then optionally syncs them into Debian's
# /root/.pi/agent directory.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENTS_SRC_DIR="${AGENTS_SRC_DIR:-$HOME/.local/share/oppo-o00o-dev/sources}"
HIHI_SLUG="harryngai/hihi"
PRIV_SLUG="harryngai/hihi-sh-agents-private"
HIHI_DIR="$AGENTS_SRC_DIR/hihi"
PRIV_DIR="$AGENTS_SRC_DIR/hihi-sh-agents-private"
META_FILE="$AGENTS_SRC_DIR/.sync-meta"

SKIP_PULL=0
SYNC_DEBIAN=1

usage() {
  cat <<'EOF'
Usage: bash scripts/install-agents.sh [options]

Options:
  --skip-pull       Skip fetching from GitHub and reuse local cached checkouts
  --no-sync-debian  Only fetch/update source repos on Termux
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

git_gh() {
  # GIT_CONFIG_* propagates credential.helper into child promisor fetches
  # during partial/sparse clones without modifying global ~/.gitconfig.
  GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="credential.helper" \
    GIT_CONFIG_VALUE_0="!gh auth git-credential" \
    git "$@"
}

sync_repo() {
  local slug="$1"
  local dest="$2"
  local sparse_dir="${3:-}"
  local status_out=""

  if [[ -d "$dest/.git" ]]; then
    status_out="$(git -C "$dest" status --porcelain)"
    if [[ -n "$status_out" ]]; then
      printf 'Warning: local changes in %s; skipping pull.\n' "$dest" >&2
      return 0
    fi
    if ! git_gh -C "$dest" pull --ff-only; then
      printf 'Warning: failed to update %s; keeping existing checkout.\n' "$slug" >&2
    fi
  elif [[ -e "$dest" ]]; then
    printf 'Error: %s already exists and is not a git repository.\n' "$dest" >&2
    return 1
  else
    if [[ -n "$sparse_dir" ]]; then
      git_gh clone --depth 1 --filter=blob:none --sparse "https://github.com/${slug}.git" "$dest"
      git_gh -C "$dest" sparse-checkout set "$sparse_dir"
    else
      git_gh clone --depth 1 "https://github.com/${slug}.git" "$dest"
    fi
  fi
}

main() {
  local hihi_sha="unknown"
  local priv_sha="none"
  local can_pull=0

  parse_args "$@"
  check_termux

  mkdir -p "$AGENTS_SRC_DIR"

  if [[ "$SKIP_PULL" -eq 0 ]]; then
    if command -v gh >/dev/null 2>&1 && gh auth status --hostname github.com >/dev/null 2>&1; then
      can_pull=1
    else
      printf 'Warning: GitHub CLI not authenticated; using cached agent sources if present.\n' >&2
    fi
  fi

  if [[ "$can_pull" -eq 1 ]]; then
    printf 'Fetching %s (agents/)...\n' "$HIHI_SLUG"
    sync_repo "$HIHI_SLUG" "$HIHI_DIR" "agents"
    printf 'Fetching %s...\n' "$PRIV_SLUG"
    if ! sync_repo "$PRIV_SLUG" "$PRIV_DIR"; then
      printf 'Warning: could not fetch %s; continuing without private overlay update.\n' "$PRIV_SLUG" >&2
    fi
  fi

  if [[ ! -f "$HIHI_DIR/agents/AGENTS.md" ]]; then
    printf 'Error: shared AGENTS.md not found at %s/agents/AGENTS.md.\n' "$HIHI_DIR" >&2
    printf 'Ensure gh is signed in with access to %s and re-run "oppo agents".\n' "$HIHI_SLUG" >&2
    return 1
  fi

  if [[ -d "$HIHI_DIR/.git" ]]; then
    hihi_sha="$(git -C "$HIHI_DIR" rev-parse --short HEAD 2>/dev/null || printf 'unknown')"
  fi
  if [[ -d "$PRIV_DIR/.git" ]]; then
    priv_sha="$(git -C "$PRIV_DIR" rev-parse --short HEAD 2>/dev/null || printf 'none')"
  fi

  cat > "$META_FILE" <<EOF
HIHI_SHA=${hihi_sha}
PRIV_SHA=${priv_sha}
EOF

  if [[ "$SYNC_DEBIAN" -eq 1 ]]; then
    proot-distro login debian \
      --shared-tmp \
      --bind "$REPO_DIR:/mnt/oppo-o00o-dev" \
      --bind "$AGENTS_SRC_DIR:/mnt/oppo-agents" \
      -- bash /mnt/oppo-o00o-dev/scripts/sync-debian-agents.sh /mnt/oppo-agents
  fi
}

main "$@"
