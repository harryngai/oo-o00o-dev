#!/usr/bin/env bash
# Installs pi/tmux-friendly Termux extra-keys and terminal defaults into
# ~/.termux/termux.properties using a managed marker block.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROPS_SRC="$REPO_DIR/config/termux.properties"
TERMUX_CONF_DIR="$HOME/.termux"
PROPS_DEST="$TERMUX_CONF_DIR/termux.properties"
MARKER_BEGIN="# >>> oo >>>"
MARKER_END="# <<< oo <<<"

FORCE=0
TMP_FILE=""

cleanup() {
  if [[ -n "$TMP_FILE" && -f "$TMP_FILE" ]]; then
    rm -f -- "$TMP_FILE"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: bash scripts/install-keys.sh [--force]

Options:
  --force     Replace an existing unmanaged extra-keys setting (creates a backup)
  -h, --help  Show this help message
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --force) FORCE=1 ;;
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
    printf 'Error: install-keys.sh must run inside Android Termux.\n' >&2
    exit 1
  fi
}

main() {
  local backup=""

  parse_args "$@"
  check_termux

  if [[ ! -s "$PROPS_SRC" ]]; then
    printf 'Error: %s not found.\n' "$PROPS_SRC" >&2
    exit 1
  fi

  mkdir -p "$TERMUX_CONF_DIR"

  if [[ ! -f "$PROPS_DEST" ]]; then
    cp "$PROPS_SRC" "$PROPS_DEST"
    chmod 644 "$PROPS_DEST"
  elif grep -Fq "$MARKER_BEGIN" "$PROPS_DEST" && grep -Fq "$MARKER_END" "$PROPS_DEST"; then
    TMP_FILE="$(mktemp "$TERMUX_CONF_DIR/.termux.properties.XXXXXX")"
    awk -v begin="$MARKER_BEGIN" -v end="$MARKER_END" -v src="$PROPS_SRC" '
      $0 == begin {
        while ((getline line < src) > 0) print line
        close(src)
        in_block = 1
        next
      }
      $0 == end {
        in_block = 0
        next
      }
      !in_block { print }
    ' "$PROPS_DEST" > "$TMP_FILE"
    chmod 644 "$TMP_FILE"
    mv -f "$TMP_FILE" "$PROPS_DEST"
    TMP_FILE=""
  elif grep -Fq "# >>> oppo-o00o-dev >>>" "$PROPS_DEST" && grep -Fq "# <<< oppo-o00o-dev <<<" "$PROPS_DEST"; then
    TMP_FILE="$(mktemp "$TERMUX_CONF_DIR/.termux.properties.XXXXXX")"
    awk -v begin="# >>> oppo-o00o-dev >>>" -v end="# <<< oppo-o00o-dev <<<" -v src="$PROPS_SRC" '
      $0 == begin {
        while ((getline line < src) > 0) print line
        close(src)
        in_block = 1
        next
      }
      $0 == end {
        in_block = 0
        next
      }
      !in_block { print }
    ' "$PROPS_DEST" > "$TMP_FILE"
    chmod 644 "$TMP_FILE"
    mv -f "$TMP_FILE" "$PROPS_DEST"
    TMP_FILE=""
  elif grep -Eq '^[[:space:]]*extra-keys[[:space:]]*=' "$PROPS_DEST" && [[ "$FORCE" -eq 0 ]]; then
    printf 'Custom extra-keys already set in %s (use --force to replace).\n' "$PROPS_DEST"
    return 0
  else
    backup="${PROPS_DEST}.bak.$(date +%Y%m%d%H%M%S)"
    cp "$PROPS_DEST" "$backup"
    printf 'Backed up previous termux.properties to %s.\n' "$backup"
    TMP_FILE="$(mktemp "$TERMUX_CONF_DIR/.termux.properties.XXXXXX")"
    awk '
      /^[[:space:]]*(extra-keys|bell-character|terminal-transcript-rows)[[:space:]]*=/ {
        print "# (replaced by oo) " $0
        next
      }
      { print }
    ' "$PROPS_DEST" > "$TMP_FILE"
    printf '\n' >> "$TMP_FILE"
    cat "$PROPS_SRC" >> "$TMP_FILE"
    chmod 644 "$TMP_FILE"
    mv -f "$TMP_FILE" "$PROPS_DEST"
    TMP_FILE=""
  fi

  if command -v termux-reload-settings >/dev/null 2>&1; then
    termux-reload-settings || true
  fi

  printf 'Installed pi/tmux Termux shortcuts to %s.\n' "$PROPS_DEST"
}

main "$@"
