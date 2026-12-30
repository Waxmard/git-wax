# AGENTS.md

Guidance for AI coding agents working in this repository. The detail lives beside the code: **`lib/AGENTS.md`** (Bash internals — providers, discovery, config, setup wizard), **`python/AGENTS.md`** (package internals, response formatting, PR caching), **`test/AGENTS.md`** (suites and deliberate gaps).

## Overview

git-wax generates commit messages and PR titles/bodies (`git-wax commit`, `git-wax pr`) using whichever LLM provider you configure, via its CLI or API. The Bash CLI needs nothing at runtime beyond system binaries, `python3`, and provider CLIs.

Python backs response formatting, model discovery, and every provider API call. Invoke it as `"${GIT_WAX_PYTHON:-python3}"`, never bare `python3` — `require_python` accepts that override, so a bare call breaks setups where `python3` is not on `PATH`.

## Commands

```bash
make install        # Symlink tools into ~/.local (edits are live)
make hooks          # Install git hooks via lefthook (also run by make install)
make lint           # shellcheck all scripts
make test           # BATS unit tests (all; CI runs this)
make test TESTS="test/bin/pull_all.bats"  # only the files covering your change
make line-limit     # Per-file line cap (override with GIT_WAX_LINE_LIMIT)
make prompts-build  # Regenerate the runtime prompts; prompts-check is the CI gate

# Python package (uv-managed)
make sync py-lint py-format py-type-check py-test

# Validation (CI also runs the full BATS suite)
bash -n bin/git-wax lib/ai-common.sh
shellcheck -x lib/*.sh && shellcheck -x bin/*
uv run pytest

# Smoke tests (need a real provider CLI or API key)
git-wax commit gemini-api
git-wax pr codex --base main [--fresh]
```

## Layout

| Path | Owns |
|---|---|
| `bin/git-wax` | Single entry point. Dispatches `commit`, `pr`/`mr`, `pull-all`, `setup`, `providers`, `models`, `options`; holds the `cmd_*` command logic. |
| `lib/ai-common.sh` | Umbrella: core helpers (`die`, `_trim`, `require_python`, diff/ignore helpers, choice-state persistence) plus `source`s `lib/{auth,discovery,config,provider}.sh`. |
| `lib/pull-all.sh` | `pull-all`; no LLM or Python. |
| `lib/setup*.sh` | The `git-wax setup` wizard. `setup.sh` is an umbrella over `setup-edit`/`-auth`/`-vertex`/`-shadow`. |
| `python/git_wax/` | Prompt assembly, response parsing/formatting, `.git/pr-cache`, `.git-wax-ignore`. The PyPI wheel ships only this library. |
| `python/git_wax/prompts/*.txt` | Runtime prompts, all generated from `prompts/src/`. |
| `prompts/src/`, `scripts/` | Prompt templates + the build/check and line-limit gates. |
| `docs/configuration.md` | Hand-edited `options.conf` reference. |
| `python/README.md` | Library docs, and the PyPI page. Use absolute links only. |

Keep command logic in `bin/git-wax` and reusable helpers in `lib/`. `bin/git-wax` sources two umbrellas, `lib/ai-common.sh` and `lib/setup.sh`; source a new helper file from one of them, not from `bin/git-wax`. The exception is a file holding one whole subcommand (`lib/pull-all.sh`), which `bin/git-wax` sources directly.

## Contracts that bite from anywhere

- **`GIT_WAX_PKG_DIR`** resolves every packaged asset (prompts, the `_*_cli.py` bridges, `recommended-models.conf`). Default is the repo-layout sibling `python/git_wax`, so never hardcode a path to one of those assets.
- **npm ships the Python modules.** `package.json`'s `files` whitelist must keep `python/git_wax/*.py`: the Bash CLI shells out to `_commit_cli.py` / `_pr_repo_cli.py` / `_pr_render.py`, and npm has no pip step to supply them. For the same reason `dependencies = []` in `pyproject.toml` is a hard contract — npm installs nothing from PyPI, so any module the Bash path imports must be stdlib-only. The `npm-pack` CI job packs the tarball and drives the bridges from it.
- **Per-file line cap: 800** for hand-written shell and Python, enforced by `scripts/check-line-limit.sh` in lefthook and CI. When a file nears the cap, split it into focused modules using the umbrella pattern so the public source contract is unchanged.
- **Prompts are generated.** Edit the templates under `prompts/src/`, then `make prompts-build`; hand-editing `python/git_wax/prompts/*.txt`, `commit.txt` included, fails the staleness gate.
- **There is no model catalog.** Lists are discovered live from each provider; `recommended-models.conf` holds one default per family, not a catalog. Never hardcode model ids in code.
- Context payloads are wrapped in XML-style tags (`<release_context>`, `<branch>`, `<branch_commits>`, `<branch_diffstat>`, `<diff>`, `<commit_log>`, `<existing_pr>`) so the model can tell sections apart.

## Coding conventions

- `#!/bin/bash`, POSIX-leaning Bash, two-space indent. `snake_case` functions, `UPPERCASE` constants.
- Fail fast: `die "message"`, `set -o pipefail`. Run `shellcheck` before opening a PR.
- Python: ruff (`E,F,I,B,UP,SIM,RUF,PL,S,C90,BLE,C4,RET,PERF,ERA,PGH`, complexity cap 10) and strict mypy. `S603`/`S607` are ignored repo-wide because every `subprocess` call is a trusted list-form `git` invocation.
- Python comments are gated by `scripts/check-comments.py` (lefthook `no-comments`, CI `python.yml`): only `ponytail:`, SPDX and URL-bearing `#` comments pass, `# noqa` / `# type: ignore` never do, and a docstring needs an `ALLOWED_DOCSTRINGS` entry.

## Test coverage

**BATS** (`test/bin/`, `test/lib/`) and **pytest** (`test/python/`) both run in CI on every push and PR. The commit hook runs neither. Locally, run only the `.bats` files covering your change with `make test TESTS="..."`; CI runs the full suite and must pass before merge. Add a `.bats` or `test_*.py` file alongside any new helper. A test that fails after your change is usually encoding a deliberate invariant — find the rationale in the relevant guide before editing the assertion.

After the last edit of a task that changed a file in the Source map of `.agents/skills/verify-git-wax/SKILL.md`, follow that skill once.

## Commits & releases

- Conventional Commits required (`feat:`, `fix:`, `chore:`, …).
- release-please automates releases (`release-please-config.json`) with two independently versioned packages. The CLI (`.`, version in `package.json`) gets every commit and tags `v*`, which publishes npm and the Homebrew tap (`Waxmard/homebrew-tap`, pushed with the `HOMEBREW_TAP_TOKEN` secret; if it is missing or expired the tap job fails after npm has already published). The library (`python`, version in `pyproject.toml`) tags `git-wax-v*`, which publishes PyPI; it releases only when a commit of a visible changelog type touches `python/`, so a `pyproject.toml`-only change does not release it.
- **`internal:`** is the type for work that must not reach the changelog — fixing a `feat:` that is still unreleased, where a "Bug Fixes" line describes a bug no user could hit. It is declared `hidden` in `changelog-sections`, and a hidden type cuts no release. Every visible type does: breaking is major, `feat` is minor, the rest (`fix`, `perf`, `refactor`, `ci`, …) are patch. Note release-please only runs on pushes to `main`, so on a squash merge it is the **PR title** that needs the prefix, not the commit.
- lefthook (`lefthook.yml`) runs shell-lint, line-limit, python (ruff + `dmypy`, serialized to avoid autofix/read races), and prompts. `stage_fixed: true` re-stages ruff-formatted files. Install with `make hooks`.
- Tool versions pinned via mise (`mise.toml`): node, uv, lefthook, shellcheck. Run `mise install` once after cloning.
