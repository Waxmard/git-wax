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

_curl_code_stub() { # DIR CODE
  printf '#!/bin/sh\nprintf "%%s" "%s"\n' "$2" | write_stub "${1}/curl"
}

@test "_setup_probe_key: a 200 accepts the key" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_probe_key anthropic-api sk-test
  '
  rm -rf "$stub"
  assert_success
}

@test "_setup_probe_key: a 401 rejects the key" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 401
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_probe_key openai-api sk-bad
  '
  rm -rf "$stub"
  assert_equal "$status" 1
}

@test "_setup_probe_key: a server error is indeterminate, not a rejection" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 503
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_probe_key gemini-api key
  '
  rm -rf "$stub"
  assert_equal "$status" 2
}

@test "_setup_probe_key: keeps the key out of argv" {
  local stub; stub="$(mktemp -d)"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >&2\nprintf 200\n' | write_stub "${stub}/curl"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    _setup_probe_key gemini-api super-secret 2>&1
  '
  rm -rf "$stub"
  refute_output --partial "super-secret"
}

@test "_setup_prompt_api_key: a rejected key is not stored unless confirmed" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 401
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED\n"; }
    printf "sk-bad\nn\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "OpenAI API rejected it."
  refute_output --partial "STORED"
}

@test "_setup_prompt_api_key: strips a leftover bracketed-paste wrapper from the pasted key" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:%s\n" "$2"; }
    printf $"\e[200~sk-real-key\e[201~\n1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "STORED:sk-real-key"
  refute_output --partial "STORED:$(printf '\e[200~')sk-real-key"
}

@test "_setup_prompt_api_key: stores the key when the pasted clipboard ended in a newline" {
  # The newline splits the bracketed-paste wrapper across two reads, so the
  # closing marker lands in the *next* prompt's buffer. Every prompt must
  # scrub it, not just the paste one.
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:%s\n" "$2"; }
    printf $"\e[200~sk-real-key\n\e[201~1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "STORED:sk-real-key"
  refute_output --partial "Not saved"
}

@test "_setup_prompt_api_key: a captured key never consults the clipboard" {
  # The fallback must be reachable ONLY when the terminal delivered nothing.
  # If it ever fires alongside a real capture, an unrelated clipboard value
  # could be probed and stored in place of the key the user actually typed.
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  printf '#!/bin/bash\nprintf "sk-clipboard-value"\n' | write_stub "$stub/pbpaste"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:%s\n" "$2"; }
    printf "sk-typed-key\n1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "STORED:sk-typed-key"
  refute_output --partial "sk-clipboard-value"
  refute_output --partial "Nothing arrived from the terminal"
}

@test "_setup_prompt_api_key: a swallowed paste falls back to the clipboard once confirmed" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  printf '#!/bin/bash\nprintf "sk-clipboard-value"\n' | write_stub "$stub/pbpaste"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:%s\n" "$2"; }
    printf "\ny\n1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Nothing arrived from the terminal"
  assert_output --partial "STORED:sk-clipboard-value"
}

@test "_setup_prompt_api_key: declining the clipboard offer still skips" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  printf '#!/bin/bash\nprintf "sk-clipboard-value"\n' | write_stub "$stub/pbpaste"
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:%s\n" "$2"; }
    printf "\nn\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "Skipped"
  refute_output --partial "STORED"
}

@test "_setup_prompt_api_key: an unverifiable key is not stored unless confirmed" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 503
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED\n"; }
    printf "sk-maybe-good\nn\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "could not verify"
  refute_output --partial "STORED"
}

@test "_setup_prompt_api_key: confirming an unverifiable key still stores it" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 503
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:%s\n" "$2"; }
    printf "sk-offline-key\ny\n1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "STORED:sk-offline-key"
}

@test "_setup_prompt_api_key: strips a trailing carriage return and padding whitespace" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { printf "STORED:[%s]\n" "$2"; }
    printf $"  sk-real-key\r\n1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "STORED:[sk-real-key]"
}

@test "_setup_prompt_api_key: a failed keychain save stores the key nowhere" {
  local stub; stub="$(mktemp -d)"
  _curl_code_stub "$stub" 200
  run bash -c '
    export PATH="'"${stub}"':$PATH"
    source "'"${REPO_ROOT}"'/lib/ai-common.sh"
    source "'"${REPO_ROOT}"'/bin/git-wax"
    store_api_key() { return 1; }
    persist_key_to_rc() { printf "RC\n"; }
    printf "sk-secret-key\n1\n" | _setup_prompt_api_key openai-api openai-api-key OPENAI_API_KEY "OpenAI API"
  '
  rm -rf "$stub"
  assert_success
  assert_output --partial "the key was not stored"
  refute_output --partial "RC"
  refute_output --partial "sk-secret-key"
}
