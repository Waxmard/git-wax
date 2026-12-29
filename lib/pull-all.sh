#!/bin/bash
# pull-all.sh - the pull-all subcommand: update every repo under a directory.
# Sourced by bin/git-wax; needs die and _default_base from lib/ai-common.sh.

# _pull_all_ask MODE_VAR QUESTION: 0 for yes. "a" means yes from now on, "q" or
# end of input means no from now on; either is stored in MODE_VAR.
_pull_all_ask() {
  local __reply
  case "${!1}" in
    all) return 0 ;;
    never) return 1 ;;
  esac
  read -r -p "$2 [y/N/a(ll)/q(uit)] " __reply || __reply=q
  case "$__reply" in
    y|Y) return 0 ;;
    a|A) printf -v "$1" all; return 0 ;;
    q|Q) printf -v "$1" never ;;
  esac
  return 1
}

# _pull_all_default_branch REPO: git-wax.pullBranch, else the remote default; empty when unknown.
_pull_all_default_branch() {
  local def
  def=$(git -C "$1" config git-wax.pullBranch) && [[ -n "$def" ]] || def=$(cd "$1" && _default_base)
  printf '%s\n' "$def"
}

# _pull_all_state REPO BRANCH DEFAULT: detached | current | local | tracked | gone.
_pull_all_state() {
  local repo="$1" br="$2" def="$3"
  if [[ -z "$br" ]]; then echo detached
  elif ! git -C "$repo" config "branch.${br}.merge" >/dev/null; then echo local
  elif [[ -z "$def" || "$br" == "$def" ]]; then echo current
  elif git -C "$repo" rev-parse --verify --quiet "${br}@{upstream}" >/dev/null 2>&1; then echo tracked
  else echo gone
  fi
}

# _pull_all_merged REPO BASE: 0 when merging HEAD into BASE would change nothing,
# which also holds after a squash merge. Needs git >= 2.38; older git answers no.
_pull_all_merged() {
  local merged
  merged=$(git -C "$1" merge-tree --write-tree "$2" HEAD 2>/dev/null) || return 1
  [[ "$merged" == "$(git -C "$1" rev-parse "$2^{tree}")" ]]
}

_pull_all_fail() {
  printf '\033[1;31m— %s\033[0m\n' "$1"
  printf '%s\n' "$2" | sed 's/^/    /'
}

# _pull_all_update REPO CMD: run CMD, or fast-forward to the upstream, and print the result.
_pull_all_update() {
  local repo="$1" cmd="$2" old new out n
  old=$(git -C "$repo" rev-parse HEAD)
  if out=$( { if [[ -n "$cmd" ]]; then cd "$repo" && eval "$cmd"; else git -C "$repo" merge --ff-only -q '@{upstream}'; fi; } 2>&1 ); then
    new=$(git -C "$repo" rev-parse HEAD)
    if [[ "$old" == "$new" ]]; then
      echo "— up to date"
    else
      n=$(git -C "$repo" rev-list --count "$old..$new")
      echo "— +$n commit$([[ $n == 1 ]] || echo s)"
    fi
  else
    _pull_all_fail FAILED "$out"
    return 1
  fi
}

cmd_pull_all() {
  local depth="${1:-4}" gitdir repo name cmd has_remote br def base state out label rc switch
  # shellcheck disable=SC2034 # read and written by name in _pull_all_ask
  local switch_mode=ask delete_mode=ask
  local -a dirty=() failed=()
  [[ "$depth" =~ ^[0-9]+$ ]] || die "usage: git-wax pull-all [depth]"
  while IFS= read -r gitdir <&3; do
    repo="${gitdir%/.git}"
    name="${repo#./}"
    [[ "$(git -C "$repo" config --bool git-wax.pullIgnore)" == true ]] && continue
    cmd=$(git -C "$repo" config git-wax.pullCmd)
    has_remote=1
    git -C "$repo" config --get-regexp '^remote\..*\.url$' >/dev/null || has_remote=0
    [[ -n "$cmd" ]] || (( has_remote )) || continue
    br=$(git -C "$repo" branch --show-current)
    label="$name (${br:-detached})"
    printf '\033[1m%s\033[0m \033[2m(%s)\033[0m ' "$name" "${br:-detached}"
    if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
      printf '\033[33m— dirty, skipped\033[0m\n'
      dirty+=("$label")
      continue
    fi
    if (( has_remote )) && ! out=$(git -C "$repo" -c remote.origin.followRemoteHEAD=always fetch -q --prune 2>&1); then
      _pull_all_fail FAILED "$out"
      failed+=("$label")
      continue
    fi
    def=$(_pull_all_default_branch "$repo")
    state=$(_pull_all_state "$repo" "$br" "$def")
    rc=0
    if [[ -n "$cmd" || "$state" == current || "$state" == tracked ]]; then
      _pull_all_update "$repo" "$cmd" || rc=1
    else
      case "$state" in
        local)    echo "— local only, not pulled" ;;
        detached) echo "— detached, not pulled" ;;
        gone)     echo "— remote branch deleted" ;;
      esac
    fi
    switch=no
    if [[ "$state" != local && -n "$def" && "$br" != "$def" ]]; then
      base="$def"
      git -C "$repo" rev-parse --verify --quiet "origin/${def}^{commit}" >/dev/null && base="origin/$def"
      if ! _pull_all_merged "$repo" "$base"; then
        [[ "$state" == gone ]] && _pull_all_ask switch_mode "Switch $name ($br -> $def) and pull?" && switch=yes
      elif [[ "$state" == tracked || "$state" == gone ]]; then
        switch=auto
      elif _pull_all_ask switch_mode "Switch $name (detached -> $def) and pull?"; then
        switch=yes
      fi
    fi
    if [[ "$switch" != no ]]; then
      printf '\033[1m%s\033[0m \033[2m(%s -> %s)\033[0m ' "$name" "${br:-detached}" "$def"
      [[ "$switch" == auto ]] && printf 'merged, switching '
      if out=$(git -C "$repo" checkout -q "$def" 2>&1); then
        rc=0
        label="$name ($def)"
        _pull_all_update "$repo" "$cmd" || rc=1
        if [[ "$switch" == auto ]] && _pull_all_ask delete_mode "Delete local branch $br in $name?"; then
          if out=$(git -C "$repo" branch -D "$br" 2>&1); then
            echo "    deleted local branch $br"
          else
            printf '%s\n' "$out" | sed 's/^/    /'
          fi
        fi
      else
        _pull_all_fail "checkout FAILED" "$out"
        rc=1
      fi
    fi
    (( rc )) && failed+=("$label")
  done 3< <(find . -maxdepth "$depth" -type d -name .git -prune | sort)
  (( ${#dirty[@]} )) && printf '\n\033[1;33m⚠ Dirty, not pulled (%d):\033[0m\n' "${#dirty[@]}" && printf '    %s\n' "${dirty[@]}"
  (( ${#failed[@]} )) && printf '\n\033[1;31m✗ Failed (%d):\033[0m\n' "${#failed[@]}" && printf '    %s\n' "${failed[@]}"
  if [[ -n "${GIT_WAX_PULL_REPORT:-}" ]]; then
    {
      (( ${#dirty[@]} )) && printf 'dirty\t%s\n' "${dirty[@]}"
      (( ${#failed[@]} )) && printf 'failed\t%s\n' "${failed[@]}"
    } >"$GIT_WAX_PULL_REPORT"
  fi
  return 0
}
