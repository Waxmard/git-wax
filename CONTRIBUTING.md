# Contributing to git-wax

Thanks for helping improve git-wax. This guide covers local setup, the dev loop, and how changes get reviewed and released. For the architecture and module map, see the agent guides: [`lib/AGENTS.md`](lib/AGENTS.md) (Bash internals), [`python/AGENTS.md`](python/AGENTS.md) (package internals) and [`test/AGENTS.md`](test/AGENTS.md) (suites and gaps).

## Prerequisites

Tool versions are pinned with [mise](https://mise.jdx.dev/) (`mise.toml`) — node, uv, lefthook, and shellcheck. After cloning:

```bash
mise install        # install the pinned toolchain (mise auto-activates on cd)
make install        # symlink git-wax into ~/.local/bin (edits are live) + install hooks
make sync           # uv sync — install Python dev deps
```

`make install` symlinks the scripts, so your edits to `bin/`, `lib/`, and `python/` take effect immediately — no reinstall between changes. If `which git-wax` doesn't resolve to `~/.local/bin/git-wax`, an older install is shadowing it on PATH; `make install` warns when it detects this, and `git-wax setup` offers to remove a stale `@waxmard/git-wax` npm global.

## Development commands

```bash
make install        # Symlink tools to ~/.local/bin and ~/.local/lib (edits are live)
make uninstall      # Remove symlinks
make hooks          # Install git hooks via lefthook (also run by make install)
make lint           # Run shellcheck on all scripts
make test           # Run BATS unit tests (installs deps via npm ci if needed)

# Python package (uv-managed)
make sync           # uv sync — install Python deps
make py-lint        # ruff check python/ + test/python
make py-format      # ruff --fix + ruff format (python/ + test/python)
make py-type-check  # mypy python/git_ai test/python
make py-test        # uv run pytest

# Smoke tests (require a real provider CLI or API key)
git-wax commit gemini-api      # After git add, generates commit message
git-wax pr codex --base main   # Generates PR title/body against base branch
git-wax pr codex --fresh       # Bypass per-branch PR cache
```

## Project layout

- **`bin/git-wax`** — the CLI entry point; command logic lives here as shell functions, except `pull-all` (`lib/pull-all.sh`).
- **`lib/ai-common.sh`** — shared shell helpers: core helpers, plus the auth/discovery/config/provider split.
- **`python/git_ai/`** — the provider-agnostic `waxmard-git-ai` Python package (prompt assembly, git helpers, PR cache). Zero LLM SDK dependencies. The PyPI wheel is the library only; the CLI ships through npm and Homebrew. See [`python/AGENTS.md`](python/AGENTS.md) for package internals.
- **`AGENTS.md`** — the agent guide at each level (root, `lib/`, `python/`, `test/`).
- **`test/bin/`, `test/lib/`** — BATS tests. **`test/python/`** — pytest.

See [`lib/AGENTS.md`](lib/AGENTS.md) for the setup-wizard internals and [`python/AGENTS.md`](python/AGENTS.md) for PR caching and the branch-aware commit-prefix logic.

## Making a change

1. **Branch off `dev`** (the default branch). PRs target `dev`; `main` is release-only.
2. **Write code that matches the surrounding style** — `#!/bin/bash`, POSIX-leaning Bash, two-space indent, `snake_case` functions, `UPPERCASE` constants, fail-fast (`die`, `set -o pipefail`). Python is ruff-formatted with strict mypy.
3. **Add tests.** New shell helpers get a `.bats` file in `test/bin/` or `test/lib/`; new Python gets a `test_*.py` in `test/python/`. Functions that need a live provider or real LLM call are intentionally left uncovered — see [`test/AGENTS.md`](test/AGENTS.md#intentionally-not-covered).
4. **Update docs if behavior changed** — `README.md` for user-facing behavior, the relevant `AGENTS.md` for internals.
5. **Run the full local gate** (mirrors CI):

   ```bash
   bash -n bin/git-wax lib/ai-common.sh   # shell syntax
   shellcheck -x lib/*.sh && shellcheck -x bin/*   # shell lint
   npm test                                         # BATS
   uv run pytest                                    # pytest
   make py-lint && make py-type-check               # ruff + mypy
   make prompts-check                               # generated prompts not stale
   ```

   Most of this also runs automatically as a pre-commit hook via [lefthook](https://github.com/evilmartians/lefthook) (installed by `make install` / `make hooks`).

## Commits & pull requests

- **Conventional Commits are required** (`feat:`, `fix:`, `chore:`, `docs:`, `refactor:`, `perf:`, `test:`, …). Releases are automated by release-please, which derives the version and changelog from commit types — a non-conforming message breaks the release.
- Open PRs against `dev`, not `main`. Keep each PR focused; a green CI run is expected before review.
- CI runs on every push and PR: BATS and the npm-pack smoke (`test.yml`), ShellCheck (`shellcheck.yml`), ruff + mypy + pytest + wheel smoke (`python.yml`), generated-prompt freshness (`prompts.yml`), the line cap and doc budgets (`line-limit.yml`), and a security scan (semgrep + trivy, `security.yml`).

## Releases

Releases are fully automated — **you do not tag or publish manually.** Day-to-day work merges into `dev`. When `dev` is promoted to `main`, release-please (which targets `main`) opens a release PR derived from the conventional commits; merging that PR tags the version. A `v*` tag publishes npm (`@waxmard/git-wax`) and the Homebrew tap; a separate `waxmard-git-ai-v*` tag publishes PyPI (`waxmard-git-ai`) when `python/` changed.
