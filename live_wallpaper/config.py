# SPDX-License-Identifier: MIT
"""Configuration: defaults merged with the user's TOML file.

Unknown keys and out-of-range values never abort a rotation — they are
reported as warnings and clamped, because a bad config should degrade to
"still changing wallpapers", not to "silently stops".
"""

from __future__ import annotations

import tomllib
from dataclasses import dataclass, fields
from pathlib import Path
from typing import Any

from . import paths

DEFAULTS: dict[str, Any] = {
    "interval_hours": 24.0,
    "source": "both",
    "bing_market": "zh-CN",
    "bing_archive_days": 1,
    "bing_resolution": "UHD",
    "notify": True,
}

VALID_SOURCES = ("local", "bing", "both")
VALID_RESOLUTIONS = ("UHD", "1920x1080", "1366x768", "1024x768")

MIN_INTERVAL_HOURS = 1 / 60  # one minute: the systemd timer cannot fire faster
MAX_INTERVAL_HOURS = 24 * 30
MIN_ARCHIVE_DAYS = 1
MAX_ARCHIVE_DAYS = 16


@dataclass(frozen=True)
class Config:
    interval_hours: float = DEFAULTS["interval_hours"]
    source: str = DEFAULTS["source"]
    bing_market: str = DEFAULTS["bing_market"]
    bing_archive_days: int = DEFAULTS["bing_archive_days"]
    bing_resolution: str = DEFAULTS["bing_resolution"]
    notify: bool = DEFAULTS["notify"]

    def interval_seconds(self) -> float:
        return self.interval_hours * 3600.0

    def as_dict(self) -> dict[str, Any]:
        return {f.name: getattr(self, f.name) for f in fields(self)}


def _clamp_number(
    raw: dict[str, Any],
    key: str,
    cast: type[float] | type[int],
    low: float | int,
    high: float | int,
    label: str,
    warnings: list[str],
) -> Any:
    value = raw.get(key, DEFAULTS[key])
    try:
        value = cast(value)
    except (TypeError, ValueError):
        warnings.append(f"{key} must be {label}, got {value!r}; using default")
        value = DEFAULTS[key]
    if value < low or value > high:
        warnings.append(f"{key} {value} outside {low}..{high}; clamping")
        value = max(low, min(high, value))
    return value


def _parse_choice(
    raw: dict[str, Any],
    key: str,
    valid: tuple[str, ...],
    warnings: list[str],
    *,
    lowercase: bool = False,
) -> str:
    value = str(raw.get(key, DEFAULTS[key])).strip()
    if lowercase:
        value = value.lower()
    if value not in valid:
        warnings.append(f"{key} must be one of {', '.join(valid)}, got {value!r}; using default")
        return DEFAULTS[key]
    return value


def _coerce(raw: dict[str, Any], warnings: list[str]) -> Config:
    known = {f.name for f in fields(Config)}
    for key in sorted(raw):
        if key not in known:
            warnings.append(f"unknown option '{key}' (ignored)")

    market = str(raw.get("bing_market", DEFAULTS["bing_market"])).strip()
    if not market:
        warnings.append(f"bing_market is empty; using default {DEFAULTS['bing_market']!r}")
        market = DEFAULTS["bing_market"]

    notify = raw.get("notify", DEFAULTS["notify"])
    if isinstance(notify, str):
        notify = notify.strip().lower() in ("1", "true", "yes", "on")
    else:
        notify = bool(notify)

    return Config(
        interval_hours=_clamp_number(
            raw, "interval_hours", float, MIN_INTERVAL_HOURS, MAX_INTERVAL_HOURS, "a number", warnings
        ),
        source=_parse_choice(raw, "source", VALID_SOURCES, warnings, lowercase=True),
        bing_market=market,
        bing_archive_days=_clamp_number(
            raw, "bing_archive_days", int, MIN_ARCHIVE_DAYS, MAX_ARCHIVE_DAYS, "an integer", warnings
        ),
        bing_resolution=_parse_choice(raw, "bing_resolution", VALID_RESOLUTIONS, warnings),
        notify=notify,
    )


def load(path: Path | None = None, warnings: list[str] | None = None) -> Config:
    """Load config from `path` (default: the user config file).

    Warnings are appended to `warnings` when given; a missing file is not an
    error -- it just means "all defaults".
    """
    sink: list[str] = [] if warnings is None else warnings
    target = paths.config_file() if path is None else Path(path)

    raw: dict[str, Any] = {}
    if target.is_file():
        try:
            with target.open("rb") as handle:
                raw = tomllib.load(handle)
        except tomllib.TOMLDecodeError as exc:
            sink.append(f"{target} is not valid TOML ({exc}); using defaults")
        except OSError as exc:
            sink.append(f"cannot read {target} ({exc}); using defaults")

    if not isinstance(raw, dict):
        sink.append(f"{target} must contain a TOML table; using defaults")
        raw = {}

    return _coerce(raw, sink)
