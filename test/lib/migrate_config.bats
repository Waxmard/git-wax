#!/usr/bin/env bats
load '../helpers/common'

setup() {
  load_bats_libs
  source "${REPO_ROOT}/lib/ai-common.sh"
  TEST_DIR="$(mktemp -d)"
  export XDG_CONFIG_HOME="$TEST_DIR/xdg"
  export GIT_CONFIG_GLOBAL="$TEST_DIR/gitconfig"
  mkdir -p "$XDG_CONFIG_HOME/git-ai"
  printf '[claude-code]\n' >"$XDG_CONFIG_HOME/git-ai/options.conf"
}

teardown() {
  rm -rf "$TEST_DIR"
}

@test "migrate_git_ai_config: moves the old folder and global pull-all keys" {
  git config --global git-ai.pullCmd "make pull"
  run migrate_git_ai_config
  assert_success
  assert_output --partial "moved $XDG_CONFIG_HOME/git-ai to $XDG_CONFIG_HOME/git-wax"
  [ -f "$XDG_CONFIG_HOME/git-wax/options.conf" ]
  [ ! -e "$XDG_CONFIG_HOME/git-ai" ]
  assert_equal "$(git config --global git-wax.pullCmd)" "make pull"
}

@test "migrate_git_ai_config: leaves both folders alone when git-wax exists" {
  mkdir -p "$XDG_CONFIG_HOME/git-wax"
  run migrate_git_ai_config
  assert_success
  assert_output ""
  [ -f "$XDG_CONFIG_HOME/git-ai/options.conf" ]
  [ -d "$XDG_CONFIG_HOME/git-wax" ]
  [ ! -e "$XDG_CONFIG_HOME/git-wax/options.conf" ]
}
