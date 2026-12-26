#!/usr/bin/env python3
"""Install shared Pi resources, replacing only unchanged, previously managed files."""
from __future__ import annotations

import hashlib
import json
import os
import sys
import tempfile
from datetime import datetime
from pathlib import Path

CONFIG = Path(__file__).resolve().parents[1] / "config"


def atomic_write(dest: Path, data: bytes, executable: bool = False) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as tmp:
        try:
            tmp.write(data)
            tmp.close()
            if executable:
                os.chmod(tmp.name, 0o700)
            os.replace(tmp.name, dest)
        finally:
            Path(tmp.name).unlink(missing_ok=True)


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sync(root: Path, platform: str) -> None:
    src = root / "hihi-sh/agents"
    legacy = root / "hihi/agents"
    if not src.exists():
        src = legacy
    rules = (src / "AGENTS.md").read_bytes()
    dest = Path(os.environ.get("PI_CODING_AGENT_DIR") or Path.home() / ".pi/agent").expanduser()
    if not dest.is_absolute() or dest == Path("/"):
        raise ValueError("Pi agent directory must be an absolute non-root path")
    dest.mkdir(mode=0o700, parents=True, exist_ok=True)
    manifest = dest / ".oo-managed.json"
    metadata = dest / ".oo-agents-synced"
    managed = json.loads(manifest.read_text()) if manifest.exists() else {}
    if not isinstance(managed, dict):
        raise ValueError("invalid oo agent manifest")
    migrate = platform == "termux" and not manifest.exists() and metadata.is_file()
    local = dest / "AGENTS.local.md"
    if not local.exists() and not local.is_symlink():
        atomic_write(local, (CONFIG / "AGENTS.local.md.example").read_bytes())
    extra = local.read_bytes() if local.is_file() and not local.is_symlink() else b""
    suffix = b"\n\n" + extra if extra else b""

    def install(name: str, data: bytes, executable: bool = False) -> None:
        target = dest / name
        if any((dest / parent).is_symlink() for parent in Path(name).parents if parent != Path(".")) or target.is_symlink():
            print(f"Keeping local symlink: {name}", file=sys.stderr)
            return
        if target.exists():
            if not target.is_file():
                print(f"Keeping local directory: {name}", file=sys.stderr)
                return
            current = target.read_bytes()
            if current == data:
                managed[name] = digest(data)
                return
            # Pre-manifest Termux installs can be recognized by their old cache.
            old = legacy / name
            known_old = migrate and old.is_file() and current == old.read_bytes() + (suffix if name == "AGENTS.md" else b"")
            if not known_old and managed.get(name) != digest(current):
                print(f"Keeping local file: {name}", file=sys.stderr)
                return
        atomic_write(target, data, executable)
        managed[name] = digest(data)

    install("AGENTS.md", rules + suffix)
    if platform == "termux":
        environment = (CONFIG / "ENVIRONMENT.md").read_bytes()
    else:
        label = {"linux": "Linux", "macos": "macOS"}[platform]
        environment = (CONFIG / "ENVIRONMENT.native.md").read_text().replace("{{platform}}", label).encode()
    install("ENVIRONMENT.md", environment)
    for folder in ("references", "skills"):
        for item in sorted((src / folder).rglob("*")):
            if item.is_file() and not item.is_symlink() and item.name != ".DS_Store":
                install(item.relative_to(src).as_posix(), item.read_bytes(), bool(item.stat().st_mode & 0o111))
    atomic_write(manifest, json.dumps(managed, indent=2, sort_keys=True).encode())
    revision = "unknown"
    meta_src = root / ".sync-meta"
    if meta_src.exists():
        for line in meta_src.read_text().splitlines():
            if line.startswith("HIHI_SHA="):
                revision = line.partition("=")[2]
    skills = sum(p.is_dir() for p in (dest / "skills").glob("*"))
    refs = sum(p.is_file() for p in (dest / "references").glob("*"))
    summary = (f"HIHI_SHA={revision}\nLOCAL={int(bool(extra))}\nSKILLS={skills}\nREFS={refs}\n"
               f"UPDATED={datetime.now():%Y.%m.%d %H:%M}\n")
    atomic_write(metadata, summary.encode())
    print(f"Synced agents to {dest} (hihi-sh@{revision}, {skills} skills, {refs} references).")


if __name__ == "__main__":
    try:
        sync(Path(sys.argv[1]), sys.argv[2])
    except (OSError, ValueError) as exc:
        sys.exit(f"Agent sync failed: {exc}")
