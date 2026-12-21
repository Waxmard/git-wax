#!/usr/bin/env bats
load '../helpers/common'

setup() {
  load_bats_libs
  TEST_REPO="$(make_test_repo)"
  cd "$TEST_REPO"
  source "${REPO_ROOT}/lib/ai-common.sh"
  source "${REPO_ROOT}/bin/git-wax"
}

teardown() {
  cd /tmp
  rm -rf "$TEST_REPO"
}

@test "cmd_providers: last provider appears first after save" {
  save_last_provider "commit" "codex"
  run cmd_providers "commit"
  assert_success
  assert_line --index 0 "codex|Codex CLI"
}

@test "git-wax: resolves lib/ when invoked through a symlink" {
  ln -s "${REPO_ROOT}/bin/git-wax" "$TEST_REPO/git-wax-link"
  run "$TEST_REPO/git-wax-link" providers commit
  assert_success
  assert_line --partial "|"
}
