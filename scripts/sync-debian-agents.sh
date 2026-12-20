#!/usr/bin/env bash
# Syncs shared hihi AGENTS.md, skills/, and references/ plus optional private overlay
# into Pi's agent directory (/root/.pi/agent) without touching auth.json, settings.json,
# sessions, or other user state.

set -euo pipefail

SRC_ROOT="${1:-/mnt/oppo-agents}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_SRC="$REPO_DIR/config/ENVIRONMENT.md"
HIHI_AGENTS="$SRC_ROOT/hihi/agents"
PRIV_ROOT="$SRC_ROOT/hihi-sh-agents-private"
META_SRC="$SRC_ROOT/.sync-meta"
AGENT_DIR="${PI_CODING_AGENT_DIR:-/root/.pi/agent}"

TMP_STAGE=""

cleanup() {
  if [[ -n "$TMP_STAGE" && -d "$TMP_STAGE" ]]; then
    rm -rf -- "$TMP_STAGE"
  fi
}
trap cleanup EXIT

copy_dir_clean() {
  local src="$1"
  local dest="$2"
  local parent=""
  local staged=""
  local backup=""

  parent="$(dirname "$dest")"
  mkdir -p "$parent"
  staged="$(mktemp -d "$parent/.stage.XXXXXX")"
  cp -a "$src/." "$staged/"
  find "$staged" -name '.DS_Store' -delete

  if [[ -d "$dest" ]]; then
    backup="${dest}.oppo-bak.$$"
    mv "$dest" "$backup"
    if mv "$staged" "$dest"; then
      rm -rf -- "$backup"
    else
      mv "$backup" "$dest" || true
      rm -rf -- "$staged"
      return 1
    fi
  else
    mv "$staged" "$dest"
  fi
}

main() {
  local hihi_sha="unknown"
  local priv_sha="none"
  local skill_count="0"
  local ref_count="0"
  local tmp_agents=""
  local overlay_skill=""
  local skill_name=""
  local line=""

  if [[ ! -f "$HIHI_AGENTS/AGENTS.md" ]]; then
    printf 'Error: %s/AGENTS.md not found.\n' "$HIHI_AGENTS" >&2
    exit 1
  fi

  mkdir -p "$AGENT_DIR"
  chmod 700 "$AGENT_DIR"

  # 1. Layer shared AGENTS.md + optional private overlay AGENTS.md.
  tmp_agents="$(mktemp "$AGENT_DIR/.AGENTS.md.XXXXXX")"
  cp "$HIHI_AGENTS/AGENTS.md" "$tmp_agents"
  if [[ -f "$PRIV_ROOT/AGENTS.md" ]]; then
    printf '\n\n' >> "$tmp_agents"
    cat "$PRIV_ROOT/AGENTS.md" >> "$tmp_agents"
  fi
  chmod 600 "$tmp_agents"
  mv -f "$tmp_agents" "$AGENT_DIR/AGENTS.md"

  # 1b. Install generic Termux + proot-distro Debian ENVIRONMENT.md
  # (intentionally excludes hihi container-specific agents/ENVIRONMENT.md).
  if [[ -f "$ENV_SRC" ]]; then
    local tmp_env=""
    tmp_env="$(mktemp "$AGENT_DIR/.ENVIRONMENT.md.XXXXXX")"
    cp "$ENV_SRC" "$tmp_env"
    chmod 600 "$tmp_env"
    mv -f "$tmp_env" "$AGENT_DIR/ENVIRONMENT.md"
  fi

  # 2. Sync references/ (relative to AGENTS.md in <agent-dir>).
  if [[ -d "$HIHI_AGENTS/references" ]]; then
    copy_dir_clean "$HIHI_AGENTS/references" "$AGENT_DIR/references"
    ref_count="$(find "$AGENT_DIR/references" -mindepth 1 -maxdepth 1 -type f | wc -l | tr -d ' ')"
  fi

  # 3. Sync shared skills/, then layer private overlay skills/ on top.
  if [[ -d "$HIHI_AGENTS/skills" ]]; then
    TMP_STAGE="$(mktemp -d "$AGENT_DIR/.skills.stage.XXXXXX")"
    cp -a "$HIHI_AGENTS/skills/." "$TMP_STAGE/"
    if [[ -d "$PRIV_ROOT/skills" ]]; then
      for overlay_skill in "$PRIV_ROOT/skills"/*; do
        [[ -d "$overlay_skill" ]] || continue
        skill_name="$(basename "$overlay_skill")"
        rm -rf -- "$TMP_STAGE/$skill_name"
        cp -a "$overlay_skill" "$TMP_STAGE/$skill_name"
      done
    fi
    find "$TMP_STAGE" -name '.DS_Store' -delete

    if [[ -d "$AGENT_DIR/skills" ]]; then
      local backup="$AGENT_DIR/.skills.oppo-bak.$$"
      mv "$AGENT_DIR/skills" "$backup"
      if mv "$TMP_STAGE" "$AGENT_DIR/skills"; then
        rm -rf -- "$backup"
        TMP_STAGE=""
      else
        mv "$backup" "$AGENT_DIR/skills" || true
        return 1
      fi
    else
      mv "$TMP_STAGE" "$AGENT_DIR/skills"
      TMP_STAGE=""
    fi
    skill_count="$(find "$AGENT_DIR/skills" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
  fi

  # 4. Record non-secret sync metadata for "oppo status".
  if [[ -f "$META_SRC" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      case "$line" in
        HIHI_SHA=*) hihi_sha="${line#HIHI_SHA=}" ;;
        PRIV_SHA=*) priv_sha="${line#PRIV_SHA=}" ;;
      esac
    done < "$META_SRC"
  fi

  cat > "$AGENT_DIR/.oppo-agents-synced" <<EOF
HIHI_SHA=${hihi_sha}
PRIV_SHA=${priv_sha}
SKILLS=${skill_count}
REFS=${ref_count}
UPDATED=$(date +%Y.%m.%d\ %H:%M)
EOF
  chmod 600 "$AGENT_DIR/.oppo-agents-synced"

  printf 'Synced AGENTS.md, ENVIRONMENT.md, %s skill(s), and %s reference(s) to %s (hihi@%s, priv@%s).\n' \
    "$skill_count" "$ref_count" "$AGENT_DIR" "$hihi_sha" "$priv_sha"
}

main "$@"
