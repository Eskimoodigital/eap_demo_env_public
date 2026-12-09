"""The adapter contract. Adapters emit these lines; nothing else is forwarded.

The backend relays to a browser that renders what it is given, so an event it
cannot vouch for becomes a claim on screen that no agent made. Refusing here is
cheaper than explaining there.
"""
from __future__ import annotations

import json

EVENT_TYPES = frozenset({"enrolment", "tool_call", "tool_result", "text", "done", "error"})

# Fields without which an event would render something nobody asserted.
REQUIRED = {
    "enrolment": ("grade",),      # every run shows its grade
    "tool_result": ("ok",),       # a result that does not say whether it worked
    "text": ("text",),
    "error": ("message",),
}


class BadEvent(Exception):
    pass


def validate(raw: str) -> dict:
    try:
        ev = json.loads(raw)
    except json.JSONDecodeError as e:
        raise BadEvent(f"not json: {raw[:120]!r} ({e})") from e
    if not isinstance(ev, dict):
        raise BadEvent(f"not an object: {raw[:120]!r}")
    t = ev.get("type")
    if t not in EVENT_TYPES:
        raise BadEvent(f"unknown type {t!r}; expected one of {sorted(EVENT_TYPES)}")
    for field in REQUIRED.get(t, ()):
        if field not in ev:
            raise BadEvent(f"{t} event is missing {field!r}")
    return ev
