"""Type sentences through the keyboard's suggestion engine on an iOS simulator and count what Space would do.

usage: replay.py <folder> [--sentences 120] [--simulator booted] [--state modern|old] [--examples] [--strip TEXT ...]

<folder> holds pt.txt and en.txt, one correct sentence per line. The simulator must be booted. iOS may keep its old
Portuguese dictionary for the life of a process, so the runner starts new processes until it gets the requested one.
"""
import argparse
import json
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
CORE = REPO / "Sources/SussurroCore"
KEYBOARD = REPO / "ios/SussurroKeyboard"
ENGINE = [CORE / "IOS/KeyboardAutocorrectEngine.swift", CORE / "IOS/KeyboardLexicon.swift", CORE / "IOS/TypingDistance.swift",
          CORE / "IOS/KeyboardGlideDecoder.swift", CORE / "Pipeline/ReplacementDictionary.swift", CORE / "Models/TranscriptionTypes.swift"]
# The settings file mentions this type, which lives next to the CloudKit code. The swipe decoder needs the import.
STUB = """import CoreGraphics
import Foundation
public struct SyncTombstone: Codable, Hashable, Sendable { public var id: UUID; public var deletedAt = Date() }
"""
WRONG_DICTIONARY = 75


def build(folder):
    sdk = subprocess.run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], capture_output=True, text=True, check=True).stdout.strip()
    swiftc = ["xcrun", "swiftc", "-O", "-parse-as-library", "-swift-version", "6", "-sdk", sdk, "-target", "arm64-apple-ios26.0-simulator"]
    (folder / "Stub.swift").write_text(STUB, encoding="utf-8")
    subprocess.run([*swiftc, "-wmo", "-module-name", "SussurroCore", "-emit-module", "-emit-library", "-static", "-emit-module-path",
                    folder / "SussurroCore.swiftmodule", "-o", folder / "libSussurroCore.a", *ENGINE, folder / "Stub.swift"], check=True)
    subprocess.run([*swiftc, "-I", folder, "-L", folder, "-lSussurroCore", KEYBOARD / "GlideVocabulary.swift", HERE / "main.swift",
                    "-o", folder / "replay"], check=True)


def spawn(options, tool, *arguments):
    for _ in range(30):
        done = subprocess.run(["xcrun", "simctl", "spawn", options.simulator, tool, KEYBOARD, *map(str, arguments)], capture_output=True, text=True)
        if done.returncode != WRONG_DICTIONARY:
            if done.returncode:
                raise SystemExit(done.stderr.strip() or f"The replay stopped with status {done.returncode}")
            return done.stdout
    raise SystemExit(f"iOS never loaded its {options.state} Portuguese dictionary")


def describe(typed, first, report, examples):
    print(f"\n{typed} text, {first} first: {100 * report['saved'] / report['letters']:.1f}% of letters saved, "
          f"{report['medianMS']:.2f} ms median and {report['p95MS']:.1f} ms p95 per key")
    for kind, count in sorted(report["kinds"].items()):
        right, offered, wrong = (f"{100 * count[name] / count['tries']:.1f}%" for name in ("right", "offered", "wrong"))
        print(f"  {kind:14} {count['tries']:5} words  {right:>6} right  {offered:>6} offered  {wrong:>6} wrong ({count['wrong']})")
        if examples and count["examples"]:
            print("    " + ", ".join(count["examples"][:40]))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--sentences", type=int, default=120)
    parser.add_argument("--simulator", default="booted")
    parser.add_argument("--state", choices=("modern", "old"), default="modern")
    parser.add_argument("--examples", action="store_true", help="list the wrong corrections")
    parser.add_argument("--strip", nargs="+", metavar="TEXT", help="only show the suggestions for these texts; * marks what Space inserts")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        build(folder)
        tool = folder / "replay"
        if options.strip:
            (folder / "texts.txt").write_text("\n".join(options.strip) + "\n", encoding="utf-8")
            for first in ("pt", "en"):
                print(f"{first} first\n{spawn(options, tool, folder / 'texts.txt', first, 0, options.state, 'strip')}")
            return
        pairs = [("pt", "pt"), ("pt", "en"), ("en", "en"), ("en", "pt")]
        with ThreadPoolExecutor(len(pairs)) as pool:
            replays = pool.map(lambda pair: spawn(options, tool, options.folder / f"{pair[0]}.txt", pair[1], options.sentences, options.state), pairs)
            for (typed, first), text in zip(pairs, replays):
                describe(typed, first, json.loads(text), options.examples)


if __name__ == "__main__":
    main()
