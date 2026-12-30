from __future__ import annotations

import re
from collections.abc import Iterable
from functools import lru_cache
from pathlib import Path

DEFAULT_EXCLUDES_FILE = "default-excludes.txt"
IGNORE_FILENAMES = (".git-wax-ignore", ".git-ai-ignore")

_POSIX_CLASS_RE = re.compile(r"\[:([a-z]+):\]")
_POSIX_CLASSES = {
    "alnum": "0-9A-Za-z",
    "alpha": "A-Za-z",
    "blank": r" \t",
    "cntrl": r"\x00-\x1f\x7f",
    "digit": "0-9",
    "graph": "!-.0-~",
    "lower": "a-z",
    "print": " -.0-~",
    "punct": r"!-.:-@\[-`{-~",
    "space": r" \t\n\r",
    "upper": "A-Z",
    "xdigit": "0-9A-Fa-f",
}


def _parse_ignore_file(text: str) -> tuple[list[str], list[str]]:
    additions: list[str] = []
    negations: list[str] = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("!"):
            negated = line[1:].strip()
            if negated:
                negations.append(negated)
            continue
        additions.append(line)
    return additions, negations


DEFAULT_EXCLUDES: tuple[str, ...] = tuple(
    _parse_ignore_file(
        Path(__file__).with_name(DEFAULT_EXCLUDES_FILE).read_text(encoding="utf-8")
    )[0]
)


def resolve_ignore_patterns(
    ignore_text: str | None = None, *, include_defaults: bool = True
) -> list[str]:
    additions, negations = _parse_ignore_file(ignore_text) if ignore_text else ([], [])
    defaults = DEFAULT_EXCLUDES if include_defaults else ()
    negated = set(negations)
    seen: set[str] = set()
    result: list[str] = []
    for pattern in (*defaults, *additions):
        if pattern in negated or pattern in seen:
            continue
        seen.add(pattern)
        result.append(pattern)
    return result


def load_ignore_patterns(
    repo_path: str | Path, *, include_defaults: bool = True
) -> list[str]:
    paths = (Path(repo_path) / name for name in IGNORE_FILENAMES)
    ignore_path = next((path for path in paths if path.is_file()), None)
    text = ignore_path.read_text(encoding="utf-8") if ignore_path else None
    return resolve_ignore_patterns(text, include_defaults=include_defaults)


def _normalize_rel_path(path: str) -> str:
    norm = path
    while norm.startswith(("/", "./")):
        norm = norm[2:] if norm.startswith("./") else norm[1:]
    return norm


def _translate_char_class(segment: str, start: int) -> tuple[str, int]:
    idx = start + 1
    negated = segment[idx : idx + 1] in ("!", "^")
    if negated:
        idx += 1
    first = idx
    body: list[str] = []
    while idx < len(segment) and (idx == first or segment[idx] != "]"):
        posix = _POSIX_CLASS_RE.match(segment, idx)
        if posix and posix[1] in _POSIX_CLASSES:
            body.append(_POSIX_CLASSES[posix[1]])
            idx = posix.end()
            continue
        if segment[idx] == "\\" and idx + 1 < len(segment):
            idx += 1
            body.append(re.escape(segment[idx]))
        elif segment[idx] == "-":
            body.append("-")
        else:
            body.append(re.escape(segment[idx]))
        idx += 1
    if idx >= len(segment):
        return r"\[", start + 1
    return f"[{'^/' if negated else ''}{''.join(body)}]", idx + 1


def _translate_segment(segment: str) -> str:
    out: list[str] = []
    i = 0
    length = len(segment)
    while i < length:
        ch = segment[i]
        if ch == "*":
            out.append("[^/]*")
            i += 1
        elif ch == "?":
            out.append("[^/]")
            i += 1
        elif ch == "[":
            token, i = _translate_char_class(segment, i)
            out.append(token)
        elif ch == "\\" and i + 1 < length:
            out.append(re.escape(segment[i + 1]))
            i += 2
        else:
            out.append(re.escape(ch))
            i += 1
    return "".join(out)


@lru_cache(maxsize=256)
def _compile_pattern(pattern: str) -> re.Pattern[str] | None:
    stem = pattern.strip("/")
    if not stem:
        return None
    segments = stem.split("/")
    parts: list[str] = []
    for idx, seg in enumerate(segments):
        is_last = idx == len(segments) - 1
        if seg == "**":
            parts.append(".*" if is_last else "(?:.*/)?")
        else:
            parts.append(_translate_segment(seg) + ("" if is_last else "/"))
    try:
        return re.compile(rf"^(?:.*/)?(?:{''.join(parts)})(?:/.*)?$")
    except re.error:
        return None


def matches_any_pattern(path: str, patterns: Iterable[str]) -> bool:
    norm = _normalize_rel_path(path)
    if not norm:
        return False
    for pattern in patterns:
        compiled = _compile_pattern(pattern)
        if compiled is not None and compiled.match(norm):
            return True
    return False


def to_pathspec_args(patterns: list[str] | tuple[str, ...] | None) -> list[str]:
    if not patterns:
        return []
    specs: list[str] = []
    for pattern in patterns:
        stem = pattern.strip("/")
        if not stem:
            continue
        specs.append(f":(top,exclude,glob)**/{stem}")
        specs.append(f":(top,exclude,glob)**/{stem}/**")
    if not specs:
        return []
    return ["--", ":/", *specs]
