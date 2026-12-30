#!/usr/bin/env bats
load '../helpers/common'

GIT_WAX="${REPO_ROOT}/bin/git-wax"

setup() {
  load_bats_libs
}

@test "git-wax: no arguments exits 1 and prints usage" {
  run "$GIT_WAX"
  assert_failure 1
  assert_output --partial "usage: git-wax <commit|pr|setup|providers|models|options|pull-all>"
}

@test "git-wax setup: routes to the wizard (not unknown command)" {
  local repo xdg
  repo=$(make_test_repo)
  xdg=$(mktemp -d)
  # Seed a model cache so the wizard has models to offer without live discovery.
  mkdir -p "${xdg}/git-wax/models-cache"
  printf 'claude-sonnet-4-6\n' >"${xdg}/git-wax/models-cache/claude-code.list"
  # Numbered fallback: pick provider 1 (claude-code, first in GIT_WAX_PROVIDERS),
  # default model. Isolated config + repo.
  # GIT_WAX_NO_SETUP_FAST forces the manual picker (the readiness fast path would
  # otherwise intercept whenever a real provider CLI is present on this machine).
  run bash -c "cd '$repo' && XDG_CONFIG_HOME='$xdg' GIT_WAX_NO_FZF=1 GIT_WAX_NO_SETUP_FAST=1 printf '1\n' | XDG_CONFIG_HOME='$xdg' GIT_WAX_NO_FZF=1 GIT_WAX_NO_SETUP_FAST=1 '$GIT_WAX' setup"
  local conf="$xdg/git-wax/options.conf"
  local written=""; [[ -f "$conf" ]] && written=$(cat "$conf")
  rm -rf "$repo" "$xdg"
  assert_success
  assert_output --partial "git-wax setup"
  [[ "$written" == *"[claude-code]"* ]]
}

@test "git-wax: unknown subcommand exits 1 and mentions the bad command" {
  run "$GIT_WAX" boguscommand
  assert_failure 1
  assert_output --partial "boguscommand"
}

@test "git-wax: tiers command errors with guidance" {
  run "$GIT_WAX" tiers
  assert_failure 1
  assert_output --partial "use 'models' instead"
}
