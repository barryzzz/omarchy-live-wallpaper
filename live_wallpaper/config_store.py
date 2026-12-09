# SPDX-License-Identifier: MIT
"""Reading and writing the user's config file in place.

Rewrites only the touched `key = value` line so comments and formatting in
`config.toml` survive `config set` / `config unset` / `config toggle`.
"""

from __future__ import annotations

import re
import tomllib
from pathlib import Path
from typing import Any

from . import paths
from .config import DEFAULTS, VALID_RESOLUTIONS, VALID_SOURCES

_LINE = re.compile(
    r"^(?P<indent>\s*)(?P<key>[A-Za-z_][A-Za-z0-9_]*)"
    r"(?P<assign>\s*=\s*)(?P<value>[^#]*?)(?P<comment>\s*#.*)?$"
)

# Canonical key order, matching config.DEFAULTS and config/default.toml.
KEY_ORDER = tuple(DEFAULTS)


def format_value(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(value, float) and value == int(value):
        return str(int(value))
    return str(value)


def read_raw(path: Path) -> dict[str, Any]:
    """Read raw TOML table from `path`, returning `{}` if missing or invalid."""
    try:
        with path.open("rb") as handle:
            data = tomllib.load(handle)
            return data if isinstance(data, dict) else {}
    except (OSError, tomllib.TOMLDecodeError):
        return {}


def set_value(path: Path, key: str, value: Any) -> Path:
    """Set `key` to `value`, preserving comments on the edited line."""
    if key not in DEFAULTS:
        raise ValueError(f"unknown config key '{key}'")
    if key == "source" and str(value) not in VALID_SOURCES:
        raise ValueError(f"source must be one of: {', '.join(VALID_SOURCES)}")
    if key == "bing_resolution" and str(value) not in VALID_RESOLUTIONS:
        raise ValueError(f"bing_resolution must be one of: {', '.join(VALID_RESOLUTIONS)}")

    lines = path.read_text(encoding="utf-8").splitlines(keepends=True) if path.is_file() else []
    formatted = format_value(value)

    for i, line in enumerate(lines):
        match = _LINE.match(line.rstrip("\n"))
        if match and match.group("key") == key:
            indent, assign, comment = match.group("indent"), match.group("assign"), match.group("comment")
            lines[i] = f"{indent}{key}{assign}{formatted}{comment or ''}\n"
            break
    else:
        insert_at = len(lines)
        target_order = KEY_ORDER.index(key)
        for i, line in enumerate(lines):
            match = _LINE.match(line.rstrip("\n"))
            if match and match.group("key") in KEY_ORDER and KEY_ORDER.index(match.group("key")) > target_order:
                insert_at = i
                break
        lines.insert(insert_at, f"{key} = {formatted}\n")

    return paths.atomic_write(path, "".join(lines), prefix=".cfg-")


def unset_value(path: Path, key: str) -> Path:
    """Remove `key` from `path` if present, preserving other lines and comments."""
    if not path.is_file():
        return path
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    kept = [
        line
        for line in lines
        if not ((match := _LINE.match(line.rstrip("\n"))) and match.group("key") == key)
    ]
    return paths.atomic_write(path, "".join(kept), prefix=".cfg-")
