#!/usr/bin/env bash
# Installs JetBrainsMonoNL Nerd Font Mono (Regular) into ~/.termux/font.ttf
# to replace Oppo/ColorOS Termux's default monospace fallback font.

set -euo pipefail

FONT_LABEL="JetBrainsMonoNL Nerd Font Mono v3.5.1"
FONT_URL="https://github.com/ryanoasis/nerd-fonts/releases/download/v3.5.1/JetBrainsMono.tar.xz"
FONT_SHA256="04d5e8f903693f9dd13e16f867e994834e681eb3c72c0d337a770dcda09010cf"
FONT_ENTRY="JetBrainsMonoNLNerdFontMono-Regular.ttf"

TERMUX_CONF_DIR="$HOME/.termux"
FONT_DEST="$TERMUX_CONF_DIR/font.ttf"
STATE_DIR="$HOME/.local/state/oppo-o00o-dev"
FONT_STATE="$STATE_DIR/font"

FORCE=0
TMP_DIR=""

cleanup() {
  if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
    rm -rf -- "$TMP_DIR"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage: bash scripts/install-font.sh [--force]

Options:
  --force     Replace an existing ~/.termux/font.ttf (creates a timestamped backup)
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
    printf 'Error: install-font.sh must run inside Android Termux.\n' >&2
    exit 1
  fi
}

main() {
  local backup=""
  local archive=""
  local extracted=""

  parse_args "$@"
  check_termux

  if [[ -s "$FONT_DEST" && "$FORCE" -eq 0 ]]; then
    printf 'Termux font already present at %s (use --force to replace).\n' "$FONT_DEST"
    return 0
  fi

  if ! command -v curl >/dev/null 2>&1; then
    printf 'Error: curl is required to download the Termux font.\n' >&2
    exit 1
  fi
  if ! command -v sha256sum >/dev/null 2>&1; then
    printf 'Error: sha256sum is required to verify the font archive.\n' >&2
    exit 1
  fi
  if ! command -v tar >/dev/null 2>&1 || ! command -v xz >/dev/null 2>&1; then
    printf 'Error: tar and xz (xz-utils) are required to extract the font archive.\n' >&2
    exit 1
  fi

  TMP_DIR="$(mktemp -d)"
  archive="$TMP_DIR/JetBrainsMono.tar.xz"
  extracted="$TMP_DIR/$FONT_ENTRY"

  printf 'Downloading %s...\n' "$FONT_LABEL"
  curl -fsSL "$FONT_URL" -o "$archive"

  printf '%s  %s\n' "$FONT_SHA256" "$archive" > "$TMP_DIR/checksum.txt"
  sha256sum -c "$TMP_DIR/checksum.txt"

  tar -xJf "$archive" -C "$TMP_DIR" "$FONT_ENTRY"
  if [[ ! -s "$extracted" ]]; then
    printf 'Error: extracted font file %s is missing or empty.\n' "$FONT_ENTRY" >&2
    exit 1
  fi

  mkdir -p "$TERMUX_CONF_DIR" "$STATE_DIR"
  if [[ -f "$FONT_DEST" ]]; then
    backup="${FONT_DEST}.bak.$(date +%Y%m%d%H%M%S)"
    cp "$FONT_DEST" "$backup"
    printf 'Backed up previous font to %s.\n' "$backup"
  fi

  cp "$extracted" "$FONT_DEST.tmp.$$"
  chmod 644 "$FONT_DEST.tmp.$$"
  mv -f "$FONT_DEST.tmp.$$" "$FONT_DEST"
  printf '%s\n' "$FONT_LABEL" > "$FONT_STATE"

  if command -v termux-reload-settings >/dev/null 2>&1; then
    termux-reload-settings || true
  fi

  printf 'Installed %s to %s.\n' "$FONT_LABEL" "$FONT_DEST"
}

main "$@"
