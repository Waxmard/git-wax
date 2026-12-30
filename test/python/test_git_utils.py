import subprocess
from pathlib import Path
from unittest.mock import Mock, patch

from git_wax import (
    derive_diff_stat,
    format_file_diffs,
    get_branch_churn_subjects,
    get_branch_commit_subjects,
    get_default_branch,
    get_diff,
    get_diff_stat,
    get_git_dir,
    get_staged_diff,
    prepare_file_diffs,
    resolve_commit_base,
)
from git_wax._git import (
    FILE_DIFF_LIMIT_BYTES,
    LOCKFILE_DIFF_LIMIT_BYTES,
    _git_output_fits,
    get_staged_diff_context,
    largest_diff_files,
)
from git_wax._git_branch import (
    _branch_ahead_behind,
    base_warnings,
    branch_cache_dir,
    branch_content_id,
)


def test_format_file_diffs_yields_a_countable_git_diff() -> None:
    diff = format_file_diffs(
        [
            ("a.py", "a.py", "@@ -1 +1,2 @@\n-x\n+y\n+z\n"),
            ("old.py", "new.py", "@@ -1 +1 @@\n-x\n+y"),
            ("empty.txt", "empty.txt", ""),
        ]
    )

    assert "diff --git a/old.py b/new.py\n@@ -1 +1 @@" in diff
    assert [line.split() for line in derive_diff_stat(diff).splitlines()[:3]] == [
        ["a.py", "|", "3", "++-"],
        ["new.py", "|", "2", "+-"],
        ["empty.txt", "|", "0"],
    ]


def test_prepare_file_diffs_includes_small_lockfile() -> None:
    diff, stat = prepare_file_diffs(
        [
            ("a.py", "a.py", "@@ -1 +1 @@\n-old\n+new\n"),
            ("uv.lock", "uv.lock", "@@ -1 +1 @@\n-old\n+new\n"),
        ]
    )
    assert "diff --git a/uv.lock b/uv.lock" in diff
    assert "diff --git a/a.py b/a.py" in diff
    assert "uv.lock" in stat
    assert "a.py" in stat


def test_prepare_file_diffs_omits_large_aggregate_lockfiles_from_diff_only() -> None:
    half = "+" + ("x" * (LOCKFILE_DIFF_LIMIT_BYTES // 2 + 500)) + "\n"
    diff, stat = prepare_file_diffs(
        [
            ("uv.lock", "uv.lock", f"@@ -1 +1 @@\n{half}"),
            (".terraform.lock.hcl", ".terraform.lock.hcl", f"@@ -1 +1 @@\n{half}"),
        ]
    )
    assert diff == ""
    assert "uv.lock" in stat
    assert ".terraform.lock.hcl" in stat


def test_prepare_file_diffs_negation_keeps_large_lockfile_in_diff() -> None:
    big = "+" + ("x" * (LOCKFILE_DIFF_LIMIT_BYTES + 5_000)) + "\n"
    diff, stat = prepare_file_diffs(
        [("package-lock.json", "package-lock.json", f"@@ -1 +1 @@\n{big}")],
        ignore_text="!package-lock.json\n",
    )
    assert "diff --git a/package-lock.json b/package-lock.json" in diff
    assert "package-lock.json" in stat


def test_prepare_file_diffs_drops_user_ignored_and_keeps_dot_directories() -> None:
    diff, stat = prepare_file_diffs(
        [
            ("vendor/a.js", "vendor/a.js", "@@ -1 +1 @@\n+x\n"),
            (
                ".github/workflows/ci.yml",
                ".github/workflows/ci.yml",
                "@@ -1 +1 @@\n+y\n",
            ),
        ],
        ignore_text="vendor/\n",
    )
    assert "vendor/a.js" not in diff
    assert "vendor/a.js" not in stat
    assert ".github/workflows/ci.yml" in diff
    assert ".github/workflows/ci.yml" in stat


def test_prepare_file_diffs_omits_large_non_lockfile_from_diff_only() -> None:
    huge = "+" + ("x" * (FILE_DIFF_LIMIT_BYTES + 1_000)) + "\n"
    diff, stat = prepare_file_diffs(
        [
            ("small.py", "small.py", "@@ -1 +1 @@\n+ok\n"),
            ("huge.json", "huge.json", f"@@ -1 +1 @@\n{huge}"),
        ]
    )
    assert "diff --git a/small.py b/small.py" in diff
    assert "huge.json" not in diff
    assert "huge.json" in stat


def test_prepare_file_diffs_empty_all_ignored_and_deleted_fallback() -> None:
    assert prepare_file_diffs([]) == ("", "")
    assert prepare_file_diffs(
        [("vendor/a.js", "vendor/a.js", "+x")],
        ignore_text="vendor/\n",
    ) == ("", "")
    diff, stat = prepare_file_diffs([("gone.py", "", "@@ -1 +0,0 @@\n-old\n")])
    assert "diff --git a/gone.py b/gone.py" in diff
    assert "gone.py" in stat


def test_git_output_fits_caps_stdout_read() -> None:
    process = Mock()
    process.stdout.read.return_value = b"x" * 11
    process.communicate.return_value = (b"", b"")

    with patch("git_wax._git.subprocess.Popen", return_value=process):
        assert not _git_output_fits(".", 10, "diff")

    process.stdout.read.assert_called_once_with(11)
    process.kill.assert_called_once()


_LARGEST_DIFF = """\
diff --git a/small.txt b/small.txt
--- a/small.txt
+++ b/small.txt
@@ -1 +1,2 @@
-old
+new
+extra
diff --git a/big.json b/big.json
--- a/big.json
+++ b/big.json
@@ -1 +1,5 @@
-x
+a
+b
+c
+d
+e
diff --git a/medium.py b/medium.py
--- a/medium.py
+++ b/medium.py
@@ -1,2 +1,3 @@
-old1
-old2
+new1
+new2
+new3
"""


def test_largest_diff_files_orders_by_total_changes() -> None:
    top = largest_diff_files(_LARGEST_DIFF, n=5)
    assert [p for p, _, _ in top] == ["big.json", "medium.py", "small.txt"]
    assert top[0] == ("big.json", 5, 1)


def test_largest_diff_files_respects_limit() -> None:
    top = largest_diff_files(_LARGEST_DIFF, n=2)
    assert len(top) == 2
    assert top[0][0] == "big.json"


def test_largest_diff_files_empty_input() -> None:
    assert largest_diff_files("") == []


def _init_repo(repo: Path) -> None:
    subprocess.run(["git", "init", "-b", "main", repo], check=True)
    subprocess.run(["git", "config", "user.email", "t@t.com"], cwd=repo, check=True)
    subprocess.run(["git", "config", "user.name", "T"], cwd=repo, check=True)


def _stage_files(repo: Path, files: dict[str, str]) -> None:
    _init_repo(repo)
    for name, content in files.items():
        (repo / name).write_text(content, encoding="utf-8")
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)


def test_get_staged_diff_from_subdirectory_uses_repo_root_diff(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    (repo / "root.txt").write_text("hello\n", encoding="utf-8")
    subprocess.run(["git", "add", "root.txt"], cwd=repo, check=True)

    subdir = repo / "nested"
    subdir.mkdir()

    diff = get_staged_diff(subdir)

    assert "root.txt" in diff
    assert "+hello" in diff


def test_get_staged_diff_excludes_default_lockfiles(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_files(repo, {"package-lock.json": "lock\n", "app.py": "print('hi')\n"})

    diff = get_staged_diff(repo)

    assert "app.py" in diff
    assert "package-lock.json" not in diff


def test_staged_context_includes_small_lockfile_content(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_files(repo, {"uv.lock": 'name = "urllib3"\nversion = "2.6.0"\n'})

    diff, stat = get_staged_diff_context(repo)

    assert 'name = "urllib3"' in diff
    assert "uv.lock" in stat


def test_staged_context_omits_large_lockfile_content(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    content = "x" * (LOCKFILE_DIFF_LIMIT_BYTES + 1)
    _stage_files(repo, {"package-lock.json": content})

    diff, stat = get_staged_diff_context(repo)

    assert diff == ""
    assert "package-lock.json" in stat


def test_staged_context_omits_any_large_file_content(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    content = "x" * (FILE_DIFF_LIMIT_BYTES + 1)
    _stage_files(repo, {"download.json": content, "app.py": "print('hi')\n"})

    diff, stat = get_staged_diff_context(repo)

    assert "download.json" not in diff
    assert "app.py" in diff
    assert "download.json" in stat


def _stage_nested(repo: Path, files: dict[str, str]) -> None:
    _init_repo(repo)
    for name, content in files.items():
        path = repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)


def test_get_staged_diff_excludes_a_directory_pattern(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_nested(
        repo,
        {
            ".git-wax-ignore": "vendor/\n",
            "vendor/dep.js": "vendored\n",
            "src/vendor/nested.js": "also vendored\n",
            "app.py": "print('hi')\n",
        },
    )

    diff = get_staged_diff(repo)

    assert "app.py" in diff
    assert "vendor/dep.js" not in diff
    assert "src/vendor/nested.js" not in diff


def test_get_staged_diff_excludes_a_directory_pattern_without_slash(
    tmp_path: Path,
) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_nested(
        repo,
        {".git-wax-ignore": "dist\n", "dist/out.js": "built\n", "app.py": "x = 1\n"},
    )

    diff = get_staged_diff(repo)

    assert "app.py" in diff
    assert "dist/out.js" not in diff


def test_get_staged_diff_negation_reinstates_a_default(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_nested(
        repo,
        {
            ".git-wax-ignore": "!package-lock.json\n",
            "package-lock.json": "lock\n",
            "app.py": "x = 1\n",
        },
    )

    diff = get_staged_diff(repo)

    assert "app.py" in diff
    assert "package-lock.json" in diff


def test_get_staged_diff_auto_loads_git_ai_ignore(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_files(
        repo,
        {
            ".git-wax-ignore": "secret.txt\n",
            "secret.txt": "shh\n",
            "app.py": "print('hi')\n",
        },
    )

    diff = get_staged_diff(repo)

    assert "b/app.py" in diff
    assert "b/secret.txt" not in diff


def test_get_staged_diff_explicit_empty_list_disables_filtering(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_files(repo, {"package-lock.json": "lock\n", "app.py": "print('hi')\n"})

    diff = get_staged_diff(repo, exclude_patterns=[])

    assert "package-lock.json" in diff
    assert "app.py" in diff


def test_get_staged_diff_from_subdirectory_uses_root_ignore_file(
    tmp_path: Path,
) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _stage_files(
        repo,
        {
            ".git-wax-ignore": "secret.txt\n",
            "secret.txt": "shh\n",
            "app.py": "print('hi')\n",
        },
    )
    subdir = repo / "nested"
    subdir.mkdir()

    diff = get_staged_diff(subdir)

    assert "b/app.py" in diff
    assert "b/secret.txt" not in diff


def _commit_files(repo: Path, files: dict[str, str], message: str) -> None:
    for name, content in files.items():
        (repo / name).write_text(content, encoding="utf-8")
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
    subprocess.run(["git", "commit", "-m", message], cwd=repo, check=True)


def test_get_diff_excludes_default_lockfiles(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _commit_files(
        repo, {"package-lock.json": "lock\n", "app.py": "print('hi')\n"}, "feat"
    )

    diff = get_diff(repo, "HEAD~1", three_dot=False)

    assert "b/app.py" in diff
    assert "package-lock.json" not in diff


def test_get_diff_stat_excludes_default_lockfiles(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _commit_files(
        repo, {"package-lock.json": "lock\n", "app.py": "print('hi')\n"}, "feat"
    )

    stat = get_diff_stat(repo, "HEAD~1", three_dot=False)

    assert "app.py" in stat
    assert "package-lock.json" not in stat


def _checkout(repo: Path, *args: str) -> None:
    subprocess.run(["git", "checkout", *args], cwd=repo, check=True)


def test_get_default_branch_none_without_origin(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(["git", "commit", "--allow-empty", "-m", "i"], cwd=repo, check=True)

    assert get_default_branch(repo) is None


def test_resolve_commit_base_returns_main_on_feature_branch(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"a.py": "1\n"}, "feat: a")
    _commit_files(repo, {"b.py": "2\n"}, "test: b")

    assert resolve_commit_base(repo) == "main"

    subjects = get_branch_commit_subjects(repo, "main")
    assert subjects.splitlines() == ["test: b", "feat: a"]


def test_resolve_commit_base_none_on_base_branch(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"a.py": "1\n"}, "feat: a")

    assert resolve_commit_base(repo) is None


def test_resolve_commit_base_picks_closest_base(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "dev")
    _commit_files(repo, {"d.py": "d\n"}, "feat: dev work")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: feature work")

    assert resolve_commit_base(repo) == "dev"


def test_resolve_commit_base_detects_non_standard_base(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "release/2.0")
    _commit_files(repo, {"r.py": "r\n"}, "feat: release prep")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: feature work")

    assert resolve_commit_base(repo) == "release/2.0"


def test_resolve_commit_base_detects_stacked_parent(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "feature-a")
    _commit_files(repo, {"a.py": "a\n"}, "feat: a")
    _checkout(repo, "-b", "feature-b")
    _commit_files(repo, {"b.py": "b\n"}, "feat: b")

    assert resolve_commit_base(repo) == "feature-a"


def test_branch_refs_name_branches_with_a_same_named_tag(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "release")
    _commit_files(repo, {"a.py": "1\n"}, "feat: a")
    subprocess.run(["git", "tag", "release"], cwd=repo, check=True)

    rows = _branch_ahead_behind(repo, "release")
    assert rows is not None
    assert [row[0] for row in rows] == ["main"]


def test_resolve_commit_base_stacked_parent_after_parent_advances(
    tmp_path: Path,
) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "feature-a")
    _commit_files(repo, {"a.py": "a\n"}, "feat: a")
    _checkout(repo, "-b", "feature-b")
    _commit_files(repo, {"b.py": "b\n"}, "feat: b")
    _checkout(repo, "feature-a")
    _commit_files(repo, {"a2.py": "a2\n"}, "feat: a more")
    _checkout(repo, "feature-b")

    assert resolve_commit_base(repo) == "feature-a"


def test_resolve_commit_base_ignores_branch_merged_into_head(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "deps")
    _commit_files(repo, {"lock.txt": "1\n"}, "chore: deps")
    _checkout(repo, "main")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: f")
    subprocess.run(
        ["git", "merge", "--no-ff", "--no-edit", "deps"], cwd=repo, check=True
    )

    assert resolve_commit_base(repo) == "main"
    assert not any("forked from" in w for w in base_warnings(repo, "main", "feature"))


def test_resolve_commit_base_ignores_merged_branch_after_base_advances(
    tmp_path: Path,
) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "deps")
    _commit_files(repo, {"lock.txt": "1\n"}, "chore: deps")
    _checkout(repo, "main")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: f")
    subprocess.run(
        ["git", "merge", "--no-ff", "--no-edit", "deps"], cwd=repo, check=True
    )
    _checkout(repo, "main")
    _commit_files(repo, {"m.py": "m\n"}, "chore: main moves")
    _checkout(repo, "feature")

    assert resolve_commit_base(repo) == "main"


def test_resolve_commit_base_keeps_base_synced_into_head(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "sibling")
    _commit_files(repo, {"s.py": "s\n"}, "feat: s")
    _checkout(repo, "main")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: f")
    _checkout(repo, "main")
    _commit_files(repo, {"m.py": "m\n"}, "chore: main moves")
    _checkout(repo, "feature")
    subprocess.run(
        ["git", "merge", "--no-ff", "--no-edit", "main"], cwd=repo, check=True
    )

    assert resolve_commit_base(repo) == "main"


def test_resolve_commit_base_ignores_merged_branch_that_moved_on(
    tmp_path: Path,
) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "deps")
    _commit_files(repo, {"lock.txt": "1\n"}, "chore: deps")
    _checkout(repo, "main")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: f")
    subprocess.run(
        ["git", "merge", "--no-ff", "--no-edit", "deps"], cwd=repo, check=True
    )
    _checkout(repo, "deps")
    _commit_files(repo, {"lock.txt": "2\n"}, "chore: deps again")
    _checkout(repo, "main")
    _commit_files(repo, {"m.py": "m\n"}, "chore: main moves")
    _commit_files(repo, {"m2.py": "m\n"}, "chore: main moves again")
    _checkout(repo, "feature")

    assert resolve_commit_base(repo) == "main"


def test_resolve_commit_base_honors_override(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"a.py": "1\n"}, "feat: a")

    assert resolve_commit_base(repo, override="HEAD~1") == "HEAD~1"


def test_resolve_commit_base_prefers_pr_cache_base(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    subprocess.run(["git", "branch", "dev"], cwd=repo, check=True)
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"a.py": "1\n"}, "feat: a")

    git_dir = get_git_dir(repo)
    branch_cache_dir(git_dir, "feature", "dev").mkdir(parents=True)

    assert resolve_commit_base(repo, git_dir=git_dir, branch="feature") == "dev"


def _churn_repo(repo: Path) -> None:
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"core.py": "a\nb\nc\n"}, "chore: base")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"new.py": "x\ny\nz\n"}, "feat: add new module")
    _commit_files(repo, {"new.py": "x\nY2\nz\n"}, "perf: tune new module")
    _commit_files(repo, {"core.py": "a\nB2\nc\n"}, "fix: correct base bug")


def test_churn_detects_refinement_of_branch_code(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _churn_repo(repo)

    assert get_branch_churn_subjects(repo, "main") == ["perf: tune new module"]


def test_churn_pure_addition_is_not_churn(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"core.py": "a\n"}, "chore: base")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"one.py": "1\n"}, "feat: add one")
    _commit_files(repo, {"two.py": "2\n"}, "test: add two")

    assert get_branch_churn_subjects(repo, "main") == []


def test_churn_classify_base_narrows_scope(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"core.py": "a\n"}, "chore: base")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"new.py": "x\ny\nz\n"}, "feat: add new module")
    _commit_files(repo, {"new.py": "x\nY2\nz\n"}, "perf: tune new module")
    _commit_files(repo, {"new.py": "x\nY2\nZ3\n"}, "refactor: rework new module")

    assert get_branch_churn_subjects(repo, "main") == [
        "refactor: rework new module",
        "perf: tune new module",
    ]
    assert get_branch_churn_subjects(repo, "main", classify_base="HEAD~1") == [
        "refactor: rework new module",
    ]


def test_churn_over_limit_returns_empty(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _churn_repo(repo)

    assert get_branch_churn_subjects(repo, "main", limit=0) == []


def test_churn_bad_base_returns_empty(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _churn_repo(repo)

    assert get_branch_churn_subjects(repo, "no-such-branch") == []


def _forked_repo(repo: Path) -> None:
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _checkout(repo, "-b", "dev")
    _commit_files(repo, {"d.py": "d\n"}, "feat: dev work")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.py": "f\n"}, "feat: feature work")


def test_base_warnings_flags_fork_on_named_branch(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _forked_repo(repo)

    warnings = base_warnings(repo, "main", "feature")
    assert any("forked from 'dev'" in w for w in warnings)


def test_base_warnings_no_fork_warning_when_detached(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _forked_repo(repo)
    head = subprocess.run(
        ["git", "rev-parse", "HEAD"],
        cwd=repo,
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()
    _checkout(repo, head)

    warnings = base_warnings(repo, "main", None)
    assert not any("forked from" in w for w in warnings)


def _content_id_repo(repo: Path) -> None:
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"base.txt": "base\n"}, "chore: init")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.txt": "a\nb\n"}, "feat: add f")
    _commit_files(repo, {"f.txt": "a\nb\nc\n"}, "fix: extend f")


def test_branch_content_id_survives_rebase_onto_moved_base(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _content_id_repo(repo)
    before = branch_content_id(repo, "main")

    _checkout(repo, "main")
    _commit_files(repo, {"other.txt": "x\n"}, "chore: main moves")
    _checkout(repo, "feature")
    subprocess.run(["git", "rebase", "main"], cwd=repo, check=True)

    assert before is not None
    assert branch_content_id(repo, "main") == before


def test_branch_content_id_changes_on_new_work(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _content_id_repo(repo)
    before = branch_content_id(repo, "main")

    _commit_files(repo, {"f.txt": "a\nb\nc\nd\n"}, "feat: more work")

    assert branch_content_id(repo, "main") != before


def test_branch_content_id_changes_on_whitespace_only_edit(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"m.py": "def f():\n    pass\n"}, "chore: init")
    _checkout(repo, "-b", "feature")
    _commit_files(
        repo, {"m.py": "def f():\n    pass\n\ndef g():\n    return 1\n"}, "feat: add g"
    )
    before = branch_content_id(repo, "main")

    (repo / "m.py").write_text(
        "def f():\n    pass\n\n    def g():\n        return 1\n", encoding="utf-8"
    )
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
    subprocess.run(["git", "commit", "--amend", "--no-edit"], cwd=repo, check=True)

    assert before is not None
    assert branch_content_id(repo, "main") != before


def test_branch_content_id_changes_on_body_only_amend(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _content_id_repo(repo)
    before = branch_content_id(repo, "main")

    subprocess.run(
        ["git", "commit", "--amend", "-m", "fix: extend f", "-m", "Explains why."],
        cwd=repo,
        check=True,
    )

    assert branch_content_id(repo, "main") != before


def test_branch_content_id_changes_on_reresolved_merge(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"f.txt": "a\n"}, "chore: init")
    _checkout(repo, "-b", "feature")
    _commit_files(repo, {"f.txt": "a\nfeature\n"}, "feat: branch edit")
    pre_merge = subprocess.run(
        ["git", "rev-parse", "HEAD"],
        cwd=repo,
        capture_output=True,
        text=True,
        check=True,
    ).stdout.strip()
    _checkout(repo, "main")
    _commit_files(repo, {"f.txt": "a\nmain\n"}, "fix: base edit")

    def _merge_resolving_to(resolution: str) -> str | None:
        _checkout(repo, "feature")
        subprocess.run(["git", "merge", "--no-ff", "main"], cwd=repo, check=False)
        (repo / "f.txt").write_text(resolution, encoding="utf-8")
        subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
        subprocess.run(["git", "commit", "--no-edit"], cwd=repo, check=True)
        return branch_content_id(repo, "main")

    first = _merge_resolving_to("a\nfeature\nmain\n")
    subprocess.run(["git", "reset", "--hard", pre_merge], cwd=repo, check=True)
    second = _merge_resolving_to("a\nmain\nfeature\n")

    assert first is not None
    assert second != first


def test_branch_content_id_distinguishes_edits_in_identical_functions(
    tmp_path: Path,
) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    body = "".join(f"    v{n} = {n}\n" for n in range(8))
    source = f"def first():\n{body}\ndef second():\n{body}"
    _commit_files(repo, {"m.py": source}, "chore: init")
    _checkout(repo, "-b", "feature")

    def _edit_in(fn: str) -> str | None:
        marker = f"def {fn}():\n{body}"
        edited = marker.replace("    v4 = 4\n", "    v4 = 99\n")
        (repo / "m.py").write_text(source.replace(marker, edited), encoding="utf-8")
        subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
        subprocess.run(["git", "commit", "-m", "fix: bump y"], cwd=repo, check=True)
        return branch_content_id(repo, "main")

    in_first = _edit_in("first")
    subprocess.run(["git", "reset", "--hard", "main"], cwd=repo, check=True)
    in_second = _edit_in("second")

    assert in_first is not None
    assert in_second != in_first


def test_branch_content_id_handles_non_utf8_file(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    _commit_files(repo, {"keep.txt": "keep\n"}, "chore: init")
    _checkout(repo, "-b", "feature")
    (repo / "l.txt").write_bytes(b"caf\xe9 latin1\n")
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
    subprocess.run(["git", "commit", "-m", "feat: latin1"], cwd=repo, check=True)
    before = branch_content_id(repo, "main")

    (repo / "l.txt").write_bytes(b"caf\xe8 latin1\n")
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
    subprocess.run(["git", "commit", "--amend", "--no-edit"], cwd=repo, check=True)

    assert before is not None
    assert branch_content_id(repo, "main") != before


def test_get_diff_handles_non_utf8_file(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    (repo / "l.txt").write_bytes(b"caf\xe9 latin1\n")
    subprocess.run(["git", "add", "-A"], cwd=repo, check=True)
    subprocess.run(["git", "commit", "-m", "feat: latin1"], cwd=repo, check=True)

    assert "l.txt" in get_diff(repo, "HEAD~1", three_dot=False)


def test_branch_content_id_none_over_cap_and_on_empty_range(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _content_id_repo(repo)

    assert branch_content_id(repo, "main", max_commits=1) is None
    assert branch_content_id(repo, "feature") is None


def test_branch_content_id_cap_ignores_merge_commits(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    _content_id_repo(repo)
    _checkout(repo, "main")
    _commit_files(repo, {"other.txt": "x\n"}, "chore: main moves")
    _checkout(repo, "feature")
    subprocess.run(
        ["git", "merge", "--no-ff", "-m", "merge main", "main"], cwd=repo, check=True
    )

    assert branch_content_id(repo, "main", max_commits=2) is not None


def test_derive_diff_stat_decodes_git_quoted_paths() -> None:
    diff = (
        "diff --git a/a.txt b/a.txt\n@@ -1 +1 @@\n-x\n+y\n"
        'diff --git "a/caf\\303\\251.txt" "b/caf\\303\\251.txt"\n@@ -0,0 +1 @@\n+z\n'
        'diff --git "a/t\\t\\"q\\".txt" "b/t\\t\\"q\\".txt"\n@@ -1 +0,0 @@\n-z\n'
    )
    assert largest_diff_files(diff) == [
        ("a.txt", 1, 1),
        ("café.txt", 1, 0),
        ('t\t"q".txt', 0, 1),
    ]
    assert "café.txt" in derive_diff_stat(diff)


def test_get_diff_shows_non_ascii_paths(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    _init_repo(repo)
    subprocess.run(
        ["git", "commit", "--allow-empty", "-m", "init"], cwd=repo, check=True
    )
    _commit_files(repo, {"café.txt": "x\n"}, "feat")

    assert "b/café.txt" in get_diff(repo, "HEAD~1", three_dot=False)
