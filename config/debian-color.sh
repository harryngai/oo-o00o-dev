# Colorful interactive bash prompt and CLI defaults for oppo-o00o-dev (Debian).
# Installed to /etc/profile.d/oppo-color.sh and sourced from /root/.bashrc.

case "$-" in
  *i*) ;;
  *) return 0 ;;
esac

if [ -n "${NO_COLOR:-}" ] || [ "${TERM:-}" = "dumb" ]; then
  return 0
fi

if command -v dircolors >/dev/null 2>&1; then
  if [ -r "$HOME/.dircolors" ]; then
    eval "$(dircolors -b "$HOME/.dircolors")"
  else
    eval "$(dircolors -b)"
  fi
fi

alias ls='ls --color=auto'
alias ll='ls -alF --color=auto'
alias la='ls -A --color=auto'
alias grep='grep --color=auto'
alias diff='diff --color=auto'

export GCC_COLORS='error=01;31:warning=01;35:note=01;36:caret=01;32:locus=01:quote=01'

__oppo_prompt() {
  local exit_code="$?"
  local branch=""
  local reset='\[\e[0m\]'
  local bold_cyan='\[\e[1;36m\]'
  local dim='\[\e[2m\]'
  local bold_blue='\[\e[1;34m\]'
  local yellow='\[\e[33m\]'
  local bold_green='\[\e[1;32m\]'
  local bold_red='\[\e[1;31m\]'
  local arrow_color="$bold_green"

  if [ "$exit_code" -ne 0 ]; then
    arrow_color="$bold_red"
  fi

  if command -v git >/dev/null 2>&1; then
    branch="$(git branch --show-current 2>/dev/null || true)"
    if [ -n "$branch" ]; then
      branch=" ${yellow}(${branch})${reset}"
    fi
  fi

  PS1="${bold_cyan}oppo-debian${reset}${dim}:${reset}${bold_blue}\w${reset}${branch} ${arrow_color}\$${reset} "
}

case "${PROMPT_COMMAND:-}" in
  *__oppo_prompt*) ;;
  "") PROMPT_COMMAND="__oppo_prompt" ;;
  *) PROMPT_COMMAND="__oppo_prompt;${PROMPT_COMMAND}" ;;
esac
