# SPDX-License-Identifier: MIT
"""Rotation state: what we last applied, and when.

Kept small and durable. Written atomically so an interrupted run never leaves
a half-written file behind -- a corrupt state file would otherwise reset the
rotation on every tick.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from . import paths

STATE_VERSION = 1


@dataclass
class State:
    last_switch: float | None = None   # epoch seconds
    last_source: str | None = None     # "local" | "bing"
    last_image: str | None = None      # absolute path as string

    # The wall-clock slot the last switch belongs to -- the point the next
    # countdown is measured from, which is not always `last_switch` itself:
    # the timer only fires every 15 minutes, so a switch lands a few minutes
    # after it came due. Counting from the slot keeps later switches on the
    # grid instead of drifting later by that much each time. See
    # rotate.schedule_anchor().
    countdown_base: float | None = None

    # Last key served from each source. Alternation jumps between sources, so
    # a single "last image" cannot express where each source's own list left
    # off -- without this, every return to a source restarts at its first
    # image and the rest are never shown.
    positions: dict[str, str] = None  # type: ignore[assignment]

    def __post_init__(self) -> None:
        if self.positions is None:
            self.positions = {}
            if self.last_source and self.last_image:
                self.positions[self.last_source] = self.last_image
        # State written before the countdown slot existed has no slot to
        # preserve, so it falls back to the moment of the last switch.
        if self.countdown_base is None:
            self.countdown_base = self.last_switch

    def countdown_from(self) -> float | None:
        """The point the next countdown is measured from."""
        if self.countdown_base is not None:
            return self.countdown_base
        return self.last_switch

    def record_switch(self, timestamp: float, slot: float) -> None:
        """Record that a switch happened at `timestamp`, on slot `slot`."""
        self.last_switch = timestamp
        self.countdown_base = slot

    def remember(self, source: str, key: str) -> None:
        self.last_source = source
        self.last_image = key
        self.positions[source] = key

    def position(self, source: str) -> str | None:
        return self.positions.get(source)

    def to_dict(self) -> dict[str, Any]:
        return {
            "version": STATE_VERSION,
            "last_switch": self.last_switch,
            "countdown_base": self.countdown_base,
            "last_source": self.last_source,
            "last_image": self.last_image,
            "positions": dict(self.positions),
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "State":
        if not isinstance(data, dict) or data.get("version") != STATE_VERSION:
            return cls()
        image = data.get("last_image")
        raw_positions = data.get("positions")
        positions = (
            {str(k): str(v) for k, v in raw_positions.items() if v}
            if isinstance(raw_positions, dict)
            else {}
        )
        return cls(
            last_switch=_as_float(data.get("last_switch")),
            countdown_base=_as_float(data.get("countdown_base")),
            last_source=data.get("last_source") or None,
            last_image=str(image) if image else None,
            positions=positions,
        )


def _as_float(value: Any) -> float | None:
    if value is None:
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def load(path: Path | None = None) -> State:
    target = paths.state_file() if path is None else Path(path)
    try:
        with target.open("r", encoding="utf-8") as handle:
            return State.from_dict(json.load(handle))
    except (FileNotFoundError, OSError, json.JSONDecodeError):
        # Missing, unreadable, or corrupt: start fresh rather than crashing the timer.
        return State()


def save(state: State, path: Path | None = None) -> Path:
    target = paths.state_file() if path is None else Path(path)
    payload = json.dumps(state.to_dict(), indent=2, sort_keys=True) + "\n"
    return paths.atomic_write(target, payload, prefix=".state-")
