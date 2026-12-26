#!/usr/bin/env bash
# The only Pi launch boundary for interactive sessions and unattended jobs.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$DIR/platform.sh"

# Best effort only. A missing power manager or denied inhibitor must never
# prevent execution or cause a second attempt at a paid job.
keep_awake() {
  if [[ "$OO_PLATFORM" == macos ]] && command -v caffeinate >/dev/null 2>&1; then
    caffeinate -i -w "$$" </dev/null >/dev/null 2>&1 &
  elif [[ "$OO_PLATFORM" == linux ]] && command -v systemd-inhibit >/dev/null 2>&1; then
    systemd-inhibit --what=idle:sleep --why='oo session' --mode=block \
      sh -c 'while kill -0 "$1" 2>/dev/null; do sleep 10; done' sh "$$" </dev/null >/dev/null 2>&1 &
  fi
}

mode="$1"
shift
case "$mode" in
  runner)
    keep_awake
    exec "$1" "$DIR/oo-jobs.py" runner ;;
  pi|job|debian) ;;
  *) printf 'Error: unknown runtime mode.\n' >&2; exit 2 ;;
esac

mkdir -p "$PROJECTS_DIR"
work_dir="$PROJECTS_DIR"
if [[ "$OO_PLATFORM" == termux ]]; then work_dir=/root/projects; fi
if [[ "$mode" == job ]]; then
  work_dir="$1"
  shift
elif [[ "$mode" == pi ]]; then
  keep_awake
fi

if [[ "$OO_PLATFORM" == termux ]]; then
  case "$mode" in
    pi) set -- -- bash -lc 'pi; exec bash -l' ;;
    job) set -- -- env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin pi "$@" ;;
  esac
  exec proot-distro login debian --shared-tmp --bind "$PROJECTS_DIR:/root/projects" --work-dir "$work_dir" "$@"
fi

cd "$work_dir"
case "$mode" in
  job) exec pi "$@" ;;
  pi)
    pi || printf 'Pi exited with status %s.\n' "$?" >&2
    exec "${SHELL:-/bin/bash}" -l ;;
  debian) printf 'Error: Debian is only available on Termux.\n' >&2; exit 2 ;;
esac
