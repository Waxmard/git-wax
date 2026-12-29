from __future__ import annotations

from typing import cast

import pytest
from git_ai._pr_prompt_build import DIFF_SCOPES, DiffScope, build_mr_prompt_input

_DIFF = "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -0,0 +1 @@\n+x\n"


def _log(*commits: str) -> str:
    return "".join(f"GITAI_COMMIT {c}\n" for c in commits)


def test_commit_list_keeps_bodies_and_marks_refinements() -> None:
    name, user_input = build_mr_prompt_input(
        diff=_DIFF,
        commit_log=_log(
            "feat: add widget\nwhy it exists\n",
            "fix: patch widget",
            "remove mouse icon",
        ),
        churn_subjects={"fix: patch widget"},
    )
    assert name == "pr-new.txt"
    assert (
        "<commit_log>\n"
        "- feat: add widget\n"
        "  why it exists\n"
        "- fix: patch widget (refines earlier work in this PR)\n"
        "- remove mouse icon\n"
        "</commit_log>"
    ) in user_input


def test_single_commit_with_existing_pr_uses_update_prompt() -> None:
    name, user_input = build_mr_prompt_input(
        diff=_DIFF,
        commit_log=_log("feat: add widget"),
        existing_pr="# Old\n\nbody",
    )
    assert name == "pr-update-incremental.txt"
    assert "<existing_pr>\n# Old\n\nbody\n</existing_pr>" in user_input


def test_update_defaults_to_incremental_scope() -> None:
    name, _ = build_mr_prompt_input(
        diff=_DIFF, commit_log=_log("feat: a"), existing_pr="# Old"
    )
    assert name == "pr-update-incremental.txt"


def test_branch_scope_selects_the_whole_branch_update_prompt() -> None:
    name, _ = build_mr_prompt_input(
        diff=_DIFF, commit_log=_log("feat: a"), existing_pr="# Old", diff_scope="branch"
    )
    assert name == "pr-update.txt"


def test_diff_scope_is_inert_without_an_existing_pr() -> None:
    for scope in DIFF_SCOPES:
        name, _ = build_mr_prompt_input(
            diff=_DIFF, commit_log=_log("feat: a"), diff_scope=scope
        )
        assert name == "pr-new.txt"


def test_unknown_diff_scope_is_rejected() -> None:
    with pytest.raises(ValueError, match="diff_scope must be one of"):
        build_mr_prompt_input(
            diff=_DIFF,
            commit_log=_log("feat: a"),
            diff_scope=cast("DiffScope", "incremental"),
        )


def test_empty_diff_and_stat_are_rejected() -> None:
    with pytest.raises(ValueError, match="diff and diff_stat are empty"):
        build_mr_prompt_input(diff="", commit_log=_log("feat: add widget"))


def test_diff_stat_allows_omitted_diff() -> None:
    name, user_input = build_mr_prompt_input(
        diff="",
        diff_stat="package-lock.json | 4000 ++++",
        commit_log=_log("chore: update dependencies"),
    )

    assert name == "pr-new.txt"
    assert "package-lock.json" in user_input


def test_absent_commit_log_omits_the_tag_entirely() -> None:
    _, user_input = build_mr_prompt_input(diff=_DIFF, existing_pr="# Old")
    assert "<commit_log>" not in user_input
    assert "<changed_files>" in user_input
    assert "<diff>" in user_input


def test_whitespace_only_commit_log_omits_the_tag() -> None:
    _, user_input = build_mr_prompt_input(diff=_DIFF, commit_log="  \n \n")
    assert "<commit_log>" not in user_input
