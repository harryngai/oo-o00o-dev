# Node runtime shared by Debian provisioning and per-user native setup.
MIN_NODE_MAJOR=22
MIN_NODE_MINOR=19
PI_PACKAGE="@earendil-works/pi-coding-agent"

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

install_node_22() (
  set -euo pipefail
  local dest="$1" os="" arch="" tmp="" entry="" file=""
  local base="https://nodejs.org/dist/latest-v22.x"
  case "$(uname -s)" in
    Linux) os=linux ;;
    Darwin) os=darwin ;;
    *) printf 'Error: unsupported Node.js host.\n' >&2; exit 1 ;;
  esac
  case "$(uname -m)" in
    arm64|aarch64) arch=arm64 ;;
    amd64|x86_64) arch=x64 ;;
    *) printf 'Error: install Node.js >= 22.19.0 and npm for this CPU first.\n' >&2; exit 1 ;;
  esac

  tmp="$(mktemp -d)"
  trap 'rm -rf -- "$tmp"' EXIT
  curl -fsSL "$base/SHASUMS256.txt" -o "$tmp/SHASUMS256.txt"
  entry="$(awk -v target="$os-$arch" '$2 ~ ("^node-v22[.][0-9]+[.][0-9]+-" target "[.]tar[.]gz$") { print; exit }' "$tmp/SHASUMS256.txt")"
  if [[ -z "$entry" ]]; then
    printf 'Error: missing Node.js checksum for %s-%s.\n' "$os" "$arch" >&2
    exit 1
  fi
  file="$(awk '{print $2}' <<< "$entry")"
  printf 'Downloading %s...\n' "$file"
  curl -fsSL "$base/$file" -o "$tmp/$file"
  printf '%s\n' "$entry" > "$tmp/checksum.txt"
  (
    cd "$tmp"
    if command -v sha256sum >/dev/null 2>&1; then
      sha256sum -c checksum.txt
    else
      shasum -a 256 -c checksum.txt
    fi
  )
  mkdir -p "$dest"
  tar -xzf "$tmp/$file" -C "$dest" --strip-components=1 --no-same-owner
  hash -r
  if ! node_version_ok; then
    printf 'Error: installed Node.js does not satisfy >= 22.19.0.\n' >&2
    exit 1
  fi
)
