#!/bin/bash
# setup-shadow.sh - shadow-install detection for the git-wax setup wizard.
# Sourced by lib/setup.sh (umbrella).

# A stale @waxmard/git-wax npm global may shadow this install on PATH; offer to
# remove it. Silent when npm or the package is absent, or when that npm copy is
# the one running.
_setup_check_shadow() {
  command -v npm >/dev/null 2>&1 || return 0
  local groot
  groot=$(npm root -g 2>/dev/null) || return 0
  [[ -n "$groot" && -d "$groot/@waxmard/git-wax" ]] || return 0
  [[ "${BASH_SOURCE[0]}" -ef "$groot/@waxmard/git-wax/lib/setup-shadow.sh" ]] && return 0

  printf 'Heads up: an npm-global git-wax is also installed:\n'
  printf '  %s\n' "$groot/@waxmard/git-wax"

  # Note when that npm copy is what PATH actually resolves (i.e. it shadows the
  # make-install symlink). npm's bin dir is $(npm prefix -g)/bin.
  local gprefix on_path ans
  gprefix=$(npm prefix -g 2>/dev/null)
  on_path=$(command -v git-wax 2>/dev/null)
  if [[ -n "$gprefix" && "$on_path" == "$gprefix/bin/git-wax" ]]; then
    printf '  It currently shadows this install on your PATH.\n'
  fi

  _setup_read ans "  Remove it with \"npm rm -g @waxmard/git-wax\"? [y/N]: "
  case "$ans" in
    y | Y | yes | Yes)
      if npm rm -g @waxmard/git-wax; then
        printf '  Removed. Re-open your shell so PATH re-resolves git-wax.\n\n'
      else
        printf '  Removal failed — remove it manually.\n\n'
      fi
      ;;
    *) printf '  Left as-is. Ensure ~/.local/bin precedes the npm bin on PATH.\n\n' ;;
  esac
}
