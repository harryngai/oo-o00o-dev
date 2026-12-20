#!/usr/bin/env bash
# Main Termux setup script for oppo-o00o-dev.
# Configures OpenSSH (LAN port 8022), tmux, proot-distro Debian,
# helper commands, and @earendil-works/pi-coding-agent inside Debian.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX_DIR="${PREFIX:-/data/data/com.termux/files/usr}"
BIN_DIR="$PREFIX_DIR/bin"
SHARE_DIR="$PREFIX_DIR/share/oppo-o00o-dev"
SSH_DIR="$HOME/.ssh"
SSH_CONFIG="$PREFIX_DIR/etc/ssh/sshd_config"
AUTHORIZED_KEYS="$SSH_DIR/authorized_keys"
PROJECTS_DIR="$HOME/projects"
TMUX_CONF_SRC="$REPO_DIR/config/tmux.conf"
TMUX_CONF_DEST="$HOME/.config/oppo-o00o-dev/tmux.conf"
DEBIAN_ROOTFS_V5="$PREFIX_DIR/var/lib/proot-distro/containers/debian/rootfs"
DEBIAN_ROOTFS_LEGACY="$PREFIX_DIR/var/lib/proot-distro/installed-rootfs/debian"

SKIP_UPGRADE=0
WITH_MOSH=0
UPDATE_PI=0
SKIP_FONT=0
FORCE_FONT=0
SKIP_KEYS=0
FORCE_KEYS=0

usage() {
  cat <<'EOF'
Usage: bash setup.sh [options]

Options:
  --skip-upgrade   Skip "pkg upgrade -y"
  --with-mosh      Also install mosh in Termux
  --update-pi      Upgrade @earendil-works/pi-coding-agent even if already installed
  --skip-font      Skip installing the Termux font (~/.termux/font.ttf)
  --force-font     Replace an existing ~/.termux/font.ttf (creates a backup)
  --skip-keys      Skip installing pi/tmux Termux shortcut keys
  --force-keys     Replace an existing unmanaged extra-keys setting (creates a backup)
  -h, --help       Show this help message
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --skip-upgrade) SKIP_UPGRADE=1 ;;
      --with-mosh) WITH_MOSH=1 ;;
      --update-pi) UPDATE_PI=1 ;;
      --skip-font) SKIP_FONT=1 ;;
      --force-font) FORCE_FONT=1 ;;
      --skip-keys) SKIP_KEYS=1 ;;
      --force-keys) FORCE_KEYS=1 ;;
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

get_lan_ip() {
  local out=""
  local ip_addr=""

  if command -v ip >/dev/null 2>&1; then
    out="$(ip -4 addr show wlan0 2>/dev/null || true)"
    if [[ -n "$out" ]]; then
      ip_addr="$(awk '/inet / {print $2}' <<< "$out" | head -n 1)"
      ip_addr="${ip_addr%%/*}"
      if [[ -n "$ip_addr" ]]; then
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
      if [[ -n "$ip_addr" ]]; then
        printf '%s\n' "$ip_addr"
        return 0
      fi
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
    printf 'Paste an SSH public key now (single line, or press Enter to skip): '
    read -r pubkey || pubkey=""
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
      printf 'Disable SSH password authentication and allow keys only? [y/N]: '
      read -r reply || reply=""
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
            print "# Managed by oppo-o00o-dev"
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
    printf '\n# oppo-o00o-dev\n%s\n' "$source_line" >> "$HOME/.tmux.conf"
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

install_helpers() {
  local sub=""
  mkdir -p "$BIN_DIR" "$SHARE_DIR" "$PROJECTS_DIR"

  if [[ ! -f "$REPO_DIR/bin/oppo" ]]; then
    printf 'Error: %s/bin/oppo not found.\n' "$REPO_DIR" >&2
    return 1
  fi
  cp "$REPO_DIR/bin/oppo" "$BIN_DIR/oppo"
  chmod 755 "$BIN_DIR/oppo"

  if [[ -f "$REPO_DIR/VERSION" ]]; then
    cp "$REPO_DIR/VERSION" "$SHARE_DIR/VERSION"
    chmod 644 "$SHARE_DIR/VERSION"
  fi

  # Thin compatibility wrappers delegating to the single "oppo" CLI.
  for sub in debian pi start stop; do
    cat > "$BIN_DIR/oppo-${sub}" <<EOF
#!/usr/bin/env bash
exec "${BIN_DIR}/oppo" ${sub} "\$@"
EOF
    chmod 755 "$BIN_DIR/oppo-${sub}"
  done
}

main() {
  local packages=()
  local font_args=()
  local keys_args=()
  local user_name=""
  local lan_ip=""

  parse_args "$@"
  check_termux

  printf '[1/6] Installing Termux packages...\n'
  DEBIAN_FRONTEND=noninteractive pkg update -y
  if [[ "$SKIP_UPGRADE" -eq 0 ]]; then
    DEBIAN_FRONTEND=noninteractive pkg upgrade -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold
  fi

  packages=(ca-certificates openssl curl git gh jq openssh proot-distro tmux xz-utils)
  if [[ "$WITH_MOSH" -eq 1 ]]; then
    packages+=(mosh)
  fi
  DEBIAN_FRONTEND=noninteractive pkg install -y "${packages[@]}"

  printf '[2/6] Configuring OpenSSH (port 8022)...\n'
  configure_ssh

  printf '[3/6] Installing Termux font and pi/tmux shortcut keys...\n'
  if [[ "$SKIP_FONT" -eq 1 ]]; then
    printf 'Skipped Termux font install (--skip-font).\n'
  else
    if [[ "$FORCE_FONT" -eq 1 ]]; then
      font_args+=(--force)
    fi
    if ! bash "$REPO_DIR/scripts/install-font.sh" "${font_args[@]:+"${font_args[@]}"}"; then
      printf 'Warning: Termux font install failed; run "oppo font" later to retry.\n' >&2
    fi
  fi
  if [[ "$SKIP_KEYS" -eq 1 ]]; then
    printf 'Skipped Termux shortcut keys install (--skip-keys).\n'
  else
    if [[ "$FORCE_KEYS" -eq 1 ]]; then
      keys_args+=(--force)
    fi
    if ! bash "$REPO_DIR/scripts/install-keys.sh" "${keys_args[@]:+"${keys_args[@]}"}"; then
      printf 'Warning: Termux shortcut keys install failed; run "oppo keys" later to retry.\n' >&2
    fi
  fi

  printf '[4/6] Installing tmux config and helper commands...\n'
  install_tmux_config
  install_helpers

  printf '[5/6] Setting up proot-distro Debian and pi...\n'
  if ! is_debian_installed; then
    proot-distro install debian
  else
    printf 'Debian container already installed.\n'
  fi

  proot-distro login debian \
    --shared-tmp \
    --bind "$REPO_DIR:/mnt/oppo-o00o-dev" \
    --bind "$PROJECTS_DIR:/root/projects" \
    -- env UPDATE_PI="$UPDATE_PI" bash /mnt/oppo-o00o-dev/scripts/debian-setup.sh

  printf '[6/6] Starting sshd and wake lock...\n'
  "$BIN_DIR/oppo" start

  user_name="$(id -un 2>/dev/null || printf '%s' "${USER:-uid-$(id -u)}")"
  lan_ip="$(get_lan_ip || true)"
  if [[ -z "$lan_ip" ]]; then
    lan_ip="<phone-wifi-ip>"
  fi

  cat <<EOF

=== Setup complete (oppo v$("$BIN_DIR/oppo" version | awk '{print $2}')) ===
Check status:    oppo              (or: oppo status --fast)
Check version:   oppo version      (or: oppo -v)
SSH (LAN):       ssh -p 8022 ${user_name}@${lan_ip}
Enter Debian:    oppo debian       (alias: oppo-debian)
Start/attach pi: oppo pi           (alias: oppo-pi)
Start services:  oppo start        (alias: oppo-start)
Stop services:   oppo stop         (alias: oppo-stop)
Termux font:     oppo font         (add --force to replace)
Extra keys:      oppo keys         (add --force to replace)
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

  cat <<'EOF'

Oppo / ColorOS keep-alive checklist:
  1. Settings -> Apps -> Termux -> Battery usage: allow background activity (unrestricted).
  2. Lock Termux in the Android Recents switcher so ColorOS does not kill it.
  3. Keep the phone plugged in for long sessions; on Android 12+, disable child process
     restrictions in Developer Options if the Phantom Process Killer terminates proot/pi.
  4. Configure your pi model/provider credentials inside Debian (run "oppo-debian", then "pi").
EOF
}

main "$@"
