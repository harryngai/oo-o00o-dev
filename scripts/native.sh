# Native Linux and macOS diagnostics. No system service ownership.
source "$REPO_DIR/scripts/node.sh"

native_tools() {
  local tool="" path="" missing=0
  for tool in git tmux python3 node pi; do
    path="$(command -v "$tool" || true)"
    if [[ -z "$path" ]]; then
      print_kv "$tool" "${C_RED}missing${C_RESET}"
      missing=1
    elif [[ "$tool" == node ]] && ! node_version_ok; then
      print_kv "$tool" "${C_RED}requires >= 22.19.0${C_RESET} ($path)"
      missing=1
    elif [[ "$tool" == python3 ]] && ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))'; then
      print_kv "$tool" "${C_RED}requires Python 3.9+${C_RESET} ($path)"
      missing=1
    else
      print_kv "$tool" "$path"
    fi
  done
  if [[ "$missing" -ne 0 ]]; then
    printf 'Check prerequisites and run: bash "%s/setup.sh"\n' "$REPO_DIR"
    return 1
  fi
}

host_status() {
  local fast="$1" meta="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/.oo-agents-synced"
  print_section 'Native host'
  print_kv 'Platform' "$OO_PLATFORM ($(uname -m))"
  print_kv 'Workspace' "$PROJECTS_DIR"
  print_kv 'SSH' 'managed by the operating system'
  if [[ "$fast" == 0 ]]; then
    print_kv 'Node.js' "$(node --version 2>/dev/null || printf 'missing')"
    print_kv 'Pi' "$(pi --version 2>/dev/null || printf 'missing')"
  fi
  if [[ -f "$meta" ]]; then
    print_kv 'Agents' "$(awk -F= '/^UPDATED=/{print $2}' "$meta") (${meta%/*})"
  else
    print_kv 'Agents' 'not synced (oo agents)'
  fi
  print_shared_status
}

host_doctor() {
  case "${1:-}" in
    -h|--help) printf 'Usage: oo doctor [--check-only]\n'; return 0 ;;
    ''|--check-only) ;;
    *) printf 'Usage: oo doctor [--check-only]\n' >&2; return 2 ;;
  esac
  print_section "Native $OO_PLATFORM checks"
  if [[ "$OO_PLATFORM" == macos ]]; then
    print_kv 'Awake helper' "$(command -v caffeinate || printf 'not installed')"
  else
    print_kv 'Awake helper' "$(command -v systemd-inhibit || printf 'not installed')"
  fi
  print_kv 'SSH' 'not managed by oo'
  native_tools
  print_shared_status
}
