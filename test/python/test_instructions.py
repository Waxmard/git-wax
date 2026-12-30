from __future__ import annotations

from pathlib import Path

from git_wax._instructions import (
    INSTRUCTIONS_FILENAMES,
    load_repo_instructions,
)


def test_load_returns_none_when_absent(tmp_path: Path) -> None:
    assert load_repo_instructions(tmp_path) is None


def test_load_returns_none_when_empty(tmp_path: Path) -> None:
    (tmp_path / INSTRUCTIONS_FILENAMES[0]).write_text("   \n\n", encoding="utf-8")
    assert load_repo_instructions(tmp_path) is None


def test_load_strips_surrounding_whitespace(tmp_path: Path) -> None:
    (tmp_path / INSTRUCTIONS_FILENAMES[0]).write_text(
        "\n  Scopes: a, b.\ntag bump = chore.\n\n", encoding="utf-8"
    )
    assert load_repo_instructions(tmp_path) == "Scopes: a, b.\ntag bump = chore."


def test_load_returns_none_when_non_utf8(tmp_path: Path) -> None:
    (tmp_path / INSTRUCTIONS_FILENAMES[0]).write_bytes(b"Scopes: don\x92t crash.")
    assert load_repo_instructions(tmp_path) is None


def test_load_reads_the_old_file_only_when_the_new_one_is_absent(
    tmp_path: Path,
) -> None:
    (tmp_path / ".git-ai-instructions").write_text("Old scopes.\n", encoding="utf-8")
    assert load_repo_instructions(tmp_path) == "Old scopes."

    (tmp_path / ".git-wax-instructions").write_text("New scopes.\n", encoding="utf-8")
    assert load_repo_instructions(tmp_path) == "New scopes."

    (tmp_path / ".git-wax-instructions").write_text("", encoding="utf-8")
    assert load_repo_instructions(tmp_path) is None
