"""Adapters are discovered, never registered in code.

The backend contains no framework name. Adding another harness is a directory
plus a manifest line; if that ever requires editing this file, the seam has
failed and a recorded design claim with it.
"""
from __future__ import annotations

import dataclasses
import json
import os
import pathlib


class BadAdapter(Exception):
    pass


@dataclasses.dataclass(frozen=True)
class Adapter:
    name: str
    label: str
    exec_path: pathlib.Path
    caveat: str | None = None


def discover(root: pathlib.Path) -> dict[str, Adapter]:
    out: dict[str, Adapter] = {}
    # A missing adapters root is "no frameworks", not a 500: the harness may
    # not have been provisioned yet (its setup has not been run), and that
    # is the same shape as a directory that exists but holds no manifests --
    # both mean nothing is discoverable yet, not that discovery is broken.
    if not root.exists():
        return out
    for d in sorted(p for p in root.iterdir() if p.is_dir()):
        manifest = d / "manifest.json"
        # A directory without a manifest is half-built, not an adapter. Guessing
        # an entrypoint would run whatever happened to be lying there.
        if not manifest.exists():
            continue
        # A manifest that exists but is malformed is also a bad-manifest case,
        # not a missing-manifest case. Parse and key errors must raise BadAdapter,
        # not escape to the caller — /api/frameworks and /api/runs would otherwise
        # 500 with an opaque traceback instead of naming the file that is wrong.
        try:
            spec = json.loads(manifest.read_text())
            exe = d / spec["exec"]
            label = spec["label"]
        except json.JSONDecodeError as e:
            raise BadAdapter(f"{manifest}: invalid JSON: {e}")
        except KeyError as e:
            raise BadAdapter(f"{manifest}: missing required key {e}")
        if not exe.exists():
            raise BadAdapter(f"{manifest}: names {spec['exec']}, which does not exist")
        if not os.access(exe, os.X_OK):
            raise BadAdapter(f"{exe} is not executable")
        out[d.name] = Adapter(name=d.name, label=label,
                              exec_path=exe, caveat=spec.get("caveat"))
    return out
