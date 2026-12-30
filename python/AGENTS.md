# AGENTS.md — `python/`

Guidance for AI coding agents working under `python/`. The repo-wide guide is the root `AGENTS.md`; the Bash side is `lib/AGENTS.md`.

## Package internals

Provider-agnostic and BYO-LLM: the package owns prompt assembly, diff-stat derivation, fence-stripping, and `.git/pr-cache` management, and never calls an LLM itself. `build_commit_prompt` / `build_repo_commit_prompt` / `build_mr_prompt` produce `(system_prompt, user_input)`; callers run their own LLM, then feed the response through `parse_commit_response` / `parse_mr_response`. `__init__.py`'s `__all__` is the authoritative public surface. Zero LLM SDK dependencies, and stdlib-only for anything the Bash path imports (see the npm contract in the root guide).

`build_mr_prompt`'s `diff_scope` defaults to `"since_existing"` because the destructive choice must be opted into: told that a partial diff is the whole branch, the model deletes the work `existing_pr` describes but the diff omits. The docstring holds the full contract.

`parse_commit_response` only parses. Keep `wrap_commit_body` and `enforce_subject_limit` as separate exported calls: `enforce_subject_limit` returns a `SubjectTrim`, so folding it in would break the parser's `str` return or swallow the note.

`_git_branch.py` imports from `_git.py`, never the reverse.

## Shell bridges

The Bash CLI reaches this package through `_commit_cli.py` (`build-prompt`, `format`), `_pr_repo_cli.py` (`prepare`, `format`, `save-cache`), and `_pr_render.py`. `_commit_cli.py build-prompt` puts the user input on stdout and the system prompt in `--prompt-file`; `_pr_repo_cli.py prepare` emits shell-quoted `KEY=VALUE` lines that include `PROMPT` and `INPUT`. The shell never assembles a prompt itself. `format` puts the finished message on stdout, the subject-trim note in `--note-file`, and empty stdout means an empty model response the shell reports with the provider's name.

## Prompts and response parsing

Runtime prompts live in `git_wax/prompts/*.txt` and are loaded in `_generate.py` from `_PROMPTS_DIR`. All are generated; edit `prompts/src/` (see the root guide).

Every PR prompt receives `<diff>` plus the commits as a plain list in `<commit_log>`. The list supplies the reasons; commit messages and file stats alone cannot reveal incompatible interface changes. Breaking changes receive `(breaking)` beside the affected change and an automatic `!` on the selected title type. Incremental updates preserve breaking annotations for earlier work outside the supplied diff.

Shared wording lives once in `prompts/src/partials/`. Tune wording in `style.txt` first. Includes expand one level only, so a partial cannot include another. `pr-update.txt` renders twice through `{{ var:<name> }}`, so each `diff_scope` gets a prompt stating one unambiguous truth instead of a conditional. Never add a "do not edit" banner: the files go to the LLM verbatim, and the staleness gate catches hand edits.

Parsing:

- Answers are wrapped in `===TITLE===` / `===BRANCH===` / `===BODY===` / `===END===` (PR) or `===COMMIT===` / `===END===` (commit) markers. Each parser falls back to usable text when the markers are missing.
- Both also run `_drop_trailing_noise`, stripping trailing `Co-Authored-By:` / `Generated with [...]` lines and stray `===WORD===` sentinels. Agent CLIs carry their own system prompt telling them to sign their work, and that outranks the git-wax prompt, so the trailer is removed after the fact rather than argued with. A response that is *only* trailers passes through untouched.

## Deterministic formatting

A prompt alone cannot guarantee either rule, so both are enforced in `_generate.py`.

**Subject length** is capped at `SUBJECT_LIMIT` (see `enforce_subject_limit`). Every cut or over-long subject must surface to the author, as a comment line in the editor buffer or on stderr.

**Body wrapping** (`wrap_commit_body`) leaves structured lines alone, and a token longer than the width overflows so URLs and paths survive. The trailer exemption applies to the **final** paragraph only: git reads trailers from the last block, while mid-body prose routinely opens `Verified: …` and should still wrap.

**Reference neutralization** (`neutralize_references`, PR path only) puts a U+200B between a bare `#` / `!` and its number, because `parse_mr_response` output is pasted into a platform that auto-links `#6` / `!42` to unrelated issues and merge requests — a commit subject quoted in the title (`Mudkip's Marsh Pit #6`) silently gains bogus cross-references, and GitLab links them in titles too. The split is invisible, so the rendered text is unchanged, and it is idempotent. Fenced and four-space-indented code blocks, inline code spans (`_code_span_close`, the same CommonMark same-length-run rule as `_clause_break_positions`), explicit markdown links, bare URLs, and single-line HTML comments are copied verbatim: there the reference is literal content or a deliberate target. A pure-digit six-digit hex color is indistinguishable from an issue reference and is neutralized too. References already in the `existing_pr` passed to `parse_mr_response` stay linked. `_cmd_prepare` applies the same pass to a **cached** `existing_pr`, which may predate it.

## Repo-local inputs

**`_ignore.py`** reads `.git-wax-ignore`. Patterns are **git pathspec globs, not gitignore syntax**. `to_pathspec_args` emits two specs per pattern, `**/<p>` and `**/<p>/**`: under `glob` magic a bare `**/vendor` matches only a *file* named `vendor`, so `vendor/` would silently exclude nothing. `matches_any_pattern` applies the same patterns to paths passed as data, without git, so it must keep matching what git matches; check a change against `git ls-files ':(top,glob)**/<p>'`.

A post-exclude size guard (`GIT_WAX_MAX_DIFF_BYTES`, default `900000`) hard-fails with a "Largest changed files" hint when input would exceed a provider's input cap (Codex's is 1 MiB).

## Branch-aware commit prefixes

`resolve_commit_base` finds the branch's base locally (its docstring lists the order). The prompt uses branch context **only** to disambiguate the prefix when the staged diff alone is ambiguous; per-commit types are preserved.

`_nearest_fork_parent` finds HEAD's first-parent fork point (the nearest first-parent commit any other branch contains) and picks among the branches containing it by `(commits-behind, name-rank)`, so the base is found by ancestry rather than by name — `main`/`master`/`dev` plus `release/*`, `staging`, and stacked parent branches all work. A side branch merged into HEAD is dropped unless its merge-base with HEAD is still the fork point; the default and conventional primary branches skip that check, because syncing one into HEAD advances its merge-base. Needs git >= 2.41; older git finds no fork parent.

## PR caching

`git-wax pr` caches per `(branch, base)` in `.git/pr-cache/<key>/` (`last-output`, `last-head-sha`, `last-content-id`, `suggested-branch`, `branch-name`).

With new commits since the cache, the cached text is fed to the update-prompt variant so existing wording is preserved. `prepare_repo_pr_context` derives `diff_scope` from `input_base`: when the cached SHA is still an ancestor and the base was not merged in since, `<diff>` and `<commit_log>` cover only `cached_sha..HEAD` and the `-incremental` prompt tells the model `<existing_pr>` is the only record of the earlier work. The plain `"branch"` variant is for paths that re-describe the whole branch, and is the only one allowed to prune content the branch no longer contains.

**Rewritten history (rebase / amend / force-push)** makes the cached SHA a non-ancestor, so the branch is re-described from the full three-dot diff against the base, with the cached text still riding along as `<existing_pr>`. Merging the base branch in takes the same path, because `cached..HEAD` would then include the base's own commits. To keep the common "target moved, branch rebased" case free, `branch_content_id` fingerprints the branch as `sha256(normalized three-dot diff + full commit messages)`. `_normalize_diff_position` drops `index` blob-id lines and blanks the line numbers out of `@@` headers so the id survives a rebase onto a moved base, while the `-U3` context lines and the hunk header's retained section heading keep a change's *position* in the hash — without the heading, the same edit made in two identically-shaped functions hashes the same. Messages are in the fingerprint so a reword- or body-only rewrite still regenerates.

A rewrite whose fingerprint matches `last-content-id` short-circuits to `no_changes=True`. Hashing the net diff rather than a per-commit `git patch-id` set is deliberate: `patch-id` ignores whitespace (an indentation-only edit would read as unchanged) and `--no-merges` would hide a merge's conflict resolution. That path re-stamps the cache onto the rewritten HEAD before returning, or every later run would re-fingerprint the whole branch and re-warn instead of taking the cheap exact-SHA path. A base branch replaced with unrelated history is a different case: no merge-base, which is a hard error naming force-push as the likely cause.

**Pruning** is best-effort: an unreadable branch list skips it instead of deleting on unknown. `save_cached_pr` never prunes, so a caller can cache a branch with no local ref.

**Refinement folding**: a follow-up commit that only touches code added earlier in the same branch is invisible in the net diff. `get_branch_churn_subjects` finds these, and `<commit_log>` marks them `(refines earlier work in this PR)` so the model folds them in.
