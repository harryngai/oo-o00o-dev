#!/usr/bin/env bash
# Main Termux setup script for oo (Android Termux remote pi host).

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX_DIR="${PREFIX:-/data/data/com.termux/files/usr}"
BIN_DIR="$PREFIX_DIR/bin"
SHARE_DIR="$PREFIX_DIR/share/oo"
SSH_DIR="$HOME/.ssh"
SSH_CONFIG="$PREFIX_DIR/etc/ssh/sshd_config"
AUTHORIZED_KEYS="$SSH_DIR/authorized_keys"
PROJECTS_DIR="$HOME/projects"
AGENTS_SRC_DIR="${AGENTS_SRC_DIR:-$HOME/.local/share/oo/sources}"
TMUX_CONF_SRC="$REPO_DIR/config/tmux.conf"
TMUX_CONF_DEST="$HOME/.config/oo/tmux.conf"
DEBIAN_ROOTFS_V5="$PREFIX_DIR/var/lib/proot-distro/containers/debian/rootfs"
DEBIAN_ROOTFS_LEGACY="$PREFIX_DIR/var/lib/proot-distro/installed-rootfs/debian"

SKIP_UPGRADE=0
SKIP_PKG=0
SKIP_SSH=0
FAST_DEBIAN=0
WITH_MOSH=0
UPDATE_PI=0
SKIP_FONT=0
FORCE_FONT=0
SKIP_KEYS=0
FORCE_KEYS=0
SKIP_AGENTS=0
INSTALL_CF=0

C_RESET=""
C_BOLD=""
C_CYAN=""
C_GREEN=""
C_YELLOW=""

init_colors() {
  if [[ "${FORCE_COLOR:-0}" == "1" ]] || { [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; }; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_CYAN=$'\033[36m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
  fi
}

usage() {
  cat <<'EOF'
Usage: bash setup.sh [options]

Options:
  --skip-upgrade   Skip "pkg upgrade -y"
  --skip-pkg       Skip Termux pkg install when core commands are already present
  --skip-ssh       Skip interactive SSH key and password-auth prompts
  --fast-debian    Skip Debian apt steps when base tools are already present
  --with-mosh      Also install mosh in Termux
  --update-pi      Upgrade @earendil-works/pi-coding-agent even if already installed
  --skip-font      Skip installing the Termux font (~/.termux/font.ttf)
  --force-font     Replace an existing ~/.termux/font.ttf (creates a backup)
  --skip-keys      Skip installing pi/tmux Termux shortcut keys
  --force-keys     Replace an existing unmanaged extra-keys setting (creates a backup)
  --skip-agents    Skip syncing hihi AGENTS.md, skills, and references into Pi
  -h, --help       Show this help message
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --skip-upgrade) SKIP_UPGRADE=1 ;;
      --skip-pkg) SKIP_PKG=1 ;;
      --skip-ssh) SKIP_SSH=1 ;;
      --fast-debian) FAST_DEBIAN=1 ;;
      --with-mosh) WITH_MOSH=1 ;;
      --update-pi) UPDATE_PI=1 ;;
      --skip-font) SKIP_FONT=1 ;;
      --force-font) FORCE_FONT=1 ;;
      --skip-keys) SKIP_KEYS=1 ;;
      --force-keys) FORCE_KEYS=1 ;;
      --skip-agents) SKIP_AGENTS=1 ;;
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
    printf 'Error: setup.sh must run inside Android Termux.\n' >&2
    exit 1
  fi
  if ! command -v pkg >/dev/null 2>&1; then
    printf 'Error: Termux pkg command not found.\n' >&2
    exit 1
  fi
}

is_lan_ipv4() {
  local ip="$1"
  local o1="" o2="" o3="" o4=""
  if [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
    o1="${BASH_REMATCH[1]}"
    o2="${BASH_REMATCH[2]}"
    o3="${BASH_REMATCH[3]}"
    o4="${BASH_REMATCH[4]}"
    if (( 10#$o1 <= 255 && 10#$o2 <= 255 && 10#$o3 <= 255 && 10#$o4 <= 255 )); then
      case "$ip" in
        0.*|127.*) return 1 ;;
      esac
      return 0
    fi
  fi
  return 1
}

get_lan_ip() {
  local out=""
  local ip_addr=""

  if command -v termux-wifi-connectioninfo >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
    if command -v timeout >/dev/null 2>&1; then
      out="$(timeout 2 termux-wifi-connectioninfo 2>/dev/null || true)"
    else
      out="$(termux-wifi-connectioninfo 2>/dev/null || true)"
    fi
    if [[ -n "$out" ]]; then
      ip_addr="$(jq -r '.ip // empty' <<< "$out" 2>/dev/null | tr -d '[:space:]' || true)"
      if is_lan_ipv4 "$ip_addr"; then
        printf '%s\n' "$ip_addr"
        return 0
      fi
    fi
  fi

  if command -v ip >/dev/null 2>&1; then
    out="$(ip -4 addr show wlan0 2>/dev/null || true)"
    if [[ -n "$out" ]]; then
      ip_addr="$(awk '/inet / {print $2}' <<< "$out" | head -n 1)"
      ip_addr="${ip_addr%%/*}"
      if is_lan_ipv4 "$ip_addr"; then
        printf '%s\n' "$ip_addr"
        return 0
      fi
    fi
  fi

  if command -v ifconfig >/dev/null 2>&1; then
    out="$(ifconfig wlan0 2>/dev/null || true)"
    if [[ -n "$out" ]]; then
      ip_addr="$(awk '/inet / {print $2}' <<< "$out" | head -n 1)"
      ip_addr="${ip_addr#addr:}"
      if is_lan_ipv4 "$ip_addr"; then
        printf '%s\n' "$ip_addr"
        return 0
      fi
    fi
  fi

  if command -v python3 >/dev/null 2>&1; then
    ip_addr="$(python3 -c '
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(1)
try:
    s.connect(("1.1.1.1", 80))
    print(s.getsockname()[0])
finally:
    s.close()
' 2>/dev/null | tr -d '[:space:]' || true)"
    if is_lan_ipv4 "$ip_addr"; then
      printf '%s\n' "$ip_addr"
      return 0
    fi
  fi

  if command -v getprop >/dev/null 2>&1; then
    ip_addr="$(getprop dhcp.wlan0.ipaddress 2>/dev/null | tr -d '[:space:]' || true)"
    if is_lan_ipv4 "$ip_addr"; then
      printf '%s\n' "$ip_addr"
      return 0
    fi
  fi

  return 1
}

has_authorized_key() {
  local line=""
  if [[ ! -s "$AUTHORIZED_KEYS" ]]; then
    return 1
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    case "$line" in
      ssh-ed25519\ *|ssh-rsa\ *|ecdsa-sha2-nistp*\ *|sk-ssh-ed25519@*\ *|sk-ecdsa-sha2-nistp256@*\ *)
        return 0
        ;;
    esac
  done < "$AUTHORIZED_KEYS"
  return 1
}

validate_ssh_pubkey() {
  local key="$1"
  if [[ -z "$key" ]]; then
    return 1
  fi
  if [[ "$key" == *$'\n'* || "$key" == *$'\r'* ]]; then
    return 1
  fi
  case "$key" in
    ssh-ed25519\ *|ssh-rsa\ *|ecdsa-sha2-nistp*\ *|sk-ssh-ed25519@*\ *|sk-ecdsa-sha2-nistp256@*\ *)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

configure_ssh() {
  local reply=""
  local pubkey=""
  local backup=""
  local tmp_cfg=""
  local cfg_has_pw_off=0

  mkdir -p "$SSH_DIR"
  chmod 700 "$SSH_DIR"
  touch "$AUTHORIZED_KEYS"
  chmod 600 "$AUTHORIZED_KEYS"

  if [[ ! -f "$PREFIX_DIR/etc/ssh/ssh_host_ed25519_key" ]]; then
    ssh-keygen -A
  fi

  if ! has_authorized_key && [[ -t 0 ]]; then
    printf '\nNo SSH public key found in %s.\n' "$AUTHORIZED_KEYS"
    printf 'Paste an SSH public key now (single line, auto-skip in 10s): '
    if ! read -r -t 10 pubkey; then
      printf '\n'
      pubkey=""
    fi
    pubkey="${pubkey%$'\r'}"
    if [[ -n "$pubkey" ]]; then
      if validate_ssh_pubkey "$pubkey"; then
        printf '%s\n' "$pubkey" >> "$AUTHORIZED_KEYS"
        printf 'Added public key to %s.\n' "$AUTHORIZED_KEYS"
      else
        printf 'Warning: input did not look like a valid SSH public key; skipped.\n' >&2
      fi
    fi
  fi

  # Offer disabling password auth only when at least one public key is present.
  if has_authorized_key && [[ -f "$SSH_CONFIG" ]]; then
    if grep -Eq '^[[:space:]]*PasswordAuthentication[[:space:]]+no([[:space:]]|$)' "$SSH_CONFIG"; then
      cfg_has_pw_off=1
    fi
    if [[ "$cfg_has_pw_off" -eq 0 && -t 0 ]]; then
      printf 'Disable SSH password authentication and allow keys only? [y/N] (auto-skip in 10s): '
      if ! read -r -t 10 reply; then
        printf '\n'
        reply=""
      fi
      reply="${reply%$'\r'}"
      if [[ "$reply" =~ ^[Yy] ]]; then
        backup="${SSH_CONFIG}.bak.$(date +%Y%m%d%H%M%S)"
        cp "$SSH_CONFIG" "$backup"
        tmp_cfg="$(mktemp)"
        awk '
          /^[[:space:]]*#?[[:space:]]*PasswordAuthentication[[:space:]]+/ { next }
          { print }
          END {
            print ""
            print "# Managed by oo"
            print "PasswordAuthentication no"
          }
        ' "$SSH_CONFIG" > "$tmp_cfg"
        cp "$tmp_cfg" "$SSH_CONFIG"
        rm -f "$tmp_cfg"
        if ! sshd -t -f "$SSH_CONFIG"; then
          printf 'Error: sshd config check failed; restoring backup %s.\n' "$backup" >&2
          cp "$backup" "$SSH_CONFIG"
          return 1
        fi
        printf 'Password authentication disabled (backup saved to %s).\n' "$backup"
      fi
    fi
  fi
}

install_tmux_config() {
  local source_line="source-file -q \"$TMUX_CONF_DEST\""
  if [[ ! -f "$TMUX_CONF_SRC" ]]; then
    return 0
  fi
  mkdir -p "$(dirname "$TMUX_CONF_DEST")"
  cp "$TMUX_CONF_SRC" "$TMUX_CONF_DEST"
  if [[ ! -f "$HOME/.tmux.conf" ]]; then
    printf '%s\n' "$source_line" > "$HOME/.tmux.conf"
  elif ! grep -Fq "$TMUX_CONF_DEST" "$HOME/.tmux.conf"; then
    printf '\n# oo\n%s\n' "$source_line" >> "$HOME/.tmux.conf"
  fi
}

is_debian_installed() {
  local listed=""
  local name=""

  if [[ -d "$DEBIAN_ROOTFS_V5" || -d "$DEBIAN_ROOTFS_LEGACY" ]]; then
    return 0
  fi

  if command -v proot-distro >/dev/null 2>&1; then
    listed="$(proot-distro list --quiet 2>/dev/null || true)"
    while IFS= read -r name; do
      name="${name%$'\r'}"
      if [[ "$name" == "debian" ]]; then
        return 0
      fi
    done <<< "$listed"
  fi

  return 1
}

has_termux_base_cmds() {
  local cmd=""
  for cmd in curl git gh jq sshd proot-distro tmux xz openssl python3 termux-battery-status; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      return 1
    fi
  done
  if [[ "$WITH_MOSH" -eq 1 ]] && ! command -v mosh-server >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

install_helpers() {
  local sub=""
  local tmp_bin=""
  mkdir -p "$BIN_DIR" "$SHARE_DIR" "$PROJECTS_DIR"

  if [[ ! -f "$REPO_DIR/bin/oo" ]]; then
    printf 'Error: %s/bin/oo not found.\n' "$REPO_DIR" >&2
    return 1
  fi
  # Replace atomically so "oo update" can safely overwrite the running script path.
  tmp_bin="$(mktemp "$BIN_DIR/.oo.tmp.XXXXXX")"
  cp "$REPO_DIR/bin/oo" "$tmp_bin"
  chmod 755 "$tmp_bin"
  mv -f "$tmp_bin" "$BIN_DIR/oo"

  if [[ -f "$REPO_DIR/VERSION" ]]; then
    cp "$REPO_DIR/VERSION" "$SHARE_DIR/VERSION"
    chmod 644 "$SHARE_DIR/VERSION"
  fi
  printf '%s\n' "$REPO_DIR" > "$SHARE_DIR/repo-dir"
  chmod 644 "$SHARE_DIR/repo-dir"

  # Thin compatibility wrappers delegating to the single "oo" CLI.
  for sub in debian pi start stop; do
    cat > "$BIN_DIR/oo-${sub}" <<EOF
#!/usr/bin/env bash
exec "${BIN_DIR}/oo" ${sub} "\$@"
EOF
    chmod 755 "$BIN_DIR/oo-${sub}"
  done
}

prompt_cf_tools() {
  local missing=()
  local reply=""

  if [[ "$FAST_DEBIAN" -eq 1 || ! -t 0 ]]; then
    return 0
  fi

  # Fast check on Termux host side (zero proot startup) when Debian v5 layout exists.
  if [[ -d "$DEBIAN_ROOTFS_V5" ]]; then
    if [[ ! -e "$DEBIAN_ROOTFS_V5/usr/local/bin/wrangler" ]]; then
      missing+=(wrangler)
    fi
    if [[ ! -e "$DEBIAN_ROOTFS_V5/usr/local/bin/cf" ]]; then
      missing+=(cf)
    fi
    if [[ "${#missing[@]}" -eq 0 ]]; then
      return 0
    fi
  else
    missing=(wrangler cf)
  fi

  printf 'Install Cloudflare tools (%s)? [y/N] (auto-skip in 10s): ' "${missing[*]}"
  if ! read -r -t 10 reply; then
    printf '\n'
    reply=""
  fi
  reply="${reply%$'\r'}"
  if [[ "$reply" =~ ^[Yy] ]]; then
    INSTALL_CF=1
    printf 'Will install %s during Debian setup.\n' "${missing[*]}"
  else
    printf 'Skipped %s.\n' "${missing[*]}"
  fi
}

main() {
  local packages=()
  local font_args=()
  local keys_args=()
  local proot_args=()
  local user_name=""
  local lan_ip=""

  init_colors
  parse_args "$@"
  check_termux
  prompt_cf_tools

  printf '%s%s[1/6]%s Checking Termux packages...\n' "$C_BOLD" "$C_CYAN" "$C_RESET"
  if [[ "$SKIP_PKG" -eq 1 && "$SKIP_UPGRADE" -eq 1 ]] && has_termux_base_cmds; then
    printf '%sCore Termux packages already present; skipping pkg update/install.%s\n' "$C_GREEN" "$C_RESET"
  else
    DEBIAN_FRONTEND=noninteractive pkg update -y
    if [[ "$SKIP_UPGRADE" -eq 0 ]]; then
      DEBIAN_FRONTEND=noninteractive pkg upgrade -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
    fi

    packages=(ca-certificates openssl curl git gh jq openssh proot-distro tmux xz-utils python termux-api)
    if [[ "$WITH_MOSH" -eq 1 ]]; then
      packages+=(mosh)
    fi
    DEBIAN_FRONTEND=noninteractive pkg install -y "${packages[@]}"
  fi

  printf '%s%s[2/6]%s Configuring OpenSSH (port 8022)...\n' "$C_BOLD" "$C_CYAN" "$C_RESET"
  if [[ "$SKIP_SSH" -eq 1 ]]; then
    printf 'Skipped interactive SSH prompts (--skip-ssh); keeping existing keys and config.\n'
  else
    configure_ssh
  fi

  printf '%s%s[3/6]%s Installing Termux font and pi/tmux shortcut keys...\n' "$C_BOLD" "$C_CYAN" "$C_RESET"
  if [[ "$SKIP_FONT" -eq 1 ]]; then
    printf 'Skipped Termux font install (--skip-font).\n'
  else
    if [[ "$FORCE_FONT" -eq 1 ]]; then
      font_args+=(--force)
    fi
    if ! bash "$REPO_DIR/scripts/install-font.sh" "${font_args[@]:+"${font_args[@]}"}"; then
      printf '%sWarning:%s Termux font install failed; run "oo font" later to retry.\n' "$C_YELLOW" "$C_RESET" >&2
    fi
  fi
  if [[ "$SKIP_KEYS" -eq 1 ]]; then
    printf 'Skipped Termux shortcut keys install (--skip-keys).\n'
  else
    if [[ "$FORCE_KEYS" -eq 1 ]]; then
      keys_args+=(--force)
    fi
    if ! bash "$REPO_DIR/scripts/install-keys.sh" "${keys_args[@]:+"${keys_args[@]}"}"; then
      printf '%sWarning:%s Termux shortcut keys install failed; run "oo keys" later to retry.\n' "$C_YELLOW" "$C_RESET" >&2
    fi
  fi

  printf '%s%s[4/6]%s Installing tmux config and helper commands...\n' "$C_BOLD" "$C_CYAN" "$C_RESET"
  install_tmux_config
  install_helpers

  printf '%s%s[5/6]%s Setting up proot-distro Debian, pi, and hihi agents...\n' "$C_BOLD" "$C_CYAN" "$C_RESET"
  if [[ "$SKIP_AGENTS" -eq 1 ]]; then
    printf 'Skipped hihi AGENTS.md/skills sync (--skip-agents).\n'
  else
    if ! bash "$REPO_DIR/scripts/install-agents.sh" --no-sync-debian; then
      printf '%sWarning:%s could not fetch hihi agent repos; run "oo agents" later to retry.\n' "$C_YELLOW" "$C_RESET" >&2
    fi
  fi

  if ! is_debian_installed; then
    proot-distro install debian
  else
    printf '%sDebian container already installed.%s\n' "$C_GREEN" "$C_RESET"
  fi

  proot_args=(
    --shared-tmp
    --bind "$REPO_DIR:/mnt/oo"
    --bind "$PROJECTS_DIR:/root/projects"
  )
  if [[ "$SKIP_AGENTS" -eq 0 && -f "$AGENTS_SRC_DIR/hihi/agents/AGENTS.md" ]]; then
    proot_args+=(--bind "$AGENTS_SRC_DIR:/mnt/oo-agents")
  fi

  proot-distro login debian \
    "${proot_args[@]}" \
    -- env UPDATE_PI="$UPDATE_PI" FAST_DEBIAN="$FAST_DEBIAN" INSTALL_CF="$INSTALL_CF" bash /mnt/oo/scripts/debian-setup.sh

  printf '%s%s[6/6]%s Starting sshd and wake lock...\n' "$C_BOLD" "$C_CYAN" "$C_RESET"
  "$BIN_DIR/oo" start

  user_name="$(id -un 2>/dev/null || printf '%s' "${USER:-uid-$(id -u)}")"
  lan_ip="$(get_lan_ip || true)"
  if [[ -z "$lan_ip" ]]; then
    lan_ip="<phone-wifi-ip>"
  fi

  cat <<EOF

${C_BOLD}${C_GREEN}=== Setup complete (oo v$("$BIN_DIR/oo" version | awk '{print $2}')) ===${C_RESET}
Check status:    ${C_CYAN}oo${C_RESET}              (or: oo status --fast)
Check version:   ${C_CYAN}oo version${C_RESET}      (or: oo -v)
SSH (LAN):       ${C_CYAN}ssh -p 8022 ${user_name}@${lan_ip}${C_RESET}
Enter Debian:    ${C_CYAN}oo debian${C_RESET}       (alias: oo-debian)
Start/attach pi: ${C_CYAN}oo pi${C_RESET}           (alias: oo-pi)
Start services:  ${C_CYAN}oo start${C_RESET}        (alias: oo-start)
Stop services:   ${C_CYAN}oo stop${C_RESET}         (alias: oo-stop)
Termux font:     ${C_CYAN}oo font${C_RESET}         (add --force to replace)
Extra keys:      ${C_CYAN}oo keys${C_RESET}         (add --force to replace)
Agents sync:     ${C_CYAN}oo agents${C_RESET}       (AGENTS.md, skills, references)
Scheduled jobs:  ${C_CYAN}oo jobs --help${C_RESET}  (cron & --in/--at one-off)
Keep-alive:      ${C_CYAN}oo doctor${C_RESET}       (step-by-step Android guide)
Fast update:     ${C_CYAN}oo update${C_RESET}       (add --full or --update-pi)
Projects folder: ${PROJECTS_DIR} (mounted at /root/projects in Debian)
EOF

  if ! has_authorized_key; then
    cat <<EOF

Next step for SSH login:
  1. Run "passwd" in Termux to set a password for initial login.
  2. From your Mac on the same Wi-Fi, run:
     ssh-copy-id -p 8022 ${user_name}@${lan_ip}
  3. Re-run "bash ${REPO_DIR}/setup.sh --skip-upgrade" to disable password login.
EOF
  fi

  local api_ok=0
  if command -v termux-battery-status >/dev/null 2>&1; then
    if (command -v timeout >/dev/null 2>&1 && [[ -n "$(timeout 2 termux-battery-status 2>/dev/null || true)" ]]) || \
       (! command -v timeout >/dev/null 2>&1 && [[ -n "$(termux-battery-status 2>/dev/null || true)" ]]); then
      api_ok=1
    fi
  fi
  if [[ "$api_ok" -eq 0 ]]; then
    cat <<EOF

${C_YELLOW}Optional: Termux:API app not detected${C_RESET} (needed for battery % and exact Wi-Fi IP):
  Install from the SAME source as Termux, open it once, then re-run "oo":
  - GitHub Releases: https://github.com/termux/termux-api/releases/latest
  - F-Droid:         https://f-droid.org/packages/com.termux.api/
EOF
  fi

  cat <<'EOF'

Android keep-alive checklist:
  1. Settings -> Apps -> Termux -> Battery usage: allow background activity (unrestricted;
     menu wording varies on ColorOS, One UI, HyperOS, etc.).
  2. Lock Termux in the Android Recents switcher so the OS does not kill it.
  3. Keep the phone plugged in for long sessions; on Android 12+, disable child process
     restrictions in Developer Options if the Phantom Process Killer terminates proot/pi.
  4. Configure your pi model/provider credentials inside Debian (run "oo-debian", then "pi").
  Run "oo doctor" for a step-by-step background check and Android settings guide.
EOF
}

main "$@"
