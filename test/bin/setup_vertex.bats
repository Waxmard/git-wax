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

@test "_setup_pick_projects: free-text fallback splits a comma list" {
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"  # no project list → free-text path
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "proj-a, proj-b\n" | GIT_WAX_NO_FZF=1 _setup_pick_projects
  '
  rm -rf "$stub"
  assert_success
  assert_line "proj-a"
  assert_line "proj-b"
}

@test "_setup_write_vertex_models: splits picks per family into the right sections" {
  cat >"$CONF" <<'EOF'
[vertex-anthropic]
claude-sonnet-4-6
EOF
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_write_vertex_models "'"$CONF"'" claude-sonnet-4-6 claude-opus-4-6 gemini-3.5-flash
    cat "'"$CONF"'"
  '
  assert_success
  assert_line "[vertex-anthropic]"
  assert_line "claude-opus-4-6"
  assert_line "[vertex-gemini]"
  assert_line "gemini-3.5-flash"
}

# _detect ACTIVE ENABLED_CSV -> runs _setup_detect_vertex_project against a
# stubbed gcloud: ACTIVE is `config get-value project` output, ENABLED_CSV the
# comma-list of projects where the Vertex API is "enabled". Project list is
# fixed at proj-a/proj-b/proj-c.
_detect() {
  local stub
  stub="$(mktemp -d)"
  write_stub "${stub}/gcloud" <<'EOF'
#!/bin/bash
case "$1 $2" in
  "config get-value") printf '%s\n' "${STUB_ACTIVE}" ;;
  "projects list") printf 'proj-a\nproj-b\nproj-c\n' ;;
  "services list")
    p=""
    for a in "$@"; do case "$a" in --project=*) p="${a#--project=}" ;; esac; done
    case ",${STUB_ENABLED}," in
      *",${p},"*) printf 'aiplatform.googleapis.com\n' ;;
    esac
    ;;
esac
EOF
  STUB_ACTIVE="$1" STUB_ENABLED="$2" PATH="${stub}:$PATH" bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_detect_vertex_project
  '
  local rc=$?
  rm -rf "$stub"
  return $rc
}

@test "_setup_detect_vertex_project: enabled active project wins immediately" {
  run _detect "proj-b" "proj-a,proj-b"
  assert_success
  assert_output "proj-b"
}

@test "_setup_detect_vertex_project: no active, single enabled project found" {
  run _detect "" "proj-b"
  assert_success
  assert_output "proj-b"
}

@test "_setup_detect_vertex_project: active without the API falls to an enabled project" {
  run _detect "proj-c" "proj-a"
  assert_success
  assert_output "proj-a"
}

@test "_setup_detect_vertex_project: nothing enabled falls back to the active project" {
  run _detect "proj-c" ""
  assert_success
  assert_output "proj-c"
}

@test "_setup_detect_vertex_project: gcloud erroring yields empty" {
  local stub
  stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run env PATH="${stub}:$PATH" bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_detect_vertex_project
  '
  rm -rf "$stub"
  assert_success
  assert_output ""
}

@test "_setup_current_vertex_projects: prefers the shared projects list" {
  printf '[vertex]\nprojects = a, b\nproject = stray\n' >"$CONF"
  run _setup_current_vertex_projects
  assert_success
  assert_output "a, b"
}

@test "_setup_current_vertex_projects: falls back to a singular project=" {
  printf '[vertex]\nproject = solo\n' >"$CONF"
  run _setup_current_vertex_projects
  assert_success
  assert_output "solo"
}

@test "_setup_choose_vertex_projects: attaching a project keeps the one already configured" {
  printf '[vertex-gemini@old-proj]\ngemini-3.5-flash\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"  # free-text fallback path
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { :; }  # no network — seed already carries the pins to inherit
    printf "new-proj\n" | GIT_WAX_NO_FZF=1 _setup_choose_vertex_projects vertex "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Added vertex project(s): new-proj"
  run cat "$CONF"
  assert_line "[vertex-gemini@old-proj]"
  assert_line "[vertex-gemini@new-proj]"
}

@test "_setup_current_vertex_projects: unions section projects with the shared list" {
  cat >"$CONF" <<'EOF'
[vertex]
projects = proj-a

[vertex-gemini@proj-b]
gemini-special
EOF
  run _setup_current_vertex_projects "$CONF"
  assert_success
  assert_output --partial "proj-a"
  assert_output --partial "proj-b"
}

@test "_setup_write_vertex_models: a new family section inherits the sibling's alias" {
  printf '[vertex-anthropic@acme]\nproject = acme-prod\nclaude-x\n' >"$CONF"
  run _setup_write_vertex_models "$CONF" "vertex@acme" claude-x gemini-y
  assert_success
  # vertex_resolve never consults the other family, so without the copy gemini
  # would call project "acme" while anthropic called "acme-prod".
  run vertex_resolve "vertex-gemini@acme" project
  assert_output "acme-prod"
}

@test "_setup_write_vertex_models: an existing family section is not retargeted" {
  printf '[vertex-anthropic@acme]\nproject = acme-prod\nclaude-x\n\n[vertex-gemini@acme]\ngemini-x\n' >"$CONF"
  run _setup_write_vertex_models "$CONF" "vertex@acme" gemini-y
  assert_success
  run vertex_resolve "vertex-gemini@acme" project
  assert_output "acme"
}

@test "_setup_write_vertex_models: the older shared layout is refused and left untouched" {
  printf '[vertex]\nprojects = proj-a\n\n[vertex-gemini]\ngemini-x\n' >"$CONF"
  local before; before="$(cat "$CONF")"
  run _setup_write_vertex_models "$CONF" "vertex@proj-a" gemini-y
  assert_failure
  assert_output --partial "older shared layout"
  assert_equal "$(cat "$CONF")" "$before"
  run _setup_write_vertex_models "$CONF" vertex gemini-y
  assert_failure
  assert_output --partial "older shared layout"
  assert_equal "$(cat "$CONF")" "$before"
}

@test "_setup_vertex_resolved_project: falls back to the profile name with no override" {
  printf '[vertex-gemini@acme]\ngemini-x\n' >"$CONF"
  run _setup_vertex_resolved_project "$CONF" acme
  assert_success
  assert_output "acme"
}

@test "_setup_vertex_resolved_project: an explicit override wins, checked in either family" {
  printf '[vertex-anthropic@acme]\nproject = acme-prod\nclaude-x\n' >"$CONF"
  run _setup_vertex_resolved_project "$CONF" acme
  assert_success
  assert_output "acme-prod"
}

@test "_setup_vertex_add_project: re-adding the real id an alias already targets is a no-op" {
  printf '[vertex-anthropic@acme]\nproject = acme-prod\nclaude-x\n' >"$CONF"
  run _setup_vertex_add_project "$CONF" acme-prod
  # 2, not 0: callers pin models on every suffix they see reported as added.
  assert_equal "$status" 2
  run cat "$CONF"
  assert_line "[vertex-anthropic@acme]"
  refute_line "[vertex-anthropic@acme-prod]"
  refute_line "[vertex-gemini@acme-prod]"
}

@test "_setup_write_vertex_models: a project scope leaves its siblings alone" {
  cat >"$CONF" <<'EOF'
[vertex-gemini@proj-a]
gemini-3.5-flash

[vertex-gemini@proj-b]
gemini-3.5-flash
EOF
  run _setup_write_vertex_models "$CONF" "vertex@proj-b" gemini-3.1-pro-preview
  assert_success
  run parse_user_options
  assert_line "vertex-gemini@proj-a:gemini-3.5-flash"
  assert_line "vertex-gemini@proj-b:gemini-3.1-pro-preview"
  refute_line "vertex-gemini@proj-b:gemini-3.5-flash"
}

@test "_setup_write_vertex_models: the vertex scope writes every project at once" {
  printf '[vertex-gemini@proj-a]\nold\n\n[vertex-gemini@proj-b]\nold\n' >"$CONF"
  run _setup_write_vertex_models "$CONF" vertex gemini-3.5-flash claude-sonnet-4-6
  assert_success
  run parse_user_options
  assert_line "vertex-gemini@proj-a:gemini-3.5-flash"
  assert_line "vertex-gemini@proj-b:gemini-3.5-flash"
  assert_line "vertex-anthropic@proj-a:claude-sonnet-4-6"
  refute_line "vertex-gemini@proj-a:old"
}

@test "_setup_vertex_assist: a typed project takes over the base-section pins" {
  printf '[vertex-gemini]\ngemini-x\n\n[vertex-anthropic]\nclaude-x\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  run env -u GOOGLE_VERTEX_PROJECT -u GOOGLE_CLOUD_PROJECT bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _vertex_has_auth() { return 0; }
    _gcloud_active_project() { :; }
    printf "proj-x\n\n\n" | _setup_vertex_assist vertex "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  run parse_user_options
  assert_line "vertex-gemini@proj-x:gemini-x"
  assert_line "vertex-anthropic@proj-x:claude-x"
  refute_line "vertex-gemini:gemini-x"
}

@test "_setup_pick_vertex_scope: one project needs no question" {
  printf '[vertex-gemini@solo]\ngemini-3.5-flash\n' >"$CONF"
  run _setup_pick_vertex_scope "$CONF" </dev/null
  assert_success
  assert_output "vertex"
}

@test "_setup_pick_vertex_scope: several projects offer all-or-one, with current pins" {
  cat >"$CONF" <<'EOF'
[vertex-gemini@proj-a]
gemini-3.5-flash

[vertex-gemini@proj-b]
EOF
  run bash -c '
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "3\n" | GIT_WAX_NO_FZF=1 _setup_pick_vertex_scope "'"$CONF"'" 2>&1
  '
  assert_success
  assert_output --partial "All projects"
  assert_output --partial "proj-a — gemini-3.5-flash"
  assert_output --partial "proj-b — no models pinned"
  assert_line "vertex@proj-b"
}

@test "_setup_action_add: re-adding vertex attaches a project inheriting the current pins" {
  cat >"$CONF" <<'EOF'
[vertex-anthropic@old-proj]
claude-sonnet-5

[vertex-gemini@old-proj]
gemini-3.6-flash
EOF
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nexit 1\n' | write_stub "${stub}/gcloud"
  # "4" picks vertex, "new-proj" is the free-text project, the bare Enter accepts
  # the inherited pins the model editor opens pre-marked with.
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_suggest_models() { :; }  # no network — seed already carries the pins to inherit
    printf "4\nnew-proj\n\n\n\n\n" | GIT_WAX_NO_FZF=1 _setup_action_add "'"$CONF"'"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Added vertex project(s): new-proj"
  assert_output --partial "Starting from the models pinned on your other projects."
  run cat "$CONF"
  assert_line "[vertex-anthropic@old-proj]"
  assert_line "[vertex-gemini@new-proj]"
  [ "$(grep -c '^claude-sonnet-5$' <<<"$output")" -eq 2 ]
  [ "$(grep -c '^gemini-3.6-flash$' <<<"$output")" -eq 2 ]
}

@test "_setup_gcloud_projects: sweeps every gcloud login, active account first" {
  local stub; stub="$(mktemp -d)"
  write_stub "${stub}/gcloud" <<'SH'
#!/bin/sh
case "$*" in
  *"auth list --filter=status:ACTIVE"*) echo b@y.com ;;
  *"auth list"*) printf 'a@x.com\nb@y.com\n' ;;
  *"projects list --account=a@x.com"*) printf 'proj-a\nshared\n' ;;
  *"projects list --account=b@y.com"*) printf 'proj-b\nshared\n' ;;
  *) exit 1 ;;
esac
SH
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_gcloud_projects
  '
  rm -rf "$stub"
  assert_success
  assert_line --index 0 "$(printf 'proj-b\tb@y.com')"
  assert_line --index 1 "$(printf 'shared\tb@y.com')"
  assert_line --index 2 "$(printf 'proj-a\ta@x.com')"
  refute_line "$(printf 'shared\ta@x.com')"
}

@test "_setup_project_rows: tags rows with the account only when logins differ" {
  local stub; stub="$(mktemp -d)"
  write_stub "${stub}/gcloud" <<'SH'
#!/bin/sh
case "$*" in
  *"auth list --filter=status:ACTIVE"*) echo a@x.com ;;
  *"auth list"*) echo a@x.com ;;
  *"projects list --account=a@x.com"*) printf 'proj-a\nproj-b\n' ;;
  *) exit 1 ;;
esac
SH
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_project_rows $'\''\nproj-a\n'\''
  '
  rm -rf "$stub"
  assert_success
  assert_output "proj-b|proj-b"
}

@test "_setup_gcloud_projects: names the logins whose project listing failed" {
  local stub; stub="$(mktemp -d)"
  write_stub "${stub}/gcloud" <<'SH'
#!/bin/sh
case "$*" in
  *"auth list --filter=status:ACTIVE"*) echo a@x.com ;;
  *"auth list"*) printf 'a@x.com\nb@y.com\n' ;;
  *"projects list --account=a@x.com"*) echo proj-a ;;
  *"projects list --account=b@y.com"*) echo "ERROR: Reauthentication failed." >&2; exit 1 ;;
  *) exit 1 ;;
esac
SH
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_gcloud_projects 2>&1 >/dev/null
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "gcloud could not list projects for: b@y.com"
  refute_output --partial "a@x.com"
}

_account_stub() { # DIR — gcloud active as a@x.com, projects split across logins
  write_stub "${1}/gcloud" <<'SH'
#!/bin/sh
case "$*" in
  *"auth list --filter=status:ACTIVE"*) echo a@x.com ;;
  *) exit 1 ;;
esac
SH
}

@test "_setup_offer_account_pin: offers to pin the login that can see the project" {
  printf '[vertex-gemini@proj-b]\n\n[vertex-anthropic@proj-b]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  _account_stub "$stub"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "\n" | _setup_offer_account_pin "'"$CONF"'" "proj-b'$'\t''b@y.com" proj-b
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "proj-b is visible to b@y.com, but Vertex AI would use a@x.com"
  assert_output --partial "Set account = b@y.com for proj-b"
  run cat "$CONF"
  assert_equal "$(grep -c '^account = b@y.com$' "$CONF")" 2
  refute_line "[vertex]"
}

@test "_setup_offer_account_pin: silent when the project belongs to the active login" {
  printf '[vertex-gemini@proj-a]\n\n[vertex-anthropic@proj-a]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  _account_stub "$stub"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_offer_account_pin "'"$CONF"'" "proj-a'$'\t''a@x.com" proj-a
  '
  rm -rf "$stub"
  assert_success
  assert_output ""
}

@test "_setup_offer_account_pin: offers a per-project pin when the inherited account is wrong" {
  printf '[vertex-anthropic]\naccount = pinned@x.com\n\n[vertex-gemini@proj-a]\n\n[vertex-anthropic@proj-a]\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  _account_stub "$stub"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    printf "\n" | _setup_offer_account_pin "'"$CONF"'" "proj-a'$'\t''a@x.com" proj-a
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Vertex AI would use pinned@x.com"
  assert_equal "$(grep -c '^account = pinned@x.com$' "$CONF")" 1
  assert_equal "$(grep -c '^account = a@x.com$' "$CONF")" 2
}

@test "_setup_offer_account_pin: silent when the project's own section already pins its login" {
  printf '[vertex]\naccount = pinned@x.com\n\n[vertex-gemini@proj-b]\naccount = b@y.com\n\n[vertex-anthropic@proj-b]\naccount = b@y.com\n' >"$CONF"
  local stub; stub="$(mktemp -d)"
  _account_stub "$stub"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_offer_account_pin "'"$CONF"'" "proj-b'$'\t''b@y.com" proj-b
  '
  rm -rf "$stub"
  assert_success
  assert_output ""
}
