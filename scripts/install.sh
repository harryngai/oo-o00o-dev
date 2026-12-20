#!/usr/bin/env bash
# Public bootstrap script for oppo-o00o-dev (contains no secrets).
# Usage on Android Termux:
#   curl -fsSL https://oppo.o00o.dev | bash
# Or download first and run directly:
#   curl -fsSL https://oppo.o00o.dev/install.sh -o install.sh && bash install.sh

main() {
  set -euo pipefail

  local repo_slug="harryngai/oppo-o00o-dev"
  local repo_dir="${OPPO_DIR:-$HOME/oppo-o00o-dev}"
  local prefix="${PREFIX:-/data/data/com.termux/files/usr}"
  local use_tty=0
  local status_out=""
  local c_reset=""
  local c_bold=""
  local c_cyan=""
  local c_green=""
  local c_yellow=""
  local c_red=""

  if [[ "${FORCE_COLOR:-0}" == "1" ]] || { [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; }; then
    c_reset=$'\033[0m'
    c_bold=$'\033[1m'
    c_cyan=$'\033[36m'
    c_green=$'\033[32m'
    c_yellow=$'\033[33m'
    c_red=$'\033[31m'
  fi

  # Ensure we are running inside Android Termux (curl UA does not identify Termux).
  if [[ -z "${TERMUX_VERSION:-}" && "${PREFIX:-}" != "/data/data/com.termux/files/usr" ]]; then
    printf '%sError:%s this installer is only for Android Termux.\n' "$c_red" "$c_reset" >&2
    printf 'Install Termux from F-Droid or GitHub Releases, then run this command inside Termux.\n' >&2
    return 1
  fi

  if ! command -v pkg >/dev/null 2>&1; then
    printf '%sError:%s Termux pkg command not found (expected under %s/bin).\n' "$c_red" "$c_reset" "$prefix" >&2
    return 1
  fi

  if [[ -z "$repo_dir" || "$repo_dir" == "/" ]]; then
    printf '%sError:%s invalid OPPO_DIR value: %s\n' "$c_red" "$c_reset" "$repo_dir" >&2
    return 1
  fi

  # When executed via "curl ... | bash", stdin is the script pipe.
  # Reconnect interactive prompts to /dev/tty when available.
  if [[ -t 0 ]]; then
    use_tty=0
  elif [[ -r /dev/tty && -w /dev/tty ]]; then
    use_tty=1
  else
    printf '%sError:%s no interactive terminal available.\n' "$c_red" "$c_reset" >&2
    printf 'Run this instead:\n' >&2
    printf '  %scurl -fsSL https://oppo.o00o.dev/install.sh -o install.sh && bash install.sh%s\n' "$c_cyan" "$c_reset" >&2
    return 1
  fi

  printf '%s%s== oppo-o00o-dev Termux installer ==%s\n\n' "$c_bold" "$c_cyan" "$c_reset"

  printf '%s%s[1/4]%s Updating Termux packages and installing openssl, git, gh...\n' "$c_bold" "$c_cyan" "$c_reset"
  DEBIAN_FRONTEND=noninteractive pkg update -y </dev/null
  # Termux is rolling-release: upgrade base libraries (e.g. openssl / libcrypto)
  # before installing new packages so binaries do not fail to link.
  DEBIAN_FRONTEND=noninteractive pkg upgrade -y \
    -o Dpkg::Options::=--force-confdef \
    -o Dpkg::Options::=--force-confold </dev/null
  DEBIAN_FRONTEND=noninteractive pkg install -y ca-certificates openssl git gh </dev/null

  if ! git --version >/dev/null 2>&1; then
    printf '%sError:%s git failed to run (likely a shared library mismatch).\n' "$c_red" "$c_reset" >&2
    git --version >&2 || true
    printf 'Try: %spkg update -y && pkg upgrade -y && pkg reinstall -y openssl git%s\n' "$c_cyan" "$c_reset" >&2
    return 1
  fi

  printf '%s%s[2/4]%s Checking GitHub CLI authentication...\n' "$c_bold" "$c_cyan" "$c_reset"
  if ! gh auth status --hostname github.com >/dev/null 2>&1; then
    printf 'Sign in to GitHub using the one-time code shown below.\n'
    if [[ "$use_tty" -eq 1 ]]; then
      gh auth login --hostname github.com --git-protocol https --web </dev/tty
    else
      gh auth login --hostname github.com --git-protocol https --web
    fi
    if ! gh auth status --hostname github.com >/dev/null 2>&1; then
      printf '%sError:%s GitHub authentication did not complete.\n' "$c_red" "$c_reset" >&2
      return 1
    fi
  else
    printf '%sGitHub CLI already authenticated.%s\n' "$c_green" "$c_reset"
  fi

  if ! gh auth setup-git --hostname github.com >/dev/null 2>&1; then
    printf '%sWarning:%s could not configure git credential helper via gh auth setup-git.\n' "$c_yellow" "$c_reset" >&2
  fi

  printf '%s%s[3/4]%s Fetching private repository %s into %s...\n' "$c_bold" "$c_cyan" "$c_reset" "$repo_slug" "$repo_dir"
  if [[ -d "$repo_dir/.git" ]]; then
    status_out="$(git -C "$repo_dir" status --porcelain)"
    if [[ -z "$status_out" ]]; then
      if ! git -C "$repo_dir" pull --ff-only; then
        printf '%sWarning:%s git pull --ff-only failed; continuing with existing local checkout.\n' "$c_yellow" "$c_reset" >&2
      fi
    else
      printf '%sWarning:%s local changes detected in %s; skipping git pull.\n' "$c_yellow" "$c_reset" "$repo_dir" >&2
    fi
  elif [[ -e "$repo_dir" ]]; then
    printf '%sError:%s %s already exists and is not a git repository.\n' "$c_red" "$c_reset" "$repo_dir" >&2
    return 1
  else
    gh repo clone "$repo_slug" "$repo_dir"
  fi

  if [[ ! -f "$repo_dir/setup.sh" ]]; then
    printf '%sError:%s %s/setup.sh not found.\n' "$c_red" "$c_reset" "$repo_dir" >&2
    return 1
  fi

  printf '%s%s[4/4]%s Running setup.sh...\n' "$c_bold" "$c_cyan" "$c_reset"
  if [[ "$use_tty" -eq 1 ]]; then
    bash "$repo_dir/setup.sh" "$@" </dev/tty
  else
    bash "$repo_dir/setup.sh" "$@"
  fi
}

main "$@"
