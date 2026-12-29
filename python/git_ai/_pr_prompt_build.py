from __future__ import annotations

from typing import Literal

from ._git import (
    COMMIT_LOG_PREFIX,
    DEFAULT_RELEASE_CONTEXT,
    derive_diff_stat,
)
from ._instructions import format_repo_guidance

DiffScope = Literal["branch", "since_existing"]
DIFF_SCOPES: tuple[DiffScope, ...] = ("branch", "since_existing")


def _commit_list(log: str, churn_subjects: set[str]) -> str:
    lines: list[str] = []
    for line in log.splitlines():
        if line.startswith(COMMIT_LOG_PREFIX):
            subject = line.removeprefix(COMMIT_LOG_PREFIX)
            refines = subject in churn_subjects
            mark = " (refines earlier work in this PR)" if refines else ""
            lines.append(f"- {subject}{mark}")
        elif line.strip():
            lines.append(f"  {line}")
    return "\n".join(lines)


def build_mr_prompt_input(
    *,
    diff: str,
    commit_log: str | None = None,
    diff_stat: str | None = None,
    release_context: str | None = None,
    existing_pr: str | None = None,
    churn_subjects: set[str] | None = None,
    repo_guidance: str | None = None,
    diff_scope: DiffScope = "since_existing",
) -> tuple[str, str]:
    if diff_scope not in DIFF_SCOPES:
        raise ValueError(f"diff_scope must be one of {DIFF_SCOPES}, got {diff_scope!r}")
    if release_context is None:
        release_context = DEFAULT_RELEASE_CONTEXT
    if diff_stat is None:
        diff_stat = derive_diff_stat(diff)
    if not diff.strip() and not diff_stat.strip():
        raise ValueError("diff and diff_stat are empty")

    prompt_name = "pr-new.txt"
    parts: list[str] = []
    if guidance_block := format_repo_guidance(repo_guidance):
        parts.append(guidance_block)
    parts.append(f"<release_context>{release_context}</release_context>")
    if existing_pr:
        suffix = "" if diff_scope == "branch" else "-incremental"
        prompt_name = f"pr-update{suffix}.txt"
        parts.append(f"<existing_pr>\n{existing_pr}\n</existing_pr>")
    if commits := _commit_list(commit_log or "", churn_subjects or set()):
        parts.append(f"<commit_log>\n{commits}\n</commit_log>")
    parts.append(f"<changed_files>\n{diff_stat}\n</changed_files>")
    parts.append(f"<diff>\n{diff}\n</diff>")
    return prompt_name, "\n\n".join(parts)
