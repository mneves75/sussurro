"""Swipe recorded strokes through the keyboard's promotion rule, word lists and decoder, on this Mac.

usage: replay.py [strokes.tsv] [--split tune|held] [--misses 20]

Without a file it replays the 100 strokes of sample.tsv. For the full set, download swipelogs.zip from https://osf.io/sj67f/ and run
extract.py on it. Tune with `tune` only, and report `held`. `calibrated` moves the recorded rows onto ours, `plain` does not.
No public recordings exist in Portuguese, so those strokes are drawn by portuguese.py from the errors of the English ones.
"""
import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
CORE = REPO / "Sources/SussurroCore"
KEYBOARD = REPO / "ios/SussurroKeyboard"
sys.path.insert(0, str(HERE.parent / "keyboard-replay"))
sys.dont_write_bytecode = True
from replay import ENGINE, STUB  # noqa: E402


def build(folder):
    swiftc = ["xcrun", "swiftc", "-O", "-parse-as-library", "-swift-version", "6", "-target", "arm64-apple-macos26.0"]
    (folder / "Stub.swift").write_text(STUB, encoding="utf-8")
    subprocess.run([*swiftc, "-wmo", "-module-name", "SussurroCore", "-emit-module", "-emit-library", "-static", "-emit-module-path",
                    folder / "SussurroCore.swiftmodule", "-o", folder / "libSussurroCore.a", *ENGINE,
                    CORE / "IOS/KeyboardGlideStroke.swift", folder / "Stub.swift"], check=True)
    subprocess.run([*swiftc, "-I", folder, "-L", folder, "-lSussurroCore", KEYBOARD / "GlideVocabulary.swift",
                    KEYBOARD / "SussurroKeyboardLayout.swift", HERE / "main.swift", "-o", folder / "replay"], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("strokes", type=Path, nargs="?", default=HERE / "sample.tsv")
    parser.add_argument("--split", choices=("tune", "held"), default="tune")
    parser.add_argument("--misses", type=int, default=0, help="list this many of the most frequent wrong words")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        build(folder)
        portuguese = folder / "portuguese.tsv"
        subprocess.run([sys.executable, "-I", HERE / "portuguese.py", options.strokes, KEYBOARD / "Glide-pt_br.txt", portuguese], check=True)
        for title, strokes, rows, first in (("English", options.strokes, "calibrated", "en"), ("English", options.strokes, "plain", "en"),
                                            ("English", options.strokes, "calibrated", "pt"),
                                            ("Synthetic Portuguese", portuguese, "calibrated", "pt"), ("Synthetic Portuguese", portuguese, "calibrated", "en")):
            print(f"{title}, {rows} rows, {first} first", flush=True)
            subprocess.run([folder / "replay", KEYBOARD, strokes, options.split, rows, first, str(options.misses)], check=True)


if __name__ == "__main__":
    main()
