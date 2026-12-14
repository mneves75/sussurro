"""Let SwiftPM reuse unchanged sources after a fresh Actions checkout."""

import hashlib
import json
import os
from pathlib import Path

manifest = Path(".build/source-times.json")
try:
    previous = json.loads(manifest.read_text())
except (OSError, ValueError):
    previous = {}

current = {}
for root in (Path("Sources"), Path("Tests")):
    for source in root.rglob("*.swift"):
        if source.is_symlink() or not source.is_file():
            continue
        digest = hashlib.sha256(source.read_bytes()).hexdigest()
        stat = source.stat()
        cached = previous.get(str(source)) if isinstance(previous, dict) else None
        if isinstance(cached, list) and len(cached) == 2 and cached[0] == digest:
            mtime = cached[1]
            if type(mtime) is int and 0 < mtime < stat.st_mtime_ns:
                os.utime(source, ns=(stat.st_atime_ns, mtime))
        current[str(source)] = [digest, source.stat().st_mtime_ns]

manifest.parent.mkdir(exist_ok=True)
manifest.write_text(json.dumps(current))
