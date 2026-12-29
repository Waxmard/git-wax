#!/usr/bin/env bats
load '../helpers/common'

setup() {
  load_bats_libs
  source "${REPO_ROOT}/lib/ai-common.sh"
  local p
  for p in "${GIT_WAX_PROVIDERS[@]}"; do
    if [[ $p == vertex ]]; then printf '%s\n' vertex-gemini vertex-anthropic; else printf '%s\n' "$p"; fi
  done | sort >"${BATS_TEST_TMPDIR}/want"
}

assert_lists_providers() {
  sort >"${BATS_TEST_TMPDIR}/got"
  run diff "${BATS_TEST_TMPDIR}/want" "${BATS_TEST_TMPDIR}/got"
  [ "$status" -eq 0 ] || fail "$1 provider list is out of sync with GIT_WAX_PROVIDERS in lib/auth.sh (< missing, > unknown):
$output"
}

@test "docs/configuration.md: [provider] headers list matches GIT_WAX_PROVIDERS" {
  grep -m1 'headers must be one of:' "${REPO_ROOT}/docs/configuration.md" |
    sed 's/.*one of://; s/\. Unknown.*//' | grep -o '`[^`]*`' | tr -d '`' |
    assert_lists_providers docs/configuration.md
}

@test "examples/options.conf: Valid providers list matches GIT_WAX_PROVIDERS" {
  sed -n '/^# Valid providers:/,/Unknown providers/p' "${REPO_ROOT}/examples/options.conf" |
    sed 's/^# *//; s/Valid providers://; s/Unknown providers.*//' | tr ', .' '\n\n\n' | grep . |
    assert_lists_providers examples/options.conf
}
