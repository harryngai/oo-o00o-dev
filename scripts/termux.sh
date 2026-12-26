# Termux host operations. Loaded only on the host, never on native systems.
SSH_CONFIG="$PREFIX_DIR/etc/ssh/sshd_config"
AUTHORIZED_KEYS="$HOME/.ssh/authorized_keys"
DEBIAN_ROOTFS_V5="$PREFIX_DIR/var/lib/proot-distro/containers/debian/rootfs"
DEBIAN_ROOTFS_LEGACY="$PREFIX_DIR/var/lib/proot-distro/installed-rootfs/debian"
WAKELOCK_STATE="$STATE_DIR/wakelock"
FONT_DEST="$HOME/.termux/font.ttf"
FONT_STATE="$STATE_DIR/font"
PROPS_DEST="$HOME/.termux/termux.properties"

get_user_name() {
  local name=""
  name="$(id -un 2>/dev/null || true)"
  if [[ -n "$name" ]]; then
    printf '%s\n' "$name"
  elif [[ -n "${USER:-}" ]]; then
    printf '%s\n' "$USER"
  else
    printf 'uid-%s\n' "$(id -u)"
  fi
}

is_lan_ipv4() {
  local ip="$1"
  if ! is_ipv4 "$ip"; then
    return 1
  fi
  case "$ip" in
    0.*|127.*) return 1 ;;
  esac
  return 0
}

get_lan_ip() {
  local out=""
  local ip_addr=""

  # 1. termux-wifi-connectioninfo (exact Wi-Fi IP when Termux:API is installed)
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

  # 2. iproute2 / ifconfig (works on older Android and Linux)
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

  # 3. UDP socket getsockname() (no netlink, sends zero packets; works on Android 11+)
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

  # 4. Legacy Android property fallback
  if command -v getprop >/dev/null 2>&1; then
    ip_addr="$(getprop dhcp.wlan0.ipaddress 2>/dev/null | tr -d '[:space:]' || true)"
    if is_lan_ipv4 "$ip_addr"; then
      printf '%s\n' "$ip_addr"
      return 0
    fi
  fi

  return 1
}

is_ipv4() {
  local ip="$1"
  local o1="" o2="" o3="" o4=""
  if [[ "$ip" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
    o1="${BASH_REMATCH[1]}"
    o2="${BASH_REMATCH[2]}"
    o3="${BASH_REMATCH[3]}"
    o4="${BASH_REMATCH[4]}"
    if (( 10#$o1 <= 255 && 10#$o2 <= 255 && 10#$o3 <= 255 && 10#$o4 <= 255 )); then
      return 0
    fi
  fi
  return 1
}

get_public_ip() {
  local candidate=""
  local url=""
  if ! command -v curl >/dev/null 2>&1; then
    return 1
  fi
  for url in "https://api.ipify.org" "https://ipv4.icanhazip.com"; do
    candidate="$(curl -4 -fsS --max-time 3 "$url" 2>/dev/null | tr -d '[:space:]' || true)"
    if is_ipv4 "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

get_ssh_port() {
  local port=""
  if [[ -f "$SSH_CONFIG" ]]; then
    port="$(awk '
      /^[[:space:]]*Port[[:space:]]+[0-9]+/ { p=$2 }
      END { if (p != "") print p }
    ' "$SSH_CONFIG" 2>/dev/null || true)"
  fi
  if [[ "$port" =~ ^[0-9]+$ ]] && (( port >= 1 && port <= 65535 )); then
    printf '%s\n' "$port"
  else
    printf '8022\n'
  fi
}

get_password_auth() {
  local val=""
  if [[ -f "$SSH_CONFIG" ]]; then
    val="$(awk '
      /^[[:space:]]*PasswordAuthentication[[:space:]]+/ { v=tolower($2) }
      END { if (v != "") print v }
    ' "$SSH_CONFIG" 2>/dev/null || true)"
  fi
  if [[ -n "$val" ]]; then
    printf '%s\n' "$val"
  else
    printf 'default (yes)\n'
  fi
}

count_authorized_keys() {
  local count=0
  local line=""
  if [[ ! -s "$AUTHORIZED_KEYS" ]]; then
    printf '0\n'
    return 0
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    case "$line" in
      ssh-ed25519\ *|ssh-rsa\ *|ecdsa-sha2-nistp*\ *|sk-ssh-ed25519@*\ *|sk-ecdsa-sha2-nistp256@*\ *)
        count=$((count + 1))
        ;;
    esac
  done < "$AUTHORIZED_KEYS"
  printf '%d\n' "$count"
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

record_wakelock() {
  local state="$1"
  mkdir -p "$STATE_DIR"
  printf '%s %s\n' "$state" "$(date +%Y.%m.%d\ %H:%M)" > "$WAKELOCK_STATE"
}

acquire_wake_lock() {
  if command -v termux-wake-lock >/dev/null 2>&1; then
    if termux-wake-lock 2>/dev/null; then
      record_wakelock "on"
    fi
  fi
}

check_termux_ssh() {
  if [[ "$PREFIX_DIR" != /data/*/files/usr || "$(command -v sshd || true)" != "$PREFIX_DIR/bin/sshd" ]]; then
    printf 'Error: refusing to manage SSH outside the Termux prefix.\n' >&2
    return 1
  fi
}

host_start() {
  check_termux_ssh
  local user_name=""
  local lan_ip=""
  local ssh_port=""
  acquire_wake_lock
  if [[ ! -f "$PREFIX_DIR/etc/ssh/ssh_host_ed25519_key" ]]; then
    ssh-keygen -A
  fi
  if ! pgrep -x sshd >/dev/null 2>&1; then
    sshd
  fi

  user_name="$(get_user_name)"
  ssh_port="$(get_ssh_port)"
  lan_ip="$(get_lan_ip || true)"
  if [[ -z "$lan_ip" ]]; then
    lan_ip="<phone-wifi-ip>"
  fi

  printf '%ssshd running%s on port %s%s%s.\n' "$C_GREEN" "$C_RESET" "$C_BOLD" "$ssh_port" "$C_RESET"
  printf 'Connect from LAN: %sssh -p %s %s@%s%s\n' "$C_CYAN" "$ssh_port" "$user_name" "$lan_ip" "$C_RESET"
  printf 'Start/attach pi:  %soo pi%s\n' "$C_CYAN" "$C_RESET"
}

host_stop() {
  check_termux_ssh
  pkill -u "$(id -u)" -x sshd >/dev/null 2>&1 || true
  if command -v termux-wake-unlock >/dev/null 2>&1; then
    termux-wake-unlock 2>/dev/null || true
  fi
  record_wakelock "off"
  printf 'Stopped Termux sshd and released the wake lock.\n'
}

host_doctor() {
  local check_only=0
  local ssh_port=""
  local ssh_pids=""
  local wl_raw=""
  local wl_line="${C_YELLOW}unknown${C_RESET} (run ${C_CYAN}oo start${C_RESET} to acquire)"
  local bat_raw=""
  local bat_line="${C_YELLOW}unavailable${C_RESET} (termux-api not installed)"
  local phantom_raw=""
  local phantom_line="${C_DIM}unknown${C_RESET} (Android blocked reading; verify in step 3)"
  local jobs_sum=""
  local j_runner="stopped"
  local j_enabled="0"
  local deb_line="${C_RED}not installed${C_RESET}"
  local _dummy=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --check-only) check_only=1 ;;
      -h|--help)
        cat <<'EOF'
Usage: oo doctor [--check-only]

Runs automated background-readiness checks that Termux can actually observe,
then walks step by step through the Android UI settings Termux cannot read.

Options:
  --check-only  Print automated checks only without interactive prompts
  -h, --help    Show this help message
EOF
        return 0
        ;;
      *)
        printf '%sError:%s unknown option for doctor: %s\n' "$C_RED" "$C_RESET" "$1" >&2
        return 2
        ;;
    esac
    shift
  done

  printf '%s%soo doctor%s %sv%s%s\n\n' "$C_BOLD" "$C_CYAN" "$C_RESET" "$C_DIM" "$(get_version)" "$C_RESET"
  print_section "Automated Checks"

  ssh_port="$(get_ssh_port)"
  if command -v pgrep >/dev/null 2>&1; then
    ssh_pids="$(pgrep -x sshd 2>/dev/null | tr '\n' ' ' || true)"
    ssh_pids="${ssh_pids% }"
  fi
  if [[ -n "$ssh_pids" ]]; then
    print_kv "sshd" "${C_GREEN}running${C_RESET} (pid ${ssh_pids}, port ${ssh_port})"
  else
    print_kv "sshd" "${C_YELLOW}stopped${C_RESET} (run: ${C_CYAN}oo start${C_RESET})"
  fi

  if [[ -s "$WAKELOCK_STATE" ]]; then
    wl_raw="$(head -n 1 "$WAKELOCK_STATE")"
    case "$wl_raw" in
      on\ *) wl_line="${C_GREEN}${wl_raw}${C_RESET} (tracked)" ;;
      off\ *) wl_line="${C_YELLOW}${wl_raw}${C_RESET} (tracked)" ;;
      *) wl_line="${wl_raw} (tracked)" ;;
    esac
  fi
  print_kv "Wake lock" "$wl_line"

  if command -v termux-battery-status >/dev/null 2>&1; then
    bat_line="${C_YELLOW}unavailable${C_RESET} (install Termux:API app from same source as Termux)"
    if command -v jq >/dev/null 2>&1; then
      if command -v timeout >/dev/null 2>&1; then
        bat_raw="$(timeout 3 termux-battery-status 2>/dev/null || true)"
      else
        bat_raw="$(termux-battery-status 2>/dev/null || true)"
      fi
      if [[ -n "$bat_raw" ]]; then
        bat_line="$(jq -r '"\(.percentage)% (\(.status), \(.plugged))"' <<< "$bat_raw" 2>/dev/null || printf '%sunavailable%s' "$C_YELLOW" "$C_RESET")"
      fi
    fi
  fi
  print_kv "Battery" "$bat_line"

  if command -v python3 >/dev/null 2>&1 && [[ -f "$REPO_DIR/scripts/oo-jobs.py" ]]; then
    jobs_sum="$(python3 "$REPO_DIR/scripts/oo-jobs.py" summary 2>/dev/null || true)"
    j_runner="$(awk -F= '/^RUNNER=/{print $2; exit}' <<< "$jobs_sum")"
    j_enabled="$(awk -F= '/^ENABLED=/{print $2; exit}' <<< "$jobs_sum")"
    if [[ "$j_runner" == "running" ]]; then
      print_kv "Jobs runner" "${C_GREEN}running${C_RESET} (${j_enabled:-0} enabled)"
    else
      print_kv "Jobs runner" "${C_DIM}stopped${C_RESET} (${j_enabled:-0} enabled)"
    fi
  fi

  if command -v settings >/dev/null 2>&1; then
    if command -v timeout >/dev/null 2>&1; then
      phantom_raw="$(timeout 2 settings get global settings_enable_monitor_phantom_procs 2>/dev/null | tr -d '[:space:]' || true)"
    else
      phantom_raw="$(settings get global settings_enable_monitor_phantom_procs 2>/dev/null | tr -d '[:space:]' || true)"
    fi
    case "$phantom_raw" in
      false|0) phantom_line="${C_GREEN}monitoring disabled${C_RESET}" ;;
      true|1) phantom_line="${C_YELLOW}monitoring enabled${C_RESET} (see step 3 below)" ;;
      *) phantom_line="${C_DIM}unknown${C_RESET} (Android blocked reading; verify in step 3)" ;;
    esac
  fi
  print_kv "Phantom procs" "$phantom_line"

  if is_debian_installed; then
    if [[ -e "$DEBIAN_ROOTFS_V5/usr/local/bin/pi" ]]; then
      deb_line="${C_GREEN}installed${C_RESET} (pi found)"
    else
      deb_line="${C_GREEN}installed${C_RESET}"
    fi
  fi
  print_kv "Debian" "$deb_line"

  if [[ "$check_only" -eq 1 ]]; then
    return 0
  fi

  printf '\n'
  print_section "Manual Android Settings Guide"
  printf '%sNote:%s Termux cannot verify these system UI toggles without root or ADB.\n\n' "$C_DIM" "$C_RESET"

  printf '%s[1/3] Battery & background activity%s\n' "$C_BOLD" "$C_RESET"
  printf '  Settings -> Apps -> Termux -> Battery usage\n'
  printf '  - Allow unrestricted background activity (wording varies on ColorOS, One UI, HyperOS).\n'
  printf '  - Turn off "Pause app activity if unused".\n'
  if [[ -t 0 ]]; then
    printf '  Press Enter when done (or Ctrl+C to stop): '
    read -r _dummy || true
  fi

  printf '\n%s[2/3] Lock Termux in Recents%s\n' "$C_BOLD" "$C_RESET"
  printf '  Open Android Recents switcher -> Termux menu -> Lock.\n'
  printf '  - Prevents RAM cleanup / "Clear all" from killing sshd, tmux, or pi.\n'
  if [[ -t 0 ]]; then
    printf '  Press Enter when done (or Ctrl+C to stop): '
    read -r _dummy || true
  fi

  printf '\n%s[3/3] Phantom Process Killer (Android 12+)%s\n' "$C_BOLD" "$C_RESET"
  printf '  Preferred (no PC): Developer options -> Disable child process restrictions.\n'
  printf '  (Unlock Developer options by tapping Build number 7 times in About device.)\n'
  printf '  Fallback (older Android 12 without the toggle, run from PC via adb):\n'
  printf '    %sadb shell "/system/bin/device_config set_sync_disabled_for_tests persistent"%s\n' "$C_CYAN" "$C_RESET"
  printf '    %sadb shell "/system/bin/device_config put activity_manager max_phantom_processes 2147483647"%s\n' "$C_CYAN" "$C_RESET"
  printf '    %sadb shell "settings put global settings_enable_monitor_phantom_procs false"%s\n' "$C_CYAN" "$C_RESET"
  printf '  Remember to turn USB/Wireless debugging back OFF afterwards.\n'
  if [[ -t 0 ]]; then
    printf '  Press Enter to finish: '
    read -r _dummy || true
  fi

  printf '\n%sDone.%s Keep the device plugged in for overnight %soo jobs%s schedules.\n' "$C_GREEN" "$C_RESET" "$C_CYAN" "$C_RESET"
}

check_package_updates() {
  local tx_up=""
  local tx_count=0
  local tx_sample=""
  local deb_probe=""
  local deb_out=""
  local d_apt_ok=""
  local d_apt_cnt=""
  local d_apt_list=""
  local d_npm_ok="0"
  local d_node_cur=""
  local d_node_lat=""
  local d_pi_cur=""
  local d_pi_lat=""
  local d_wr_cur=""
  local d_wr_lat=""
  local d_cf_cur=""
  local d_cf_lat=""

  printf '\n'
  print_section "Package Updates"

  # 1. Termux apt packages
  if command -v apt-get >/dev/null 2>&1 && command -v apt >/dev/null 2>&1; then
    if (command -v timeout >/dev/null 2>&1 && timeout 15 env DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1) || \
       (! command -v timeout >/dev/null 2>&1 && DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1); then
      tx_up="$(apt list --upgradable 2>/dev/null | awk -F/ 'NR>1 && $1!="" {print $1}' || true)"
      if [[ -z "$tx_up" ]]; then
        print_kv "Termux pkgs" "${C_GREEN}up to date${C_RESET}"
      else
        tx_count="$(wc -l <<< "$tx_up" | tr -d ' ')"
        tx_sample="$(head -n 5 <<< "$tx_up" | awk 'NR==1{printf "%s",$0; next} {printf ", %s",$0} END{if (NR>0) printf "\n"}')"
        if (( tx_count > 5 )); then
          tx_sample="${tx_sample}, ..."
        fi
        print_kv "Termux pkgs" "${C_YELLOW}${tx_count} upgradable${C_RESET} (${tx_sample}) — run: ${C_CYAN}pkg upgrade${C_RESET}"
      fi
    else
      print_kv "Termux pkgs" "${C_YELLOW}unavailable${C_RESET} (apt update failed or offline)"
    fi
  fi

  # 2. Debian apt, Node.js 22, pi, and optional wrangler/cf (single proot call)
  if ! is_debian_installed || ! command -v proot-distro >/dev/null 2>&1; then
    print_kv "Debian" "${C_DIM}not installed${C_RESET}"
    return 0
  fi

  deb_probe='
    export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    if DEBIAN_FRONTEND=noninteractive apt-get update -qq >/dev/null 2>&1; then
      printf "APT_OK=1\n"
      up="$(apt list --upgradable 2>/dev/null | awk -F/ '\''NR>1 && $1!="" {print $1}'\'' || true)"
      if [ -n "$up" ]; then
        printf "APT_CNT=%s\n" "$(wc -l <<< "$up" | tr -d " ")"
        printf "APT_LIST=%s\n" "$(head -n 5 <<< "$up" | awk '\''NR==1{printf "%s",$0; next} {printf ", %s",$0} END{if (NR>0) printf "\n"}'\'')"
      else
        printf "APT_CNT=0\n"
      fi
    else
      printf "APT_OK=0\n"
    fi

    if command -v node >/dev/null 2>&1; then
      printf "NODE_CUR=%s\n" "$(node -v 2>/dev/null || true)"
      if command -v curl >/dev/null 2>&1; then
        lat="$(curl -fsSL --max-time 4 https://nodejs.org/dist/latest-v22.x/SHASUMS256.txt 2>/dev/null | awk '\''$2 ~ /^node-v22\.[0-9]+\.[0-9]+-linux-/ {sub(/^node-/, "", $2); sub(/-linux-.*$/, "", $2); print $2; exit}'\'' || true)"
        printf "NODE_LAT=%s\n" "$lat"
      fi
    fi

    outdated_json=""
    npm_ok=0
    if command -v npm >/dev/null 2>&1; then
      outdated_json="$(npm outdated -g --json 2>/dev/null)"
      npm_rc=$?
      if [ "$npm_rc" -eq 0 ]; then
        npm_ok=1
      elif [ "$npm_rc" -eq 1 ] && [ -n "$outdated_json" ]; then
        if command -v jq >/dev/null 2>&1 && jq -e '\''type == "object" and (.error | not)'\'' <<< "$outdated_json" >/dev/null 2>&1; then
          npm_ok=1
        fi
      fi
    fi
    printf "NPM_OK=%s\n" "$npm_ok"
    latest_of() {
      local pkg="$1"
      if [ "$npm_ok" -ne 1 ] || [ -z "$outdated_json" ] || ! command -v jq >/dev/null 2>&1; then
        return 0
      fi
      jq -r --arg p "$pkg" '\''.[$p].latest // empty'\'' <<< "$outdated_json" 2>/dev/null || true
    }

    if command -v pi >/dev/null 2>&1; then
      printf "PI_CUR=%s\n" "$(pi --version 2>/dev/null | head -n 1 || true)"
      printf "PI_LAT=%s\n" "$(latest_of "@earendil-works/pi-coding-agent")"
    fi
    if command -v wrangler >/dev/null 2>&1; then
      printf "WR_CUR=%s\n" "$(wrangler --version 2>/dev/null | head -n 1 || true)"
      printf "WR_LAT=%s\n" "$(latest_of "wrangler")"
    fi
    if command -v cf >/dev/null 2>&1; then
      printf "CF_CUR=%s\n" "$(cf --version 2>/dev/null | head -n 1 || true)"
      printf "CF_LAT=%s\n" "$(latest_of "cf")"
    fi
  '

  if command -v timeout >/dev/null 2>&1; then
    deb_out="$(timeout 30 proot-distro login debian --shared-tmp -- bash -c "$deb_probe" 2>/dev/null || true)"
  else
    deb_out="$(proot-distro login debian --shared-tmp -- bash -c "$deb_probe" 2>/dev/null || true)"
  fi

  if [[ -z "$deb_out" ]]; then
    print_kv "Debian" "${C_YELLOW}unavailable${C_RESET} (probe failed or timed out)"
    return 0
  fi

  d_apt_ok="$(awk -F= '/^APT_OK=/{print $2; exit}' <<< "$deb_out")"
  d_apt_cnt="$(awk -F= '/^APT_CNT=/{print $2; exit}' <<< "$deb_out")"
  d_apt_list="$(awk -F= '/^APT_LIST=/{print substr($0,10); exit}' <<< "$deb_out")"
  d_npm_ok="$(awk -F= '/^NPM_OK=/{print $2; exit}' <<< "$deb_out")"
  d_node_cur="$(awk -F= '/^NODE_CUR=/{print $2; exit}' <<< "$deb_out")"
  d_node_lat="$(awk -F= '/^NODE_LAT=/{print $2; exit}' <<< "$deb_out")"
  d_pi_cur="$(awk -F= '/^PI_CUR=/{print substr($0,8); exit}' <<< "$deb_out")"
  d_pi_lat="$(awk -F= '/^PI_LAT=/{print $2; exit}' <<< "$deb_out")"
  d_wr_cur="$(awk -F= '/^WR_CUR=/{print substr($0,8); exit}' <<< "$deb_out")"
  d_wr_lat="$(awk -F= '/^WR_LAT=/{print $2; exit}' <<< "$deb_out")"
  d_cf_cur="$(awk -F= '/^CF_CUR=/{print substr($0,8); exit}' <<< "$deb_out")"
  d_cf_lat="$(awk -F= '/^CF_LAT=/{print $2; exit}' <<< "$deb_out")"

  if [[ "$d_apt_ok" == "1" ]]; then
    if [[ ! "$d_apt_cnt" =~ ^[0-9]+$ || "$d_apt_cnt" == "0" ]]; then
      print_kv "Debian apt" "${C_GREEN}up to date${C_RESET}"
    else
      if (( d_apt_cnt > 5 )); then
        d_apt_list="${d_apt_list}, ..."
      fi
      print_kv "Debian apt" "${C_YELLOW}${d_apt_cnt} upgradable${C_RESET} (${d_apt_list}) — run: ${C_CYAN}oo debian -- apt upgrade${C_RESET}"
    fi
  else
    print_kv "Debian apt" "${C_YELLOW}unavailable${C_RESET} (apt update failed or offline)"
  fi

  if [[ -n "$d_node_cur" ]]; then
    if [[ "$d_node_cur" != v22.* ]]; then
      print_kv "Node.js" "$d_node_cur"
    elif [[ -n "$d_node_lat" && "$d_node_cur" != "$d_node_lat" ]]; then
      print_kv "Node.js" "${C_YELLOW}${d_node_cur} -> ${d_node_lat}${C_RESET} available"
    elif [[ -n "$d_node_lat" ]]; then
      print_kv "Node.js" "${C_GREEN}${d_node_cur}${C_RESET} (latest v22)"
    else
      print_kv "Node.js" "${d_node_cur}"
    fi
  fi

  if [[ -n "$d_pi_cur" ]]; then
    if [[ -n "$d_pi_lat" && "$d_pi_cur" != "$d_pi_lat" ]]; then
      print_kv "pi" "${C_YELLOW}${d_pi_cur} -> ${d_pi_lat}${C_RESET} — run: ${C_CYAN}oo update --update-pi${C_RESET}"
    elif [[ "$d_npm_ok" == "1" ]]; then
      print_kv "pi" "${C_GREEN}${d_pi_cur}${C_RESET} (up to date)"
    else
      print_kv "pi" "${d_pi_cur} (${C_DIM}update check unavailable${C_RESET})"
    fi
  fi

  if [[ -n "$d_wr_cur" ]]; then
    if [[ -n "$d_wr_lat" && "$d_wr_cur" != "$d_wr_lat" ]]; then
      print_kv "wrangler" "${C_YELLOW}${d_wr_cur} -> ${d_wr_lat}${C_RESET} — run: ${C_CYAN}oo debian -- npm i -g wrangler${C_RESET}"
    elif [[ "$d_npm_ok" == "1" ]]; then
      print_kv "wrangler" "${C_GREEN}${d_wr_cur}${C_RESET} (up to date)"
    else
      print_kv "wrangler" "${d_wr_cur} (${C_DIM}update check unavailable${C_RESET})"
    fi
  fi

  if [[ -n "$d_cf_cur" ]]; then
    if [[ -n "$d_cf_lat" && "$d_cf_cur" != "$d_cf_lat" ]]; then
      print_kv "cf" "${C_YELLOW}${d_cf_cur} -> ${d_cf_lat}${C_RESET} — run: ${C_CYAN}oo debian -- npm i -g cf${C_RESET}"
    elif [[ "$d_npm_ok" == "1" ]]; then
      print_kv "cf" "${C_GREEN}${d_cf_cur}${C_RESET} (up to date)"
    else
      print_kv "cf" "${d_cf_cur} (${C_DIM}update check unavailable${C_RESET})"
    fi
  fi
}

host_status() {
  local fast="$1"
  local maker=""
  local model=""
  local android_ver=""
  local user_name=""
  local arch=""
  local bat_raw=""
  local bat_line="${C_YELLOW}unavailable${C_RESET} (termux-api not installed)"
  local wl_raw=""
  local wl_line="${C_YELLOW}unknown${C_RESET} (run oo start/stop to track)"
  local df_line="${C_YELLOW}unavailable${C_RESET}"
  local mem_line="${C_YELLOW}unavailable${C_RESET}"
  local font_line="${C_YELLOW}default system font${C_RESET} (run: ${C_CYAN}oo font${C_RESET})"
  local keys_line="${C_YELLOW}default${C_RESET} (run: ${C_CYAN}oo keys${C_RESET})"
  local font_size=""
  local font_label=""
  local lan_ip=""
  local pub_ip=""
  local ssh_port=""
  local ssh_pids=""
  local host_fp=""
  local pw_auth=""
  local pw_display=""
  local key_count="0"
  local key_display=""
  local mosh_line="${C_DIM}no${C_RESET}"
  local deb_out=""
  local deb_ver=""
  local deb_node=""
  local deb_pi=""
  local deb_wrangler=""
  local deb_cf=""
  local ag_skills=""
  local ag_refs=""
  local ag_hihi=""
  local ag_local=""

  if command -v getprop >/dev/null 2>&1; then
    maker="$(getprop ro.product.manufacturer 2>/dev/null || true)"
    model="$(getprop ro.product.model 2>/dev/null || true)"
    android_ver="$(getprop ro.build.version.release 2>/dev/null || true)"
  fi
  user_name="$(get_user_name)"
  arch="$(uname -m)"

  print_section "Device & Termux"
  if [[ -n "$maker" || -n "$model" ]]; then
    print_kv "Device" "${maker:+$maker }${model:-unknown}"
  else
    print_kv "Device" "${C_YELLOW}unknown${C_RESET} (getprop unavailable)"
  fi
  print_kv "Android" "${android_ver:-${C_YELLOW}unknown${C_RESET}}"
  print_kv "Termux" "${TERMUX_VERSION:-${C_YELLOW}not set${C_RESET}}"
  print_kv "User / Arch" "${user_name} / ${arch}"

  printf '\n'
  print_section "Resources"
  if command -v termux-battery-status >/dev/null 2>&1; then
    bat_line="${C_YELLOW}unavailable${C_RESET} (install Termux:API app from same source as Termux)"
    if command -v jq >/dev/null 2>&1; then
      if command -v timeout >/dev/null 2>&1; then
        bat_raw="$(timeout 3 termux-battery-status 2>/dev/null || true)"
      else
        bat_raw="$(termux-battery-status 2>/dev/null || true)"
      fi
      if [[ -n "$bat_raw" ]]; then
        bat_line="$(jq -r '"\(.percentage)% (\(.status), \(.plugged), \(.temperature)C)"' <<< "$bat_raw" 2>/dev/null || printf '%sunavailable%s' "$C_YELLOW" "$C_RESET")"
      fi
    fi
  fi
  print_kv "Battery" "$bat_line"

  if [[ -s "$WAKELOCK_STATE" ]]; then
    wl_raw="$(head -n 1 "$WAKELOCK_STATE")"
    case "$wl_raw" in
      on\ *) wl_line="${C_GREEN}${wl_raw}${C_RESET} (tracked)" ;;
      off\ *) wl_line="${C_YELLOW}${wl_raw}${C_RESET} (tracked)" ;;
      *) wl_line="${wl_raw} (tracked)" ;;
    esac
  fi
  print_kv "Wake lock" "$wl_line"

  if command -v df >/dev/null 2>&1; then
    df_line="$(df -h "$HOME" 2>/dev/null | awk 'NR==2 {printf "%s free / %s total (%s used)", $4, $2, $5}' || true)"
    if [[ -z "$df_line" ]]; then
      df_line="${C_YELLOW}unavailable${C_RESET}"
    fi
  fi
  print_kv "Storage" "$df_line"

  if command -v free >/dev/null 2>&1; then
    mem_line="$(free -h 2>/dev/null | awk '/^Mem:/ {printf "%s avail / %s total", ($7 != "" ? $7 : $4), $2}' || true)"
    if [[ -z "$mem_line" ]]; then
      mem_line="${C_YELLOW}unavailable${C_RESET}"
    fi
  fi
  print_kv "Memory" "$mem_line"

  printf '\n'
  print_section "Termux UI"
  if [[ -s "$FONT_DEST" ]]; then
    font_size="$(du -h "$FONT_DEST" 2>/dev/null | awk '{print $1}' || true)"
    if [[ -s "$FONT_STATE" ]]; then
      font_label="$(head -n 1 "$FONT_STATE")"
    else
      font_label="custom"
    fi
    font_line="${C_GREEN}${font_label}${C_RESET} (${font_size:-?}, ${FONT_DEST})"
  fi
  print_kv "Termux font" "$font_line"
  if [[ -s "$PROPS_DEST" ]] && grep -Fq "# >>> oo >>>" "$PROPS_DEST"; then
    keys_line="${C_GREEN}oo pi/tmux layout${C_RESET} (${PROPS_DEST})"
  elif [[ -s "$PROPS_DEST" ]] && grep -Eq '^[[:space:]]*extra-keys[[:space:]]*=' "$PROPS_DEST"; then
    keys_line="${C_YELLOW}custom extra-keys${C_RESET} (${PROPS_DEST})"
  fi
  print_kv "Extra keys" "$keys_line"

  printf '\n'
  print_section "Network & SSH"
  lan_ip="$(get_lan_ip || true)"
  ssh_port="$(get_ssh_port)"
  pw_auth="$(get_password_auth)"
  key_count="$(count_authorized_keys)"
  if [[ -n "$lan_ip" ]]; then
    print_kv "Wi-Fi IP" "${C_GREEN}${lan_ip}${C_RESET}"
  else
    print_kv "Wi-Fi IP" "${C_YELLOW}unavailable${C_RESET}"
  fi
  if [[ "$fast" -eq 1 ]]; then
    print_kv "Internet IP" "${C_DIM}skipped (--fast)${C_RESET}"
  else
    pub_ip="$(get_public_ip || true)"
    if [[ -n "$pub_ip" ]]; then
      print_kv "Internet IP" "${C_GREEN}${pub_ip}${C_RESET}"
    else
      print_kv "Internet IP" "${C_YELLOW}unavailable${C_RESET}"
    fi
  fi

  if command -v pgrep >/dev/null 2>&1; then
    ssh_pids="$(pgrep -x sshd 2>/dev/null | tr '\n' ' ' || true)"
    ssh_pids="${ssh_pids% }"
  fi
  if [[ -n "$ssh_pids" ]]; then
    print_kv "sshd" "${C_GREEN}running${C_RESET} (pid ${ssh_pids}, port ${ssh_port})"
  else
    print_kv "sshd" "${C_RED}stopped${C_RESET} (port ${ssh_port})"
  fi
  if (( key_count > 0 )); then
    key_display="${C_GREEN}${key_count} key(s)${C_RESET} in ~/.ssh/authorized_keys"
  else
    key_display="${C_YELLOW}0 key(s)${C_RESET} in ~/.ssh/authorized_keys"
  fi
  print_kv "Auth keys" "$key_display"
  case "$pw_auth" in
    no) pw_display="${C_GREEN}no${C_RESET} (keys only)" ;;
    *) pw_display="${C_YELLOW}${pw_auth}${C_RESET}" ;;
  esac
  print_kv "PasswordAuth" "$pw_display"
  if command -v mosh-server >/dev/null 2>&1; then
    mosh_line="${C_GREEN}installed${C_RESET}"
  fi
  print_kv "mosh" "$mosh_line"
  print_kv "LAN command" "${C_CYAN}ssh -p ${ssh_port} ${user_name}@${lan_ip:-<phone-wifi-ip>}${C_RESET}"
  if [[ -f "$PREFIX_DIR/etc/ssh/ssh_host_ed25519_key.pub" ]] && command -v ssh-keygen >/dev/null 2>&1; then
    host_fp="$(ssh-keygen -lf "$PREFIX_DIR/etc/ssh/ssh_host_ed25519_key.pub" 2>/dev/null | awk '{print $2}' || true)"
    if [[ -n "$host_fp" ]]; then
      print_kv "Host key" "${host_fp} (ed25519)"
    fi
  fi
  print_kv "Reset known" "${C_DIM}ssh-keygen -R \"[${lan_ip:-<phone-wifi-ip>}]:${ssh_port}\"${C_RESET} (only if fingerprint matches)"

  print_shared_status
  printf '\n'
  print_section "Debian & pi"
  if ! is_debian_installed; then
    print_kv "Debian" "${C_RED}not installed${C_RESET}"
    return 0
  fi

  if [[ "$fast" -eq 1 ]]; then
    print_kv "Debian" "${C_GREEN}installed${C_RESET} (${C_DIM}skipped probe via --fast${C_RESET})"
    return 0
  fi

  if command -v proot-distro >/dev/null 2>&1; then
    local probe_cmd='
      printf "DEB=%s\n" "$(cat /etc/debian_version 2>/dev/null || echo unknown)"
      printf "NODE=%s\n" "$(node -v 2>/dev/null || echo missing)"
      printf "PI=%s\n" "$(pi --version 2>/dev/null || echo missing)"
      printf "WRANGLER=%s\n" "$(command -v wrangler >/dev/null 2>&1 && wrangler --version 2>/dev/null | head -n 1 || echo "")"
      printf "CF=%s\n" "$(command -v cf >/dev/null 2>&1 && cf --version 2>/dev/null | head -n 1 || echo "")"
      meta="${PI_CODING_AGENT_DIR:-/root/.pi/agent}/.oo-agents-synced"
      if [ -f "$meta" ]; then
        cat "$meta"
      fi
    '
    if command -v timeout >/dev/null 2>&1; then
      deb_out="$(timeout 15 proot-distro login debian --shared-tmp -- bash -lc "$probe_cmd" 2>/dev/null || true)"
    else
      deb_out="$(proot-distro login debian --shared-tmp -- bash -lc "$probe_cmd" 2>/dev/null || true)"
    fi
    if [[ -n "$deb_out" ]]; then
      deb_ver="$(awk -F= '/^DEB=/{print $2; exit}' <<< "$deb_out")"
      deb_node="$(awk -F= '/^NODE=/{print $2; exit}' <<< "$deb_out")"
      deb_pi="$(awk -F= '/^PI=/{print $2; exit}' <<< "$deb_out")"
      deb_wrangler="$(awk -F= '/^WRANGLER=/{print substr($0,10); exit}' <<< "$deb_out")"
      deb_cf="$(awk -F= '/^CF=/{print substr($0,4); exit}' <<< "$deb_out")"
      ag_skills="$(awk -F= '/^SKILLS=/{print $2; exit}' <<< "$deb_out")"
      ag_refs="$(awk -F= '/^REFS=/{print $2; exit}' <<< "$deb_out")"
      ag_hihi="$(awk -F= '/^HIHI_SHA=/{print $2; exit}' <<< "$deb_out")"
      ag_local="$(awk -F= '/^LOCAL=/{print $2; exit}' <<< "$deb_out")"
      print_kv "Debian" "${C_GREEN}${deb_ver:-unknown}${C_RESET}"
      if [[ "$deb_node" == "missing" || -z "$deb_node" ]]; then
        print_kv "Node.js" "${C_RED}missing${C_RESET}"
      else
        print_kv "Node.js" "${C_GREEN}${deb_node}${C_RESET}"
      fi
      if [[ "$deb_pi" == "missing" || -z "$deb_pi" ]]; then
        print_kv "pi" "${C_RED}missing${C_RESET}"
      else
        print_kv "pi" "${C_GREEN}${deb_pi}${C_RESET}"
      fi
      if [[ -n "$deb_wrangler" ]]; then
        print_kv "wrangler" "${C_GREEN}${deb_wrangler}${C_RESET}"
      fi
      if [[ -n "$deb_cf" ]]; then
        print_kv "cf" "${C_GREEN}${deb_cf}${C_RESET}"
      fi
      if [[ -n "$ag_skills" ]]; then
        if [[ "$ag_local" == "1" ]]; then
          print_kv "Agents" "${C_GREEN}AGENTS.md (+local) + ${ag_skills} skills + ${ag_refs:-0} refs${C_RESET} (hihi@${ag_hihi:-?})"
        else
          print_kv "Agents" "${C_GREEN}AGENTS.md + ${ag_skills} skills + ${ag_refs:-0} refs${C_RESET} (hihi@${ag_hihi:-?})"
        fi
      else
        print_kv "Agents" "${C_YELLOW}not synced${C_RESET} (run: ${C_CYAN}oo agents${C_RESET})"
      fi
    else
      print_kv "Debian" "${C_YELLOW}installed${C_RESET} (probe failed or timed out)"
    fi
  else
    print_kv "Debian" "${C_RED}proot-distro command not found${C_RESET}"
  fi
}
