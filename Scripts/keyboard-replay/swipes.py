"""Decode recorded swipes with the keyboard's decoder and lists, on this Mac.

usage: swipes.py [strokes.tsv] [--first pt|en] [--limit 100000] [--examples]

Without a file it reads swipes.tsv, 500 recorded swipes that no decoder weight was fitted on. A line holds a user, a word
and the points of the finger. The first line has the key centers: `keys`, `-` and `q=25.2,30.5 w=68.5,30.5 …`. Swipes for
words that no list offers do not count. The report says how many there were.
"""
import argparse
import subprocess
import tempfile
from pathlib import Path

from replay import ENGINE, HERE, KEYBOARD, STUB


def build(folder):
    swiftc = ["xcrun", "swiftc", "-O", "-wmo", "-parse-as-library", "-swift-version", "6"]
    (folder / "Stub.swift").write_text(STUB, encoding="utf-8")
    subprocess.run([*swiftc, "-module-name", "SussurroCore", "-emit-module", "-emit-library", "-static", "-emit-module-path",
                    folder / "SussurroCore.swiftmodule", "-o", folder / "libSussurroCore.a", *ENGINE, folder / "Stub.swift"], check=True)
    subprocess.run([*swiftc, "-I", folder, "-L", folder, "-lSussurroCore", HERE / "swipes.swift", "-o", folder / "swipes"], check=True)
    return folder / "swipes"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("strokes", type=Path, nargs="?", default=HERE / "swipes.tsv")
    parser.add_argument("--first", choices=("pt", "en"), default="en")
    parser.add_argument("--limit", type=int, default=100_000)
    parser.add_argument("--examples", action="store_true", help="list the misses")
    parser.add_argument("--timing", action="store_true", help="trial for doubled letters using optional x,y,seconds samples")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        tool = build(Path(folder))
        command = [tool, KEYBOARD, options.strokes, options.first, str(options.limit)]
        if options.timing:
            command.append("--timing")
        run = subprocess.run(command, stdout=subprocess.PIPE, text=True)
    print("\n".join(line for line in run.stdout.splitlines() if options.examples or not line.startswith("miss\t")))
    raise SystemExit(run.returncode)


if __name__ == "__main__":
    main()
