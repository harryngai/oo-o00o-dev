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

  # Ensure we are running inside Android Termux (curl UA does not identify Termux).
  if [[ -z "${TERMUX_VERSION:-}" && "${PREFIX:-}" != "/data/data/com.termux/files/usr" ]]; then
    printf 'Error: this installer is only for Android Termux.\n' >&2
    printf 'Install Termux from F-Droid or GitHub Releases, then run this command inside Termux.\n' >&2
    return 1
  fi

  if ! command -v pkg >/dev/null 2>&1; then
    printf 'Error: Termux pkg command not found (expected under %s/bin).\n' "$prefix" >&2
    return 1
  fi

  if [[ -z "$repo_dir" || "$repo_dir" == "/" ]]; then
    printf 'Error: invalid OPPO_DIR value: %s\n' "$repo_dir" >&2
    return 1
  fi

  # When executed via "curl ... | bash", stdin is the script pipe.
  # Reconnect interactive prompts to /dev/tty when available.
  if [[ -t 0 ]]; then
    use_tty=0
  elif [[ -r /dev/tty && -w /dev/tty ]]; then
    use_tty=1
  else
    printf 'Error: no interactive terminal available.\n' >&2
    printf 'Run this instead:\n' >&2
    printf '  curl -fsSL https://oppo.o00o.dev/install.sh -o install.sh && bash install.sh\n' >&2
    return 1
  fi

  printf '[1/4] Updating Termux packages and installing openssl, git, gh...\n'
  DEBIAN_FRONTEND=noninteractive pkg update -y </dev/null
  # Termux is rolling-release: upgrade base libraries (e.g. openssl / libcrypto)
  # before installing new packages so binaries do not fail to link.
  DEBIAN_FRONTEND=noninteractive pkg upgrade -y \
    -o Dpkg::Options::=--force-confdef \
    -o Dpkg::Options::=--force-confold </dev/null
  DEBIAN_FRONTEND=noninteractive pkg install -y ca-certificates openssl git gh </dev/null

  if ! git --version >/dev/null 2>&1; then
    printf 'Error: git failed to run (likely a shared library mismatch).\n' >&2
    git --version >&2 || true
    printf 'Try: pkg update -y && pkg upgrade -y && pkg reinstall -y openssl git\n' >&2
    return 1
  fi

  printf '[2/4] Checking GitHub CLI authentication...\n'
  if ! gh auth status --hostname github.com >/dev/null 2>&1; then
    printf 'Sign in to GitHub using the one-time code shown below.\n'
    if [[ "$use_tty" -eq 1 ]]; then
      gh auth login --hostname github.com --git-protocol https --web </dev/tty
    else
      gh auth login --hostname github.com --git-protocol https --web
    fi
    if ! gh auth status --hostname github.com >/dev/null 2>&1; then
      printf 'Error: GitHub authentication did not complete.\n' >&2
      return 1
    fi
  fi

  if ! gh auth setup-git --hostname github.com >/dev/null 2>&1; then
    printf 'Warning: could not configure git credential helper via gh auth setup-git.\n' >&2
  fi

  printf '[3/4] Fetching private repository %s into %s...\n' "$repo_slug" "$repo_dir"
  if [[ -d "$repo_dir/.git" ]]; then
    status_out="$(git -C "$repo_dir" status --porcelain)"
    if [[ -z "$status_out" ]]; then
      if ! git -C "$repo_dir" pull --ff-only; then
        printf 'Warning: git pull --ff-only failed; continuing with existing local checkout.\n' >&2
      fi
    else
      printf 'Warning: local changes detected in %s; skipping git pull.\n' "$repo_dir" >&2
    fi
  elif [[ -e "$repo_dir" ]]; then
    printf 'Error: %s already exists and is not a git repository.\n' "$repo_dir" >&2
    return 1
  else
    gh repo clone "$repo_slug" "$repo_dir"
  fi

  if [[ ! -f "$repo_dir/setup.sh" ]]; then
    printf 'Error: %s/setup.sh not found.\n' "$repo_dir" >&2
    return 1
  fi

  printf '[4/4] Running setup.sh...\n'
  if [[ "$use_tty" -eq 1 ]]; then
    bash "$repo_dir/setup.sh" "$@" </dev/tty
  else
    bash "$repo_dir/setup.sh" "$@"
  fi
}

main "$@"
