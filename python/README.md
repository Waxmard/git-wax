# waxmard-git-ai

Prompt assembly, response parsing and git helpers for LLM-written commit messages and PR descriptions. The package never calls a model: you pass its prompts to whichever LLM you use. The `git-wax` command is separate; see the [main README](https://github.com/Waxmard/git-wax#readme).

## Install

```bash
pip install waxmard-git-ai
# or: uv add waxmard-git-ai
```

## Commit messages

Pass a diff, send the two prompts to your LLM, and parse the answer:

```python
import git_ai

system, user = git_ai.build_commit_prompt(diff_text)
raw = my_llm(system, user)  # your call: SDK, agent framework, REST, etc.
commit_msg = git_ai.parse_commit_response(raw)
```

`diff_stat=` is optional and normally derived from `diff_text`. Supply it when you leave out a large generated patch on purpose; an empty diff is still valid when the stat lists the changed files.

`parse_commit_response` only parses: it removes code fences, the `===COMMIT===` marker and agent trailers. The two formatting rules the `git-wax` command applies are separate calls, so you opt into them. `enforce_subject_limit` returns a `SubjectTrim` instead of a string so you can warn when a subject has no clean place to cut.

```python
msg = git_ai.wrap_commit_body(commit_msg)  # hard-wrap prose at BODY_WRAP_WIDTH (72)
trim = git_ai.enforce_subject_limit(msg)  # cut the subject to SUBJECT_LIMIT (70)
commit_msg = trim.message
if trim.over_limit:
    warn(f"subject is {trim.subject_length} chars with no clean clause break")
elif trim.dropped:
    warn(f'trimmed: dropped "{trim.dropped}"')
```

## PR descriptions

This example needs no local checkout. The commits and file patches can come from the GitHub or GitLab API:

```python
import git_ai

log = git_ai.format_commit_log((c.title, c.message) for c in mr_commits)
diff = git_ai.format_file_diffs((f.old_path, f.new_path, f.diff) for f in mr_files)
existing = f"{mr.title}\n\n{mr.description}" if mr.description else None
system, user = git_ai.build_mr_prompt(
    diff=diff,
    commit_log=log,
    existing_pr=existing,
    diff_scope="branch",  # diff and log span the whole MR
)
raw = my_llm(system, user)
pr_text = git_ai.parse_mr_response(raw, existing_pr=existing)

# Optional: render a compact ~ / + / - delta against the prior PR
delta = git_ai.render_pr_diff(existing or "", pr_text, color=False) or None
```

`diff_stat` and `release_context` are optional. Without them, the diff stat is derived from the diff, and the prompt says no release tags were found. As with commit prompts, a supplied stat lets you leave out the diff. Both prompt builders reduce any single file's patch over 50 KB to its diff-stat entry.

Hosting APIs return per-file patches without `diff --git` headers. Build `diff` with `format_file_diffs`: raw patches without those headers produce an empty diff stat and bypass the 50 KB cap.

To also apply `.git-ai-ignore` and the lockfile rules, use `diff, diff_stat = git_ai.prepare_file_diffs(files, ignore_text=...)`. It takes the same `(old_path, new_path, patch)` tuples and the text of the repo's `.git-ai-ignore`, and returns two empty strings when every file is ignored.

Passing `existing_pr` to `parse_mr_response` keeps issue and MR references the author already wrote (such as `Closes #107`) linked. Any other bare `#N` or `!N` is neutralized so the platform does not auto-link it.

`diff_scope` matters only alongside `existing_pr`. It declares what `diff` and `commit_log` cover:

- `"branch"`: they cover the whole branch. The model revises the existing text, keeps facts only the author could know, and removes claims the branch no longer supports. Never declare it with a partial diff: the model then deletes everything `existing_pr` covers but the diff omits.
- `"since_existing"` (the default): they cover only the work added since `existing_pr` was written. The worst outcome is a stale sentence left in place.

These calls keep no state between runs. For remote use, send the whole MR with `diff_scope="branch"`. To send only new commits instead, store the PR text and the last head SHA yourself, fetch the diff and log since that SHA, and pass them with `existing_pr=...` and `diff_scope="since_existing"`.

Model selection, retries, auth and error handling are up to you, inside `my_llm`.

## Working from a local checkout

These calls read the staged diff, or `base..HEAD`, from a repo on disk:

```python
import git_ai

# Commit message from staged changes, repo guidance, and branch context
system, user = git_ai.build_repo_commit_prompt(".")
commit_msg = git_ai.parse_commit_response(my_llm(system, user))

# PR description with incremental cache reuse
ctx = git_ai.prepare_repo_pr_context(".", base_branch="main")
if ctx.no_changes:
    pr_text = ctx.existing_pr  # HEAD unchanged, reuse cached PR
else:
    system, user = git_ai.build_mr_prompt(
        diff=ctx.diff,
        commit_log=ctx.commit_log,
        diff_stat=ctx.diff_stat,
        release_context=ctx.release_context,
        existing_pr=ctx.existing_pr,
        churn_subjects=set(ctx.churn_subjects),
        repo_guidance=git_ai.load_repo_instructions("."),
        diff_scope=ctx.diff_scope,
    )
    pr_text = git_ai.parse_mr_response(my_llm(system, user))
    if ctx.current_branch:
        git_ai.save_cached_pr(
            git_ai.get_git_dir("."),
            ctx.current_branch,
            "main",
            pr_text,
            ctx.head_sha,
            ctx.content_id,
        )
```

`prepare_repo_pr_context` reuses drafts saved in `.git/pr-cache/`:

- It sets `no_changes=True` when `HEAD` matches the cached SHA, so you can skip the LLM. It does the same when a rebase, an amend or a merge of the base branch left `ctx.content_id` unchanged. That ID is a fingerprint of the branch's diff and commit messages.
- Otherwise it narrows `diff` and `commit_log` to the commits after the last generated `HEAD` when it can. `ctx.diff_scope` reports which it did; pass it straight to `build_mr_prompt`.
- `fresh=True` bypasses the cache for one call.
- `previous_head_sha=` overrides the cached starting commit.

To also get a short branch name, call `git_ai.parse_mr_response_with_branch(raw, existing_pr=existing)`. It returns `.text` (what `parse_mr_response` returns for the same arguments) and `.branch_name`. Pass the name to `save_cached_pr(..., suggested_branch=...)`, and `prepare_repo_pr_context` returns it as `ctx.suggested_branch` on cache hits. Saving without it clears the stored name.

## Async and agent frameworks

The prompt builders are pure functions, so any kind of LLM call works. Pass `system` and `user` to whatever your SDK expects: Anthropic's `system=` and `messages=`, an OpenAI or Gemini message list, or an ADK agent's `instruction` and input. This example uses the async Anthropic client:

```python
import git_ai
from anthropic import AsyncAnthropic

client = AsyncAnthropic()


async def commit_msg(diff: str) -> str:
    system, user = git_ai.build_commit_prompt(diff)
    resp = await client.messages.create(
        model="claude-sonnet-4-6",
        max_tokens=1024,
        system=system,
        messages=[{"role": "user", "content": user}],
    )
    return git_ai.parse_commit_response(resp.content[0].text)
```

## Ignore files and repo guidance

`get_staged_diff`, `get_diff` and `get_diff_stat` load `.git-ai-ignore` and apply the built-in lockfile defaults when `exclude_patterns` is omitted. Pass `exclude_patterns=[]` to turn off all filtering. The [main README](https://github.com/Waxmard/git-wax#skip-noisy-files-git-ai-ignore) covers the pattern syntax.

`load_repo_instructions(repo_path)` returns the trimmed text of `.git-ai-instructions`, or `None`. `build_commit_prompt` and `build_mr_prompt` accept it as `repo_guidance=`.
