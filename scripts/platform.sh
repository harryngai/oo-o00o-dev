# Shared host selection. Source from Bash, never accept a platform override.
if [[ -n "${TERMUX_VERSION:-}" || "${PREFIX:-}" == /data/data/com.termux/files/usr ]]; then
  if ! command -v pkg >/dev/null 2>&1; then
    printf 'Error: Termux pkg not found. Run oo on the Termux host, not inside Debian.\n' >&2
    exit 1
  fi
  OO_PLATFORM=termux
  PREFIX_DIR="${PREFIX:-/data/data/com.termux/files/usr}"
else
  case "$(uname -s)" in
    Linux)
      if [[ -n "${ANDROID_ROOT:-}" || -e /system/bin/getprop ]]; then
        printf 'Error: use Android Termux, not an Android system shell.\n' >&2
        exit 1
      fi
      OO_PLATFORM=linux ;;
    Darwin) OO_PLATFORM=macos ;;
    *) printf 'Error: oo supports Android Termux, Linux and macOS.\n' >&2; exit 1 ;;
  esac
  RUNTIME_DIR="$HOME/.local/share/oo/runtime"
  if [[ "$PATH" != "$RUNTIME_DIR/bin:$HOME/.local/bin:"* ]]; then
    export PATH="$RUNTIME_DIR/bin:$HOME/.local/bin:$PATH"
  fi
fi

PROJECTS_DIR="$HOME/projects"
AGENTS_SRC_DIR="${AGENTS_SRC_DIR:-$HOME/.local/share/oo/sources}"
STATE_DIR="${OO_STATE_DIR:-$HOME/.local/state/oo}"
export OO_PLATFORM
