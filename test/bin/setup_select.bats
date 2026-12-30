#!/usr/bin/env bats
load '../helpers/common'

setup() {
  load_bats_libs
  TEST_REPO="$(make_test_repo)"
  cd "$TEST_REPO"
  source "${REPO_ROOT}/lib/ai-common.sh"
  source "${REPO_ROOT}/bin/git-wax"
  export XDG_CONFIG_HOME="$(mktemp -d)"
  mkdir -p "${XDG_CONFIG_HOME}/git-wax"
  CONF="${XDG_CONFIG_HOME}/git-wax/options.conf"
}

teardown() {
  cd /tmp
  rm -rf "$TEST_REPO" "$XDG_CONFIG_HOME"
  unset XDG_CONFIG_HOME
}

_select() { # CHOICE DATA  -> runs _setup_select with numbered fallback, feeding CHOICE
  GIT_WAX_NO_FZF=1 bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "%s\n" "$1" | _setup_select "pick> " "$2"
  ' _ "$1" "$2"
}

@test "_setup_select: numbered fallback returns the chosen value" {
  run _select 2 $'add\tAdd\nremove\tRemove\ndone\tDone'
  assert_success
  assert_line "remove"
}

@test "_setup_select: out-of-range choice returns non-zero" {
  run _select 9 $'add\tAdd\ndone\tDone'
  assert_failure
}

@test "_setup_select: empty data returns non-zero" {
  run _select 1 ""
  assert_failure
}

@test "_setup_print_summary: pinned models are listed, empty sections flagged" {
  cat >"$CONF" <<'EOF'
[claude-code]

[vertex-gemini]
gemini-3.5-flash
gemini-3.1-pro-preview
EOF
  run _setup_print_summary "$CONF"
  assert_success
  assert_output --partial "Vertex AI — gemini-3.5-flash, gemini-3.1-pro-preview"
  assert_output --partial "Claude Code — no models pinned"
}

@test "_setup_print_summary: vertex project + account shown in the header" {
  cat >"$CONF" <<'EOF'
[vertex]
projects = proj-a, proj-b

[vertex-gemini]
account = me@example.com
gemini-3.5-flash
EOF
  run _setup_print_summary "$CONF"
  assert_success
  assert_output --partial "(projects: proj-a, proj-b)"
  assert_output --partial "[account: me@example.com]"
}

@test "_setup_print_summary: single per-section vertex project shown" {
  cat >"$CONF" <<'EOF'
[vertex-anthropic]
project = solo-proj
claude-sonnet-4
EOF
  run _setup_print_summary "$CONF"
  assert_success
  assert_output --partial "(project: solo-proj)"
}

@test "_setup_existing_models: lists pinned models, folding @profiles to base" {
  cat >"$CONF" <<'EOF'
[vertex]
projects = a, b

[vertex-gemini]
gemini-3.5-flash
EOF
  run _setup_existing_models vertex-gemini
  assert_success
  assert_line "gemini-3.5-flash"
  # The two project profiles must collapse to a single base entry.
  [ "$(grep -c '^gemini-3.5-flash$' <<<"$output")" -eq 1 ]
}

@test "_setup_conf_wizard_providers: vertex sections fold into one entry" {
  cat >"$CONF" <<'EOF'
[gemini-api]
gemini-3.5-flash

[vertex-anthropic]
claude-sonnet-4-6

[vertex-gemini]
gemini-3.5-flash
EOF
  run _setup_conf_wizard_providers "$CONF"
  assert_success
  assert_line --index 0 "gemini-api"
  assert_line --index 1 "vertex"
  [ "${#lines[@]}" -eq 2 ]
}

@test "_setup_existing_models: vertex token folds both internal sections" {
  cat >"$CONF" <<'EOF'
[vertex-anthropic]
claude-sonnet-4-6

[vertex-gemini]
gemini-3.5-flash
EOF
  run _setup_existing_models vertex
  assert_success
  assert_line "claude-sonnet-4-6"
  assert_line "gemini-3.5-flash"
}

# Drive the edit loop with the numbered fallback and EOF stdin: the menu prints
# its options, then the action read hits EOF and exits via the Done default.
_edit_menu() {
  GIT_WAX_NO_FZF=1 bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_edit_existing "$1"
  ' _ "$1" </dev/null 2>&1
}

@test "_setup_edit_existing: vertex configured offers the projects action" {
  printf '[vertex-gemini]\ngemini-3.5-flash\n' >"$CONF"
  run _edit_menu "$CONF"
  assert_success
  assert_output --partial "Change Vertex AI projects (GCP)"
}

@test "_setup_edit_existing: no vertex, no projects action" {
  printf '[gemini-api]\ngemini-3.5-flash\n' >"$CONF"
  run _edit_menu "$CONF"
  assert_success
  refute_output --partial "Change Vertex AI projects"
}

@test "_setup_print_summary: an aliased profile shows its resolved project" {
  printf '[vertex-anthropic@acme]\nproject = acme-prod\nclaude-x\n' >"$CONF"
  run _setup_print_summary "$CONF"
  assert_success
  assert_output --partial "acme (project: acme-prod)"
}

@test "_setup_fast_path: reset preserves a profile's project= override" {
  cat >"$CONF" <<'EOF'
[vertex-anthropic@acme]
project = acme-prod
claude-x

[vertex-gemini@acme]
gemini-y
EOF
  run env -u GOOGLE_VERTEX_PROJECT -u GOOGLE_CLOUD_PROJECT bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    GIT_WAX_NO_FZF=1 _setup_fast_path "'"$CONF"'" vertex </dev/null
  '
  assert_success
  source "${REPO_ROOT}/lib/ai-common.sh"
  run vertex_resolve "vertex-anthropic@acme" project
  assert_output "acme-prod"
}

@test "_setup_print_summary: per-project pins list one row per project" {
  cat >"$CONF" <<'EOF'
[vertex]
account = me@acme.com

[vertex-gemini@proj-a]
gemini-3.5-flash

[vertex-gemini@proj-b]
gemini-3.1-pro-preview
EOF
  run _setup_print_summary "$CONF"
  assert_success
  assert_output --partial "Vertex AI [account: me@acme.com]"
  assert_output --partial "proj-a — gemini-3.5-flash"
  assert_output --partial "proj-b — gemini-3.1-pro-preview"
}

@test "_setup_action_reset: declining keeps the config untouched" {
  printf '[gemini-api]\ngemini-3.5-flash\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "n\n" | _setup_action_reset "'"$CONF"'"
  '
  assert_failure
  assert_output --partial "Kept as-is."
  run cat "$CONF"
  assert_line "[gemini-api]"
  assert_line "gemini-3.5-flash"
}

@test "_setup_action_reset: confirming re-runs the fresh flow" {
  printf '[gemini-api]\ngemini-3.5-flash\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_fresh() { printf "FRESH %s\n" "$1"; }
    printf "y\n" | _setup_action_reset "'"$CONF"'"
  '
  assert_success
  assert_output --partial "FRESH $CONF"
  refute_output --partial "These settings are also saved"
}

@test "_setup_action_remove: declining keeps the provider" {
  printf '[vertex-gemini]\ngemini-3.6-flash\n\n[vertex]\nprojects = p1\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_warm_ready() { :; }
    printf "1\nn\n" | GIT_WAX_NO_FZF=1 _setup_action_remove "'"$CONF"'"
  '
  assert_success
  assert_output --partial "Kept Vertex AI."
  run cat "$CONF"
  assert_line "[vertex-gemini]"
}

@test "_setup_action_remove: confirming removes the provider" {
  printf '[vertex-gemini]\ngemini-3.6-flash\n\n[vertex]\nprojects = p1\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_warm_ready() { :; }
    printf "1\ny\n" | GIT_WAX_NO_FZF=1 _setup_action_remove "'"$CONF"'"
  '
  assert_success
  assert_output --partial "Removed Vertex AI."
  run cat "$CONF"
  refute_output --partial "[vertex-gemini]"
  refute_output --partial "[vertex]"
  refute_output --partial "projects ="
}

@test "_setup_action_remove: a leftover [antigravity] section is offered and removed" {
  printf '[antigravity]\ngemini-3-pro\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "1\ny\n" | GIT_WAX_NO_FZF=1 _setup_action_remove "'"$CONF"'"
  '
  assert_success
  assert_output --partial "Removed Antigravity."
  run cat "$CONF"
  refute_output --partial "[antigravity]"
}

@test "_setup_print_summary: both vertex sections render as one Vertex AI row" {
  cat >"$CONF" <<'EOF'
[vertex-anthropic]
claude-sonnet-4-6

[vertex-gemini]
gemini-3.5-flash
EOF
  run _setup_print_summary "$CONF"
  assert_success
  assert_output --partial "Vertex AI — claude-sonnet-4-6, gemini-3.5-flash"
  # Exactly one bullet row — the split must not leak.
  [ "$(grep -c 'Vertex AI' <<<"$output")" -eq 1 ]
}

# fzf stub that echoes its argv and confirms with no selection.
_stub_fzf() {
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >&2\ncat >/dev/null\nexit 0\n' | write_stub "${1}/fzf"
}

@test "_setup_multiselect: preselect query marks the (current) rows on load" {
  local stub; stub="$(mktemp -d)"
  _stub_fzf "$stub"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    unset GIT_WAX_NO_FZF
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_multiselect "p> " "h" "skip" "a|a (current)" "$SETUP_PRESELECT_CURRENT"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "--query='(current)"
  assert_output --partial "--bind=load:select-all+clear-query"
}

@test "_setup_multiselect: no preselect query leaves the bind off" {
  local stub; stub="$(mktemp -d)"
  _stub_fzf "$stub"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    unset GIT_WAX_NO_FZF
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_multiselect "p> " "h" "skip" "a|a"
  '
  rm -rf "$stub"
  assert_success
  refute_output --partial "select-all"
}

@test "_setup_multiselect: Esc returns 2 so callers can keep the current state" {
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\ncat >/dev/null\nexit 130\n' | write_stub "${stub}/fzf"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    unset GIT_WAX_NO_FZF
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_multiselect "p> " "h" "skip" "a|a"
  '
  rm -rf "$stub"
  assert_equal "$status" 2
  assert_output ""
}

@test "_setup_multiselect: confirming with only the sentinel returns 0 and no rows" {
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\ncat >/dev/null\nprintf "%%s\\n" "—|skip"\nexit 0\n' | write_stub "${stub}/fzf"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    unset GIT_WAX_NO_FZF
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_multiselect "p> " "h" "skip" "a|a"
  '
  rm -rf "$stub"
  assert_success
  assert_output ""
}

@test "_setup_multiselect_numbered: pre-marked rows show [x] and a bare Enter keeps them" {
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "\n" | GIT_WAX_NO_FZF=1 _setup_multiselect_numbered "p> " "h" "skip" \
      "a|a (current)
b|b" "$SETUP_PRESELECT_CURRENT"
  '
  assert_success
  assert_line "   2) [x] a (current)"
  assert_line "   3) [ ] b"
  assert_line "a"
  refute_line "b"
}

@test "_setup_multiselect_numbered: numbers select rows and 0 cancels" {
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "3\n" | GIT_WAX_NO_FZF=1 _setup_multiselect_numbered "p> " "h" "skip" "a|a
b|b"
  '
  assert_success
  assert_line "b"
  refute_line "a"

  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "0\n" | GIT_WAX_NO_FZF=1 _setup_multiselect_numbered "p> " "h" "skip" "a|a"
  '
  assert_equal "$status" 2
}

_reset() { # ANSWERS -> runs _setup_action_reset with _setup_fresh stubbed
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_fresh() { printf "FRESH\n"; }
    printf "$1" | _setup_action_reset "$2"
  ' _ "$1" "$CONF"
}

_conf_with_settings() {
  cat >"$CONF" <<'EOF'
[gemini-api]
gemini-x

[codex]
deny_dirs = /x
gpt-x

[openai-api]
base_url = https://h/v1
deepseek-x

[vertex]
region = global
EOF
}

@test "_setup_action_reset: lists the other settings and keeps them by default" {
  _conf_with_settings
  cp "$CONF" "${CONF}.before"
  _reset 'y\n\n'
  assert_success
  assert_line "  Blocked folders  codex: /x"
  assert_line "  Custom host      https://h/v1"
  assert_line "  Vertex AI        region"
  assert_line "Kept."
  cmp "$CONF" "${CONF}.before"
}

@test "_setup_action_reset: a second yes removes every section holding settings" {
  _conf_with_settings
  _reset 'y\ny\n'
  assert_success
  assert_line "Cleared."
  assert_equal "$(cat "$CONF")" $'[gemini-api]\ngemini-x'
}

@test "_setup_seed_default_provider: follows the vertex family that has a pin" {
  printf '[vertex-gemini@p]\ngemini-x\n' >"$CONF"
  _setup_seed_default_provider vertex "$CONF"
  run get_last_provider commit
  assert_output "vertex-gemini@p"
}
