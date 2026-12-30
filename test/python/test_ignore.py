from __future__ import annotations

from pathlib import Path

import pytest
from git_wax._ignore import (
    DEFAULT_EXCLUDES,
    IGNORE_FILENAMES,
    load_ignore_patterns,
    matches_any_pattern,
    resolve_ignore_patterns,
    to_pathspec_args,
)


def test_load_returns_defaults_when_no_ignore_file(tmp_path: Path) -> None:
    patterns = load_ignore_patterns(tmp_path)
    assert patterns == list(DEFAULT_EXCLUDES)


def test_load_without_defaults_drops_lockfiles_keeps_user_patterns(
    tmp_path: Path,
) -> None:
    (tmp_path / IGNORE_FILENAMES[0]).write_text("build/dist.js\n", encoding="utf-8")
    patterns = load_ignore_patterns(tmp_path, include_defaults=False)
    assert "package-lock.json" not in patterns
    assert patterns == ["build/dist.js"]


def test_load_appends_extra_patterns(tmp_path: Path) -> None:
    (tmp_path / IGNORE_FILENAMES[0]).write_text(
        "# comment line\n\nbuild/dist.js\nfoo/bar.lock\n",
        encoding="utf-8",
    )
    patterns = load_ignore_patterns(tmp_path)
    assert "build/dist.js" in patterns
    assert "foo/bar.lock" in patterns
    assert patterns[: len(DEFAULT_EXCLUDES)] == list(DEFAULT_EXCLUDES)


def test_load_negation_removes_default(tmp_path: Path) -> None:
    (tmp_path / IGNORE_FILENAMES[0]).write_text(
        "!package-lock.json\n", encoding="utf-8"
    )
    patterns = load_ignore_patterns(tmp_path)
    assert "package-lock.json" not in patterns
    assert "yarn.lock" in patterns


def test_load_dedupes(tmp_path: Path) -> None:
    (tmp_path / IGNORE_FILENAMES[0]).write_text(
        "package-lock.json\nfoo.txt\nfoo.txt\n", encoding="utf-8"
    )
    patterns = load_ignore_patterns(tmp_path)
    assert patterns.count("package-lock.json") == 1
    assert patterns.count("foo.txt") == 1


def test_load_ignores_blank_and_comment_lines(tmp_path: Path) -> None:
    (tmp_path / IGNORE_FILENAMES[0]).write_text(
        "\n  \n# only comments\n   # indented comment\nfoo.lock\n",
        encoding="utf-8",
    )
    patterns = load_ignore_patterns(tmp_path)
    assert "foo.lock" in patterns
    assert "# only comments" not in patterns


def test_load_reads_the_old_file_only_when_the_new_one_is_absent(
    tmp_path: Path,
) -> None:
    (tmp_path / ".git-ai-ignore").write_text("old.txt\n", encoding="utf-8")
    assert load_ignore_patterns(tmp_path, include_defaults=False) == ["old.txt"]

    (tmp_path / ".git-wax-ignore").write_text("new.txt\n", encoding="utf-8")
    assert load_ignore_patterns(tmp_path, include_defaults=False) == ["new.txt"]


def test_to_pathspec_args_empty() -> None:
    assert to_pathspec_args(None) == []
    assert to_pathspec_args([]) == []


def test_to_pathspec_args_builds_excludes() -> None:
    args = to_pathspec_args(["package-lock.json", "yarn.lock"])
    assert args == [
        "--",
        ":/",
        ":(top,exclude,glob)**/package-lock.json",
        ":(top,exclude,glob)**/package-lock.json/**",
        ":(top,exclude,glob)**/yarn.lock",
        ":(top,exclude,glob)**/yarn.lock/**",
    ]


def test_to_pathspec_args_normalizes_a_directory_pattern() -> None:
    assert to_pathspec_args(["vendor/"]) == [
        "--",
        ":/",
        ":(top,exclude,glob)**/vendor",
        ":(top,exclude,glob)**/vendor/**",
    ]


def test_to_pathspec_args_ignores_a_leading_slash() -> None:
    assert to_pathspec_args(["/vendor/"]) == to_pathspec_args(["vendor/"])


def test_to_pathspec_args_skips_a_slash_only_pattern() -> None:
    assert to_pathspec_args(["/"]) == []


def test_resolve_ignore_patterns_without_defaults() -> None:
    assert resolve_ignore_patterns(None, include_defaults=False) == []
    assert resolve_ignore_patterns("vendor/\n!vendor/\n", include_defaults=False) == []
    assert resolve_ignore_patterns("dist/\n", include_defaults=False) == ["dist/"]


def test_matches_any_pattern_handles_dotfiles_directories_and_globs() -> None:
    assert matches_any_pattern(".terraform.lock.hcl", [".terraform.lock.hcl"])
    assert matches_any_pattern("./.terraform.lock.hcl", [".terraform.lock.hcl"])
    assert matches_any_pattern("infra/.terraform.lock.hcl", [".terraform.lock.hcl"])
    assert matches_any_pattern("vendor/a.js", ["vendor/"])
    assert matches_any_pattern("src/vendor/nested.js", ["vendor/"])
    assert not matches_any_pattern("vendors/a.js", ["vendor/"])
    assert matches_any_pattern("generated/a.ts", ["generated/**/*.ts"])
    assert matches_any_pattern("generated/sub/b.ts", ["generated/**/*.ts"])
    assert not matches_any_pattern("generated/sub/b.js", ["generated/**/*.ts"])
    assert matches_any_pattern("dist/app.min.js", ["*.min.js"])
    assert not matches_any_pattern("", ["vendor/"])
    assert not matches_any_pattern("a.py", ["/"])


def test_matches_any_pattern_skips_an_invalid_range() -> None:
    assert not matches_any_pattern("a.py", ["[z-a]"])
    assert matches_any_pattern("a.py", ["[z-a]", "*.py"])


@pytest.mark.parametrize(
    ("pattern", "matching", "other"),
    [
        ("_[^g]*.py", "p/_ignore.py", "p/_git.py"),
        ("_[!g]*.py", "p/_ignore.py", "p/_git.py"),
        ("x[!a]y", "xzy", "x/y"),
        (r"app/\[id\]/", "app/[id]/page.tsx", "app/i/page.tsx"),
        (r"a\*b", "a*b", "acb"),
        (r"[\]]x", "]x", "ax"),
        (r"[a\-z]q", "-q", "mq"),
        ("v[[:digit:]]", "v1", "va"),
        ("v[^[:alpha:]_]", "v1", "v_"),
        ("v[[:punct:]]x", "v:x", "v/x"),
    ],
)
def test_matches_any_pattern_follows_git_glob_rules(
    pattern: str, matching: str, other: str
) -> None:
    assert matches_any_pattern(matching, [pattern])
    assert not matches_any_pattern(other, [pattern])
