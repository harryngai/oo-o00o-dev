#!/usr/bin/env bash
# Runs inside proot-distro Debian to install Node.js >= 22.19.0,
# core dev tools, and @earendil-works/pi-coding-agent.

set -euo pipefail

MIN_NODE_MAJOR=22
MIN_NODE_MINOR=19
PI_PACKAGE="@earendil-works/pi-coding-agent"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COLOR_SRC="$REPO_DIR/config/debian-color.sh"
COLOR_DEST="/etc/profile.d/oo-color.sh"
BASHRC="/root/.bashrc"
TMP_DIR=""

cleanup() {
  if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
    rm -rf -- "$TMP_DIR"
  fi
}
trap cleanup EXIT

node_version_ok() {
  local raw=""
  local major=""
  local minor=""

  if ! command -v node >/dev/null 2>&1; then
    return 1
  fi
  raw="$(node -v 2>/dev/null || true)"
  raw="${raw#v}"
  if [[ ! "$raw" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]]; then
    return 1
  fi
  major="${BASH_REMATCH[1]}"
  minor="${BASH_REMATCH[2]}"
  if (( major > MIN_NODE_MAJOR )); then
    return 0
  fi
  if (( major == MIN_NODE_MAJOR && minor >= MIN_NODE_MINOR )); then
    return 0
  fi
  return 1
}

install_node_22() {
  local arch=""
  local node_arch=""
  local tmp_dir=""
  local shasums_url="https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt"
  local checksum_line=""
  local tarball=""
  local tarball_url=""

  arch="$(uname -m)"
  case "$arch" in
    aarch64|arm64) node_arch="arm64" ;;
    x86_64|amd64) node_arch="x64" ;;
    *)
      printf 'Error: unsupported architecture for Node.js 22 binary install: %s\n' "$arch" >&2
      return 1
      ;;
  esac

  TMP_DIR="$(mktemp -d)"
  tmp_dir="$TMP_DIR"

  printf 'Downloading Node.js 22 checksums...\n'
  curl -fsSL "$shasums_url" -o "$tmp_dir/SHASUMS256.txt"

  # Parse from saved file to avoid SIGPIPE with grep -q under pipefail.
  checksum_line="$(awk -v suffix="-linux-${node_arch}.tar.xz" '
    $2 ~ /^node-v22\.[0-9]+\.[0-9]+/ && index($2, suffix) > 0 && length($2) == (index($2, suffix) + length(suffix) - 1) {
      print; exit
    }
  ' "$tmp_dir/SHASUMS256.txt")"

  if [[ -z "$checksum_line" ]]; then
    printf 'Error: could not find linux-%s Node.js 22 tarball in SHASUMS256.txt.\n' "$node_arch" >&2
    return 1
  fi

  tarball="$(awk '{print $2}' <<< "$checksum_line")"
  if [[ -z "$tarball" || "$tarball" == */* ]]; then
    printf 'Error: unexpected tarball filename: %s\n' "$tarball" >&2
    return 1
  fi

  tarball_url="https://nodejs.org/dist/latest-v22.x/${tarball}"
  printf 'Downloading %s...\n' "$tarball"
  curl -fsSL "$tarball_url" -o "$tmp_dir/$tarball"

  printf '%s\n' "$checksum_line" > "$tmp_dir/checksum.txt"
  (
    cd "$tmp_dir"
    sha256sum -c checksum.txt
  )

  printf 'Installing %s into /usr/local...\n' "$tarball"
  tar -xJf "$tmp_dir/$tarball" -C /usr/local --strip-components=1 --no-same-owner

  if ! node_version_ok; then
    printf 'Error: installed Node.js still does not meet >= %d.%d.0.\n' "$MIN_NODE_MAJOR" "$MIN_NODE_MINOR" >&2
    return 1
  fi
}

install_debian_color() {
  local tmp_rc=""
  # ONE-OFF cleanup for pre-0.6.0 oppo -> oo migration (remove in 0.6.1).
  rm -f -- /etc/profile.d/oppo-color.sh "${PI_CODING_AGENT_DIR:-/root/.pi/agent}/.oppo-agents-synced"
  if [[ -f "$BASHRC" ]] && grep -Fq "oppo-color.sh" "$BASHRC"; then
    tmp_rc="$(mktemp)"
    awk '
      $0 == "# oppo-o00o-dev" { next }
      index($0, "/etc/profile.d/oppo-color.sh") > 0 { skip_if = 1; next }
      skip_if && /^[[:space:]]*\.[[:space:]]+\/etc\/profile\.d\/oppo-color\.sh/ { next }
      skip_if && $0 == "fi" { skip_if = 0; next }
      { print }
    ' "$BASHRC" > "$tmp_rc"
    cp "$tmp_rc" "$BASHRC"
    rm -f -- "$tmp_rc"
  fi

  if [[ ! -f "$COLOR_SRC" ]]; then
    printf 'Warning: %s not found; skipping colorful bash prompt setup.\n' "$COLOR_SRC" >&2
    return 0
  fi
  mkdir -p /etc/profile.d
  cp "$COLOR_SRC" "$COLOR_DEST"
  chmod 644 "$COLOR_DEST"

  touch "$BASHRC"
  if ! grep -Fq "$COLOR_DEST" "$BASHRC"; then
    cat >> "$BASHRC" <<'EOF'

# oo
if [ -f /etc/profile.d/oo-color.sh ]; then
  . /etc/profile.d/oo-color.sh
fi
EOF
  fi
}

has_debian_base_cmds() {
  local cmd=""
  for cmd in curl git rg jq gcc python3 xz tmux ssh; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      return 1
    fi
  done
  return 0
}

main() {
  local current_node=""
  local pi_ver=""

  if [[ ! -f /etc/debian_version ]]; then
    printf 'Error: debian-setup.sh must run inside Debian (proot-distro login debian).\n' >&2
    exit 1
  fi

  printf '[Debian 1/4] Checking base packages...\n'
  if [[ "${FAST_DEBIAN:-0}" == "1" ]] && has_debian_base_cmds; then
    printf 'Base Debian packages already present; skipping apt-get.\n'
  else
    DEBIAN_FRONTEND=noninteractive apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      git \
      ripgrep \
      jq \
      build-essential \
      python3 \
      python3-venv \
      python3-pip \
      xz-utils \
      tmux \
      openssh-client
  fi

  printf '[Debian 2/4] Ensuring Node.js >= %d.%d.0...\n' "$MIN_NODE_MAJOR" "$MIN_NODE_MINOR"
  if node_version_ok; then
    current_node="$(node -v)"
    printf 'Node.js %s already satisfies requirement.\n' "$current_node"
  else
    install_node_22
    current_node="$(node -v)"
    printf 'Installed Node.js %s.\n' "$current_node"
  fi

  printf '[Debian 3/4] Installing %s...\n' "$PI_PACKAGE"
  if ! command -v pi >/dev/null 2>&1 || [[ "${UPDATE_PI:-0}" == "1" ]]; then
    npm install -g "$PI_PACKAGE"
  else
    printf 'pi is already installed (set UPDATE_PI=1 to upgrade).\n'
  fi

  printf '[Debian 4/4] Configuring colorful bash prompt...\n'
  install_debian_color

  if [[ -f /mnt/oo-agents/hihi/agents/AGENTS.md && -f "$REPO_DIR/scripts/sync-debian-agents.sh" ]]; then
    printf 'Syncing hihi AGENTS.md, skills, and references into Pi agent dir...\n'
    bash "$REPO_DIR/scripts/sync-debian-agents.sh" /mnt/oo-agents
  fi

  mkdir -p /root/projects

  if command -v pi >/dev/null 2>&1; then
    pi_ver="$(pi --version 2>/dev/null || echo 'unknown')"
    printf 'Debian setup complete. node=%s, pi=%s\n' "$current_node" "$pi_ver"
  else
    printf 'Error: pi command not found after npm install.\n' >&2
    exit 1
  fi
}

main "$@"
