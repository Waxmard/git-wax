# AGENTS.md — `lib/`

Guidance for AI coding agents working under `lib/`. The repo-wide guide is the root `AGENTS.md`.

Files load through the `lib/ai-common.sh` umbrella (core helpers + `auth`/`discovery`/`config`/`provider`); `lib/setup.sh` is a second umbrella over `setup-edit`/`setup-auth`/`setup-vertex`/`setup-shadow`. Both splits exist to stay under the 800-line cap without changing what a caller sources. `make install` symlinks every `lib/*.sh`.

## `run_provider()` (`provider.sh`)

Takes a tool name (`commit` or `pr`) plus prompt and input, and emits the model's **raw** text. Parsing and formatting happen once, in Python, at the two call sites that consume it (`_commit_cli.py format`, `_pr_repo_cli.py format`) — never add a Bash twin of a parsing rule, since a mirrored rule ships every fix twice and drifts in between.

A provider token may be profile-qualified (`base@profile`): dispatch on the base, but look up account/project config under the full token, which is the config section name.

**Adding an OpenAI-compatible bearer-auth provider**: `openai-api` is the only bearer-auth provider. Another one means a new `case` arm wherever `openai-api` appears (`git grep openai-api lib/`), plus a `GIT_WAX_PROVIDERS` entry, the `README.md` auth table, the header list in `docs/configuration.md` and a `recommended-models.conf` family line. A `case` pattern can't be built from an expanded variable (a `|` inside `$var` is one literal alternative, not alternation), so the arg loops in `bin/git-wax` call `provider_is_valid` instead of listing tokens.

Per-provider notes worth knowing before editing:

- **Every `curl` path** stages its JSON with `_stage_request_body` and posts it with `--data-binary @path`. Never put the payload or body in an argv or env string: Linux caps a single one at 131072 bytes, so a diff well inside `GIT_WAX_MAX_DIFF_BYTES` fails `execve`.
- **`gemini-api`** posts directly to `generativelanguage.googleapis.com` with an API key. Do not route it through a CLI. The key is a URL parameter, so the whole URL goes in a curl config file to keep it out of `ps`. `_post_json` calls curl without `-f` for every provider: a rejected key or bad model id returns a 4xx whose body explains why, and `_api_error_message` surfaces it.
- **`antigravity`** drives the `agy` CLI on a cached Google-account OAuth login — there is no key to probe, so `provider_ready` can only check for the binary. Prompt and input are piped on `stdin` with `-p` omitted (`agy` reads `stdin` and enters print mode only when `-p` is absent; passing `-p` causes `agy` to ignore `stdin`, and `-p @path` is sent literally to the model rather than expanded client-side). `--disable-slash-commands` stops a diff line opening with `/` being read as a slash command. There is deliberately no `--mode plan`: agy ignores it alongside `--disable-slash-commands`, and a one-shot generation has nothing to plan. Its model ids pin reasoning effort (`gemini-3.7-flash-medium`), so `antigravity` is its own family in `recommended-models.conf`. With our flags it can still read absolute paths (probed 2026-09-29, agy 1.2.13: it returned the first line of `/etc/hosts`) and agy has no flag to turn tools off, so a prompt-injected payload can pull local files into the output and send them to Google; the empty cwd only removes the repo.
- **`claude-code`** passes `--max-turns 3`; a cap of 1 aborts a reasoning model with "Reached max turns" before any text is emitted. The prompt replaces the stock one via `--system-prompt`. `CLAUDE_CODE_SAFE_MODE=1` (env, so older CLIs ignore it) stops hooks and plugins injecting text, yet `~/.claude/settings.json` privacy env still loads; `--setting-sources` would drop it.
- **`codex`**: Shell execution is off (`--disable shell_tool --disable unified_exec`); a read-only sandbox alone still lets model-run commands read the whole disk.

## Model discovery (`discovery.sh`)

There is **no hardcoded catalog** — lists come from each provider's own API so new models appear without a git-wax release. Fallback order is in `discover_models`' header. models.dev results are never written to the provider cache. Vertex tries its stale cache before models.dev, which maps it to the public Google and Anthropic lists instead of Vertex's. `antigravity` has no models.dev mapping, because only `agy models` knows its effort-suffixed ids.

Discovery is suggestions-only. `resolve_model` passes an explicit model through verbatim — the provider API is the real validator — falling back to the tool's last saved pick, then `recommended_model`. Discovery never picks a default: catalog order (models.dev is sorted reverse-lexically) says nothing about which id an account can use.

## `options.conf` (`config.sh`)

`list_options` treats a **present** `options.conf` as authoritative: only pinned entries are offered, and an empty `[provider]` section hides that provider. Live discovery feeds the picker **only** when no `options.conf` exists, otherwise enabling a provider with no pins would flood it with every discovered model.

Vertex models are pinned **per project** in `[vertex-<family>@<project>]` sections. The older shared shape (base sections plus a `[vertex] projects =` list) still parses and expands.

## Setup wizard (`setup*.sh`)

`cmd_setup` in `bin/git-wax` is a thin dispatcher; everything else is `_setup_*` here. The flow branches on whether `options.conf` already exists.

**No config → `_setup_fresh`**: `_setup_fast_path` when any provider is ready (it must ask nothing), else `_setup_manual`.

Backing out of the provider pick returns cleanly with nothing written rather than dying — the wizard also auto-launches from `cmd_commit`/`cmd_pr` via `maybe_first_run_setup`, where dying would fail that commit. Auto-launch is gated off by `CI`, `GIT_WAX_NO_SETUP`, and a non-tty stdin/stdout, and only ever reaches the fresh flow.

**Config exists → `_setup_edit_existing`** prints a summary plus an edit menu. Edits go through the surgical `conf_*` editors (`conf_add_section`, `conf_set_section_models`, `conf_set_section_setting`, …) and touch only the targeted section, so comments and vertex settings survive.

Model and project edits are **replace-style**: one multi-select over `current ∪ discovered` with current entries pre-marked, so the gesture is unmarking what to drop. `_setup_multiselect` distinguishes **cancel (2)** from **confirmed-empty (0)** — Esc keeps the current set, while confirming with only the sentinel marked unpins every model, which is otherwise unreachable without deleting the provider. Projects deliberately do *not* honour confirmed-empty: a vertex provider with no project cannot run, so clearing the list means removing vertex.

`provider_ready` mirrors `run_provider`'s preconditions and is memoized per run through `_setup_ready_tag`, since it shells out to keychains and gcloud. Call `_setup_ready_forget` after auth-assist makes a provider ready mid-run.

### Vertex is a single user-facing option

The wizard hides the internal `vertex-gemini` / `vertex-anthropic` split, routing each picked model by id (`claude*` → anthropic, else gemini) and folding both sections into one entry for choosers and summaries.

- Per-project section headers — not a `projects =` key — are the record of which projects are configured (`vertex_section_projects`, which `provider_ready` also counts).
- `_setup_vertex_require_per_project` refuses to edit a config with `project`/`projects` on a base section; such a config still runs, "Reset" converts it, "Remove a provider → Vertex AI" works on any shape, and a first-time project typed in `_setup_vertex_assist` moves any base-section pins into the project's own sections.
- `_setup_pick_vertex_scope` asks one-project-or-all only when more than one is configured. A config with no project anywhere stays on the base sections — vertex resolves its project from the environment at run time and must keep working.

### Auth-assist

`_setup_prompt_api_key` treats an indeterminate probe the same as a rejected one: both ask "Save it anyway?", since an unverifiable key and a corrupted paste look identical and neither may land in the keychain silently. `persist_key_to_rc` writes plaintext, so warn the user first.

**Every interactive wizard prompt goes through `_setup_read VAR PROMPT [silent]`** (`setup.sh`), never a bare `read -rp`.

The clipboard fallback in `_setup_prompt_api_key` fires **only** on an empty capture. A real capture must never consult the clipboard, or an unrelated clipboard value could be stored in place of the user's key (pinned by a test).

Recommended ids are **data, not code**: `recommended-models.conf` (`family = model-id`, resolved via `GIT_WAX_PKG_DIR`) with `recommended_model()` mapping provider → family. Bumping one is a routine data change.
