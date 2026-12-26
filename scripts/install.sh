#!/usr/bin/env bash
# Public bootstrap script for oo-o00o-dev (contains no secrets).
# Usage on Android Termux, native Linux or macOS:
#   curl -fsSL https://oo.o00o.dev | bash
# Or download first and run directly:
#   curl -fsSL https://oo.o00o.dev/install.sh -o install.sh && bash install.sh

main() {
  set -euo pipefail

  local repo_url="https://github.com/harryngai/oo-o00o-dev.git"
  local repo_dir="${OO_DIR:-$HOME/oo-o00o-dev}"
  local prefix="${PREFIX:-/data/data/com.termux/files/usr}"
  local use_tty=0
  local status_out=""
  local c_reset=""
  local c_bold=""
  local c_cyan=""
  local c_yellow=""
  local c_red=""

  if [[ "${FORCE_COLOR:-0}" == "1" ]] || { [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; }; then
    c_reset=$'\033[0m'
    c_bold=$'\033[1m'
    c_cyan=$'\033[36m'
    c_yellow=$'\033[33m'
    c_red=$'\033[31m'
  fi

  # curl's User-Agent doesn't identify the OS. Detect it on the client.
  local platform=""
  if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == /data/data/com.termux/files/usr ]]; then
    platform=Termux
    if ! command -v pkg >/dev/null 2>&1; then
      printf '%sError:%s Termux pkg command not found under %s/bin.\n' "$c_red" "$c_reset" "$prefix" >&2
      return 1
    fi
  else
    case "$(uname -s)" in
      Linux)
        if [[ -n "${ANDROID_ROOT:-}" || -e /system/bin/getprop ]]; then
          printf 'Error: use Android Termux.\n' >&2
          return 1
        fi
        platform=Linux ;;
      Darwin) platform=macOS ;;
      *) printf 'Error: oo supports Android Termux, Linux and macOS.\n' >&2; return 1 ;;
    esac
  fi

  if [[ "$repo_dir" != /* || "$repo_dir" == "/" ]]; then
    printf '%sError:%s invalid OO_DIR value: %s\n' "$c_red" "$c_reset" "$repo_dir" >&2
    return 1
  fi

  printf '%s%s== oo-o00o-dev %s installer ==%s\n\n' "$c_bold" "$c_cyan" "$platform" "$c_reset"
  if [[ "$platform" == Termux ]]; then
    # Only Termux setup prompts for SSH and optional tools.
    if [[ ! -t 0 ]]; then
      if ! ( : </dev/tty ) 2>/dev/null; then
        printf 'Error: rerun inside an interactive Termux terminal.\n' >&2
        return 1
      fi
      use_tty=1
    fi
    printf '%s%s[1/3]%s Updating Termux packages and installing openssl, git...\n' "$c_bold" "$c_cyan" "$c_reset"
    DEBIAN_FRONTEND=noninteractive pkg update -y </dev/null
    # Termux is rolling-release: upgrade base libraries (e.g. openssl / libcrypto)
    # before installing new packages so binaries do not fail to link.
    DEBIAN_FRONTEND=noninteractive pkg upgrade -y \
      -o Dpkg::Options::=--force-confdef \
      -o Dpkg::Options::=--force-confold </dev/null
    DEBIAN_FRONTEND=noninteractive pkg install -y ca-certificates openssl git </dev/null

    if ! git --version >/dev/null 2>&1; then
      printf '%sError:%s git failed to run (likely a shared library mismatch).\n' "$c_red" "$c_reset" >&2
      git --version >&2 || true
      printf 'Try: %spkg update -y && pkg upgrade -y && pkg reinstall -y openssl git%s\n' "$c_cyan" "$c_reset" >&2
      return 1
    fi
  else
    printf '%s%s[1/3]%s Checking native Git...\n' "$c_bold" "$c_cyan" "$c_reset"
    if ! git --version >/dev/null 2>&1; then
      printf 'Error: install Git first (macOS: xcode-select --install).\n' >&2
      return 1
    fi
  fi

  printf '%s%s[2/3]%s Fetching %s into %s...\n' "$c_bold" "$c_cyan" "$c_reset" "$repo_url" "$repo_dir"
  if [[ -d "$repo_dir/.git" ]]; then
    case "$(git -C "$repo_dir" remote get-url origin)" in
      "$repo_url"|"${repo_url%.git}"|git@github.com:harryngai/oo-o00o-dev.git) ;;
      *) printf 'Error: unexpected origin in %s. Refusing to run setup.\n' "$repo_dir" >&2; return 1 ;;
    esac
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
    git clone "$repo_url" "$repo_dir"
  fi

  if [[ ! -f "$repo_dir/setup.sh" ]]; then
    printf '%sError:%s %s/setup.sh not found.\n' "$c_red" "$c_reset" "$repo_dir" >&2
    return 1
  fi

  printf '%s%s[3/3]%s Running setup.sh...\n' "$c_bold" "$c_cyan" "$c_reset"
  if [[ "$use_tty" -eq 1 ]]; then
    bash "$repo_dir/setup.sh" "$@" </dev/tty
  else
    bash "$repo_dir/setup.sh" "$@"
  fi
}

main "$@"
