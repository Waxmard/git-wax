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

# Numbered rows here are: 1) sentinel  2) a (current)  3) b (current)  4) custom.
@test "_setup_change_vertex_projects: custom row replaces the current list" {
  printf '[vertex-gemini@a]\n\n[vertex-gemini@b]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { :; }  # no network — seed already carries the pins to inherit
    printf "4\nc\n" | GIT_WAX_NO_FZF=1 _setup_change_vertex_projects "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Set vertex projects: c"
  assert_output --partial "Dropped: a, b"
  run cat "$CONF"
  assert_line "[vertex-gemini@c]"
  refute_line "[vertex-gemini@a]"
  refute_line "[vertex-gemini@b]"
}

# Numbered rows here are: 1) sentinel  2) b (current)  3) custom.
@test "_setup_change_vertex_projects: a repeated id in the custom row yields one section" {
  printf '[vertex-gemini@b]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { :; }
    printf "2 3\na, a\n" | GIT_WAX_NO_FZF=1 _setup_change_vertex_projects "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  run grep -cFx "[vertex-gemini@a]" "$CONF"
  assert_output 1
}

@test "_setup_change_vertex_projects: the older shared layout is refused before any picker opens" {
  printf '[vertex-anthropic]\nproject = x\n' >"$CONF"
  local marker="${XDG_CONFIG_HOME}/picker-ran" before; before="$(cat "$CONF")"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_gcloud_projects() { touch "'"$marker"'"; }
    _setup_multiselect() { touch "'"$marker"'"; }
    _setup_change_vertex_projects "'"$CONF"'"
  '
  assert_failure
  assert_output --partial "older shared layout"
  [[ ! -e "$marker" ]]
  assert_equal "$(cat "$CONF")" "$before"
}

@test "_setup_change_vertex_projects: cancelling keeps the current list" {
  printf '[vertex-gemini@a]\n\n[vertex-gemini@b]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "0\n" | GIT_WAX_NO_FZF=1 _setup_change_vertex_projects "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Vertex projects unchanged: a, b"
  run cat "$CONF"
  assert_line "[vertex-gemini@a]"
}

# A projectless vertex cannot run, so the sentinel row keeps the list rather
# than clearing it (unlike the model editor).
@test "_setup_change_vertex_projects: selecting only the sentinel keeps the list" {
  printf '[vertex-gemini@a]\n\n[vertex-gemini@b]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "1\n" | GIT_WAX_NO_FZF=1 _setup_change_vertex_projects "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Vertex projects unchanged: a, b"
  run cat "$CONF"
  assert_line "[vertex-gemini@b]"
}

# Numbered rows here are: 1) sentinel  2) acme (current)  3) custom.
@test "_setup_change_vertex_projects: picking the id an alias targets adds nothing" {
  printf '[vertex-anthropic@acme]\nproject = acme-prod\nclaude-x\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { :; }
    printf "2 3\nacme-prod\n" | GIT_WAX_NO_FZF=1 _setup_change_vertex_projects "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  run cat "$CONF"
  assert_line "[vertex-anthropic@acme]"
  refute_line "[vertex-anthropic@acme-prod]"
  refute_line "[vertex-gemini@acme-prod]"
}

@test "_setup_change_models: accepting the bulk union applies it to every project" {
  printf '[vertex-gemini@proj-a]\ngemini-a\n\n[vertex-gemini@proj-b]\ngemini-b\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    '"$(_models_env gemini-sugg)"'
    printf "\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" vertex
  '
  assert_success
  refute_output --partial "Models unchanged"
  run parse_user_options
  assert_output $'vertex-gemini@proj-a:gemini-a\nvertex-gemini@proj-a:gemini-b\nvertex-gemini@proj-b:gemini-a\nvertex-gemini@proj-b:gemini-b'
}

# Pin discovery and recommendations so the numbered rows are stable and no
# network call is made: rows become 1) sentinel, 2..) current, custom, suggested.
_models_env() {
  printf '%s\n' '
    _setup_suggest_models() { printf "%s\n" '"$1"'; }
    recommended_model() { return 0; }
  '
}

@test "_setup_change_models: custom row replaces the pinned models" {
  printf '[gemini-api]\ngemini-old\ngemini-keep\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    '"$(_models_env gemini-sugg)"'
    printf "4\ngemini-new\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" gemini-api
  '
  assert_success
  assert_output --partial "Set models for Gemini API: gemini-new"
  run cat "$CONF"
  assert_line "gemini-new"
  refute_line "gemini-old"
  refute_line "gemini-keep"
}

@test "_setup_change_models: cancelling keeps the current pins" {
  printf '[gemini-api]\ngemini-old\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    '"$(_models_env gemini-sugg)"'
    printf "0\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" gemini-api
  '
  assert_success
  assert_output --partial "Models unchanged: gemini-old"
  run cat "$CONF"
  assert_line "gemini-old"
}

# The point of the cancel/confirm split: an explicitly empty confirmation is the
# only way to unpin everything without deleting the provider.
@test "_setup_change_models: selecting only the sentinel unpins every model" {
  printf '[gemini-api]\ngemini-old\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    '"$(_models_env gemini-sugg)"'
    printf "1\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" gemini-api
  '
  assert_success
  assert_output --partial "Unpinned every model for Gemini API"
  run cat "$CONF"
  assert_line "[gemini-api]"
  refute_line "gemini-old"
}

@test "_setup_change_models: vertex replace clears a family whose models were all dropped" {
  printf '[vertex-anthropic]\nclaude-x\n\n[vertex-gemini]\ngemini-y\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    '"$(_models_env gemini-z)"'
    printf "5\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" vertex
  '
  assert_success
  assert_output --partial "Set models for Vertex AI: gemini-z"
  run cat "$CONF"
  # The emptied anthropic section stays (hidden from the picker) but loses its pin.
  assert_line "[vertex-anthropic]"
  refute_line "claude-x"
  assert_line "gemini-z"
  refute_line "gemini-y"
}

@test "_setup_change_models: a project scope repins only that project" {
  printf '[vertex-gemini@proj-a]\ngemini-y\n\n[vertex-gemini@proj-b]\ngemini-y\n' >"$CONF"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    '"$(_models_env gemini-z)"'
    printf "4\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" vertex@proj-b
  '
  assert_success
  assert_output --partial "Set models for Vertex AI [proj-b]: gemini-z"
  run parse_user_options
  assert_line "vertex-gemini@proj-a:gemini-y"
  assert_line "vertex-gemini@proj-b:gemini-z"
}

@test "_setup_change_models: preserves vertex@project scope when calling _setup_suggest_models" {
  printf '[vertex-gemini@proj-a]\ngemini-y\n' >"$CONF"
  local seen="${XDG_CONFIG_HOME}/suggest.arg"
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { printf "%s\n" "$1" >"'"$seen"'"; printf "gemini-z\n"; }
    recommended_model() { return 0; }
    printf "0\n" | GIT_WAX_NO_FZF=1 _setup_change_models "'"$CONF"'" vertex@proj-a
  '
  assert_success
  run cat "$seen"
  assert_output "vertex@proj-a"
}

@test "_setup_change_vertex_projects: the custom row accepts an unlistable project id" {
  printf '[vertex-gemini@a]\n\n[vertex-anthropic@a]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  # Only the project picker is answered; the model prompt that follows a newly
  # attached project is cancelled, which leaves its pins alone.
  write_stub "${stub}/fzf" <<SH
#!/bin/sh
cat >/dev/null
[ -e "${stub}/picked" ] && exit 130
: >"${stub}/picked"
printf 'a|a (current)\n=custom=|custom\n'
SH
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    unset GIT_WAX_NO_FZF
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { :; }  # no network — the model prompt is cancelled anyway
    printf "typed-proj\n" | _setup_change_vertex_projects "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Set vertex projects: a, typed-proj"
  run cat "$CONF"
  assert_line "[vertex-gemini@typed-proj]"
  assert_line "[vertex-anthropic@typed-proj]"
}
