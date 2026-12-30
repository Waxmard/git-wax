# git-wax

Git workflow tools, mostly LLM-powered. `git-wax` writes Conventional Commits messages from your staged changes and PR descriptions from your branch, using the LLM provider you choose. It also includes [`pull-all`](#pull-all), which updates every repo under a directory and uses no LLM.

## Install

```bash
npm install -g @waxmard/git-wax
# or: brew install waxmard/tap/git-wax
# or: mise use -g npm:@waxmard/git-wax
```

`pip install git-wax` installs only the [Python library](https://github.com/Waxmard/git-wax/blob/main/python/README.md), not the command. To work on git-wax itself, see [`CONTRIBUTING.md`](CONTRIBUTING.md).

## Quickstart

```bash
git-wax setup            # detect your providers, sign in, and save a config

git add -A
git-wax commit           # open the message in your editor: save to commit, quit without saving to cancel
git-wax pr --base main   # print a PR title and body for the current branch
```

`commit` and `pr` start the setup wizard themselves if nothing is configured. After that they open an [fzf](https://github.com/junegunn/fzf) picker with your most recent choice first. To skip the picker, name a provider: `git-wax commit gemini-api`.

When its output is piped or captured, `git-wax commit` prints the message instead of committing, and both commands reuse your last choice instead of opening the picker.

## Auth methods

You need at least one. `git-wax setup` shows which are ready and helps you sign in.

| Auth method | Needs | Credentials |
|-------------|-------|-------------|
| `gemini-api` | `curl`, `python3` | `GEMINI_API_KEY` or system keychain |
| `anthropic-api` | `curl`, `python3` | `ANTHROPIC_API_KEY` or system keychain |
| `openai-api` | `curl`, `python3` | `OPENAI_API_KEY` or system keychain |
| `vertex-gemini` | `curl`, `python3`, `gcloud` | Google ADC or gcloud login |
| `vertex-anthropic` | `curl`, `python3`, `gcloud` | Google ADC or gcloud login |
| `claude-code` | [Claude Code CLI](https://claude.ai/code) | Claude Code session |
| `codex` | [Codex CLI](https://github.com/openai/codex) | Codex session |
| `antigravity` | [Antigravity CLI](https://antigravity.google) (`agy`) | Google account signed in to `agy` |

- For `antigravity`, run `agy` once to sign in before using it here. Google's terms [allow running `agy` from another tool](https://antigravity.google/docs/faq).
- Vertex AI support covers Gemini and Anthropic models only.
- `openai-api` works with any OpenAI-compatible host through `base_url`.

To edit the config by hand, block a provider in some directories, or use several GCP accounts, see [Manual configuration](https://github.com/Waxmard/git-wax/blob/main/docs/configuration.md).

## Commands

### setup

```bash
git-wax setup
```

The first run enables every provider you can already use, picks a recommended model for each, and shows the result. Press `Enter` to finish. If nothing is ready, it asks you to choose.

Later runs let you add or remove providers, change models or Vertex AI projects, block a provider in some directories, or reset. Each edit leaves the rest of your config file alone.

- `GIT_WAX_NO_SETUP=1` stops the wizard from starting by itself.
- `GIT_WAX_NO_SETUP_FAST=1` skips detection and opens the full picker.

### commit

```bash
git-wax commit [auth-method] [model-id] [--base <branch>]
git-wax commit last   # reuse the previous message
```

Writes a message from `git diff --staged`, with a body when the change needs one. In a terminal it also copies the message to your clipboard. `--base` names the branch yours started from, when git-wax can't work it out.

### pr

```bash
git-wax pr [auth-method] [model-id] [--base <branch>] [--fresh] [--from-sha <commit>] [--branch-file <path>]
```

`git-wax mr` is the same command. It writes a title and a short Markdown body from the branch's commits and diff, and in a terminal copies them to your clipboard.

- `--base` sets the base branch. The default is the remote's default branch, then `main`.
- `--fresh` ignores the saved draft and starts over.
- `--from-sha` regenerates using only the commits after the one you name.
- `--branch-file` also writes a suggested branch name (`<type>/<slug>`, at most 35 characters) to a file.

git-wax saves each draft under `.git/pr-cache/` and refines it on the next run. If the branch's content hasn't changed, even after a rebase or amend, it reuses the draft without calling the LLM. Until you push, it also suggests a branch name; renaming the branch to it before your next commit keeps the draft.

### pull-all

```bash
git-wax pull-all [depth]   # depth defaults to 4
```

Fetches and fast-forwards every git repo under the current directory.

- Repos with uncommitted changes are skipped, and listed at the end with any failures.
- A branch that was never pushed is left alone.
- A branch already merged into the default branch, squash merges included, is switched to the default branch. You are asked before the local branch is deleted. Detecting squash merges needs git 2.38 or later.
- If a branch was deleted on the remote without being merged, you are asked before switching.
- Answer questions with `y`, `N`, `a` (yes to all) or `q` (no to all).

Set these per repo with `git config`:

| Setting | Effect |
|---|---|
| `git-wax.pullIgnore true` | Skip the repo |
| `git-wax.pullBranch <name>` | Use this as the default branch |
| `git-wax.pullCmd '<command>'` | Run this instead of the fast-forward |

Set `GIT_WAX_PULL_REPORT=<file>` to write one `dirty<TAB>name (branch)` or `failed<TAB>name (branch)` line per skipped or failed repo.

### options, providers and models

These list what you can choose, most recently used first, for scripts and custom pickers.

```bash
git-wax options [commit|pr]                # provider:model|label lines
git-wax providers [commit|pr]
git-wax models <auth-method> [commit|pr]
```

`commit` and `pr` accept a `provider:model` value directly. Set `GIT_WAX_NO_FZF=1` to turn the picker off.

## Skip noisy files (`.git-wax-ignore`)

Add a `.git-wax-ignore` file at the repo root to keep files out of the prompt:

```
build/dist.js
generated/**/*.ts
vendor/

# Keep this lockfile's diff even when lockfiles total over 25 KB
!package-lock.json
```

Patterns are git pathspec globs, **not `.gitignore` syntax**. Each one matches at any depth, a leading `/` does not anchor it to the root, and a directory name covers everything beneath it. `!` only cancels a built-in default or an identical earlier line.

Some large diffs are cut down for you:

- Lockfiles over 25 KB in total are sent as a diff stat only ([built-in list](https://github.com/Waxmard/git-wax/blob/main/python/git_wax/default-excludes.txt)).
- Any single file's patch over 50 KB is sent as a diff stat only.
- If the rest is still over 900,000 bytes, git-wax stops and names the largest files. Change the limit with `GIT_WAX_MAX_DIFF_BYTES`; `0` turns it off.

## Teach it your repo's conventions (`.git-wax-instructions`)

Add a `.git-wax-instructions` file at the repo root to set commit types and scopes. It goes into both prompts and overrides the built-in rules. Start with who uses what the repo produces, because that decides what counts as a `feat`:

```
User POV: the running app a deploy serves. "User-facing" = what changes for someone using it.

- Bumping an image tag to ship the same app's next build → chore
- A brand-new deployed service, or a capability its users gain → feat
```

## Lazygit

This needs [fzf](https://github.com/junegunn/fzf). Add it to `~/.config/lazygit/config.yml`, then press `<c-g>` in the files panel to pick a model and commit:

```yaml
customCommands:
  - key: "<c-g>"
    description: "AI commit message (git-wax + fzf)"
    context: "files"
    command: |
      choice=$(git-wax options commit | fzf --delimiter='|' --with-nth=2 --no-sort --tiebreak=index --prompt='git-wax> ') || exit 0
      git commit -m "$(git-wax commit "${choice%%|*}")" --edit
    output: terminal
```

## Upgrading from git-ai

- The command and npm package are now `git-wax` and `@waxmard/git-wax`. Remove the old package with `npm rm -g @waxmard/git-ai`.
- The Python package is now `git-wax` (`import git_wax`) and installs no command. `waxmard-git-ai` gets no more releases.
- `~/.config/git-ai` moves to `~/.config/git-wax` automatically on the first run.
- Rename `GIT_AI_*` environment variables to `GIT_WAX_*`. `GIT_AI_MAX_DIFF_BYTES` and `GIT_AI_COMMIT_BASE` still work.
- Global `pull-all` settings move to `git-wax.*` automatically. Per-repo settings need `git config --rename-section git-ai git-wax` in each repo that set them.
- Rename `.git-ai-ignore` and `.git-ai-instructions` to `.git-wax-ignore` and `.git-wax-instructions`. The old names are read when the new file is absent.
- The `aigit` alias is gone.
