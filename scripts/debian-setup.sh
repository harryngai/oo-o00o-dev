#!/usr/bin/env bash
# Runs inside proot-distro Debian to install Node.js >= 22.19.0,
# core dev tools, and @earendil-works/pi-coding-agent.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COLOR_SRC="$REPO_DIR/config/debian-color.sh"
COLOR_DEST="/etc/profile.d/oo-color.sh"
BASHRC="/root/.bashrc"
source "$REPO_DIR/scripts/node.sh"

maybe_install_cf_tools() {
  local pkgs=()

  if [[ "${INSTALL_CF:-0}" != "1" ]]; then
    return 0
  fi

  if ! command -v wrangler >/dev/null 2>&1; then
    pkgs+=(wrangler)
  fi
  if ! command -v cf >/dev/null 2>&1; then
    pkgs+=(cf)
  fi
  if [[ "${#pkgs[@]}" -eq 0 ]]; then
    printf 'Cloudflare CLI (cf) and wrangler already installed.\n'
    return 0
  fi

  printf 'Installing %s globally...\n' "${pkgs[*]}"
  if ! npm install -g "${pkgs[@]}"; then
    printf 'Warning: failed to install %s; continuing setup.\n' "${pkgs[*]}" >&2
  fi
}

install_debian_color() {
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
    install_node_22 /usr/local
    hash -r
    current_node="$(node -v)"
    printf 'Installed Node.js %s.\n' "$current_node"
  fi

  printf '[Debian 3/4] Installing %s...\n' "$PI_PACKAGE"
  if ! command -v pi >/dev/null 2>&1 || [[ "${UPDATE_PI:-0}" == "1" ]]; then
    npm install -g "$PI_PACKAGE"
  else
    printf 'pi is already installed (set UPDATE_PI=1 to upgrade).\n'
  fi

  maybe_install_cf_tools

  printf '[Debian 4/4] Configuring colorful bash prompt...\n'
  install_debian_color

  if [[ -f /mnt/oo-agents/.sync-meta ]]; then
    printf 'Syncing hihi AGENTS.md, skills, and references into Pi agent dir...\n'
    python3 "$REPO_DIR/scripts/sync-agents.py" /mnt/oo-agents termux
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
