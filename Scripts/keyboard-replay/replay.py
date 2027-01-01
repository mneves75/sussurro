"""Type sentences through the keyboard's suggestion engine on an iOS simulator and count what Space would do.

usage: replay.py <folder> [--sentences 120] [--simulator booted] [--state modern|old|none] [--completions] [--examples] [--accents] [--strip TEXT ...] [--unknown]

<folder> holds pt.txt and en.txt, one correct sentence per line. The simulator must be booted. iOS may keep its old
Portuguese dictionary for the life of a process, so the runner starts new processes until it gets the requested one.

--completions emits JSON lines for each priority and cumulative mode. Use completion-holdout as <folder>.
All nonempty proper prefixes count, including protected tokens. Input omits accents. Exact spelling and
case count for first/offer, and saved counts the remaining letters once at the earliest offer. eligible
uses the original eight-per-language pool after shaping and filtering. expanded uses 32. The timing covers
only suggestion calls. The none state simulates missing checker dictionaries. All modes must agree on Space.

--unknown reads one word per line instead and writes Scripts/Unknown-*.txt: the words that iOS rejects. A capital
means that iOS knows the word only as a name.
"""
import argparse
import json
import random
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unicodedata import normalize

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
CORE = REPO / "Sources/SussurroCore"
KEYBOARD = REPO / "ios/SussurroKeyboard"
ENGINE = [CORE / "IOS/KeyboardAutocorrectEngine.swift", CORE / "IOS/KeyboardSmartPunctuation.swift",
          CORE / "IOS/KeyboardLexicon.swift", CORE / "IOS/TypingDistance.swift",
          CORE / "IOS/TouchAutocorrectDecoder.swift", CORE / "IOS/KeyboardCompletionPairs.swift",
          CORE / "IOS/KeyboardGlideDecoder.swift", CORE / "IOS/KeyboardIndexFile.swift", CORE / "Pipeline/ReplacementDictionary.swift",
          CORE / "Models/TranscriptionTypes.swift"]
# The settings file mentions this type, which lives next to the CloudKit code. The swipe decoder needs the import.
STUB = """import CoreGraphics
import Foundation
public struct SyncTombstone: Codable, Hashable, Sendable { public var id: UUID; public var deletedAt = Date() }
"""
WRONG_DICTIONARY = 75
PROCESSES = 6


def build(folder):
    sdk = subprocess.run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], capture_output=True, text=True, check=True).stdout.strip()
    swiftc = ["xcrun", "swiftc", "-O", "-parse-as-library", "-swift-version", "6", "-sdk", sdk, "-target", "arm64-apple-ios26.0-simulator"]
    (folder / "Stub.swift").write_text(STUB, encoding="utf-8")
    subprocess.run([*swiftc, "-wmo", "-module-name", "SussurroCore", "-emit-module", "-emit-library", "-static", "-emit-module-path",
                    folder / "SussurroCore.swiftmodule", "-o", folder / "libSussurroCore.a", *ENGINE, folder / "Stub.swift"], check=True)
    subprocess.run([*swiftc, "-I", folder, "-L", folder, "-lSussurroCore", HERE / "main.swift",
                    "-o", folder / "replay"], check=True)


def spawn(options, tool, *arguments):
    # The old dictionary comes in streaks. Eight processes in a row are common.
    for _ in range(100):
        done = subprocess.run(["xcrun", "simctl", "spawn", options.simulator, tool, KEYBOARD, *map(str, arguments)], capture_output=True, text=True)
        if done.returncode != WRONG_DICTIONARY:
            if done.returncode:
                raise SystemExit(done.stderr.strip() or f"The replay stopped with status {done.returncode}")
            return done.stdout
    raise SystemExit(f"iOS never loaded its {options.state} Portuguese dictionary")


def describe(typed, first, report, examples, traced=False):
    unit = "traced typo" if traced else "key"
    print(f"\n{typed} text, {first} first: {100 * report['saved'] / report['letters']:.1f}% of letters saved, "
          f"{report['medianMS']:.3f} ms median and {report['p95MS']:.3f} ms p95 per {unit}")
    for kind, count in sorted(report["kinds"].items()):
        right, offered, wrong = (f"{100 * count[name] / count['tries']:.1f}%" for name in ("right", "offered", "wrong"))
        print(f"  {kind:14} {count['tries']:5} words  {right:>6} right  {offered:>6} offered  {wrong:>6} wrong ({count['wrong']})")
        if examples and count["examples"]:
            print("    " + ", ".join(count["examples"][:40]))


def write_unknown(options, tool, folder):
    """Ask several processes at once, because iOS needs about half a millisecond per word."""
    questions = {}
    for first in ("pt", "en"):
        words = (options.folder / f"{first}.txt").read_text(encoding="utf-8").split()
        for number in range(PROCESSES):
            questions[first, number] = folder / f"{first}-{number}.txt"
            questions[first, number].write_text("\n".join(words[number::PROCESSES]) + "\n", encoding="utf-8")
    with ThreadPoolExecutor(len(questions)) as pool:
        answers = list(pool.map(lambda key: spawn(options, tool, questions[key], key[0], 0, options.state, "unknown").split(), questions))
    for first, name in (("pt", "pt_br"), ("en", "en")):
        lines = {}
        for word in sorted(word for (language, _), answer in zip(questions, answers) if language == first for word in answer):
            lines.setdefault(without_accents(word)[0].lower(), []).append(word)
        text = "".join(" ".join(line) + "\n" for _, line in sorted(lines.items()))
        (HERE.parent / f"Unknown-{name}.txt").write_text(text, encoding="utf-8")
        print(name, len(text.split()), "words unknown to iOS")


def without_accents(word):
    return normalize("NFD", word).encode("ascii", "ignore").decode()


def accented_words():
    """Each listed Portuguese word that has an accent, by its form without one. Forms that a list has too are left out."""
    lines = {name: (KEYBOARD / f"Lexicon-{name}.txt").read_text(encoding="utf-8").splitlines() for name in ("pt_br", "en")}
    listed = {word.lower() for name in lines for line in lines[name] for word in line[3:].split(" ")}
    words = {}
    for line in lines["pt_br"]:
        # Octave f holds the vulgar words. They stay as typed, like the words after a question mark.
        if line[1] == "f" or line[2] == "?":
            continue
        for word in map(str.lower, line[3:].split(" ")):
            typed = without_accents(word)
            if typed not in listed:
                words.setdefault(typed, word)
    return words


def describe_accents(first, words, strips, examples):
    restored, offered, changed = 0, 0, []
    for line in strips.splitlines():
        typed, _, choices = line.partition(" →")
        choices = [choice.strip().lower() for choice in choices.split("|")]
        inserted = next((choice[:-1] for choice in choices if choice.endswith("*")), typed)
        restored += inserted == words[typed]
        offered += inserted == typed and words[typed] in choices
        if without_accents(inserted) != typed:
            changed.append(f"{typed}→{inserted} ({words[typed]})")
    print(f"{first} first: {len(words)} words without their accents, {restored} restored, {offered} offered, {len(changed)} turned into another word")
    if examples:
        print("  " + ", ".join(changed))


def completion_comparison(rows):
    """Bootstrap paired sentences, keeping all prefixes of each utterance together."""
    if [r["mode"] for r in rows] != ["baseline", "reorder", "retrieve", "split"]:
        raise ValueError("incomplete completion replay")
    baseline = rows[0]["sentences"]
    for row in rows:
        pairs = list(zip(baseline, row.pop("sentences"), strict=True))
        if not pairs or any(a[0] != b[0] for a, b in pairs) or row["spaceDifferences"] or not row["prefixes"]:
            raise ValueError("completion replay changed Space or has unmatched inputs")
        samples = [(a[0], b[1] - a[1]) for a, b in pairs if a[0]]
        if not samples or sum(n for n, _ in samples) != row["prefixes"]:
            raise ValueError("missing sentence counts")
        rng = random.Random(1129)
        differences = []
        for _ in range(2000):
            draw = rng.choices(samples, k=len(samples))
            differences.append(100 * sum(d for _, d in draw) / sum(n for n, _ in draw))
        differences.sort()
        row["delta95pp"] = [round(differences[i], 2) for i in (49, 1949)]
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--sentences", type=int, default=120)
    parser.add_argument("--simulator", default="booted")
    parser.add_argument("--state", choices=("modern", "old", "none"), default="modern")
    parser.add_argument("--completions", action="store_true", help="compare all tap-only modes on every nonempty proper prefix")
    parser.add_argument("--examples", action="store_true", help="list the wrong corrections")
    parser.add_argument("--accents", action="store_true", help="type every listed Portuguese word that has an accent without it")
    parser.add_argument("--taps", action="store_true", help="compare classic vs touch-coordinate decoding on noisy Gaussian taps")
    parser.add_argument("--typed", action="store_true", help="supply centered taps for the typed letters and time misspelled word boundaries")
    parser.add_argument("--strip", nargs="+", metavar="TEXT", help="only show the suggestions for these texts; * marks what Space inserts")
    parser.add_argument("--unknown", action="store_true", help="list the words that iOS does not know")
    options = parser.parse_args()
    # simctl starts the process inside the simulator, with a different working directory.
    options.folder = options.folder.resolve()
    if options.state == "none" and not options.completions:
        parser.error("--state none is available only with --completions")
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        build(folder)
        tool = folder / "replay"
        if options.completions:
            for typed in ("pt", "en"):
                for first in ("pt", "en"):
                    raw = spawn(options, tool, options.folder / f"{typed}.txt", first, options.sentences,
                                options.state, "completions")
                    for row in completion_comparison(json.loads(raw)):
                        print(json.dumps(dict(text=typed, priority=first, state=options.state, **row), sort_keys=True))
            return
        if options.unknown:
            write_unknown(options, tool, folder)
            return
        if options.taps:
            for first in ("pt", "en"):
                raw = spawn(options, tool, options.folder / f"{first}.txt", first, options.sentences, options.state, "taps")
                report = json.loads(raw)
                n = max(report["tries"], 1)
                pct = lambda k: f"{100 * report[k] / n:.1f}%"
                print(f"\n{first} text, {first} first taps (sigma=0.30 pitch): {report['tries']} mistyped trials")
                print(f"  classic: {pct('classicRight')} right ({report['classicRight']}), {pct('classicOffered')} offered, {pct('classicWrong')} wrong ({report['classicWrong']})")
                print(f"  touch  : {pct('touchRight')} right ({report['touchRight']}), {pct('touchOffered')} offered, {pct('touchWrong')} wrong ({report['touchWrong']})")
                print(f"  touch-only right: {report['touchOnlyRight']}, classic-only right: {report['classicOnlyRight']}, dead-center name rewrites: {report['deadCenterNameRewrites']}/{report['deadCenterNames']}")
                if options.examples:
                    print("  " + ", ".join(report["examples"][:30]))
                if report["deadCenterNameRewrites"]:
                    raise SystemExit("Dead-center unknown names were auto-rewritten in tap replay")
            return
        if options.strip or options.accents:
            words = accented_words()
            (folder / "texts.txt").write_text("\n".join(options.strip or words) + "\n", encoding="utf-8")
            for first in ("pt", "en"):
                strips = spawn(options, tool, folder / "texts.txt", first, 0, options.state, "strip")
                if options.strip:
                    print(f"{first} first\n{strips}")
                else:
                    describe_accents(first, words, strips, options.examples)
            return
        pairs = [("pt", "pt"), ("pt", "en"), ("en", "en"), ("en", "pt")]
        with ThreadPoolExecutor(len(pairs)) as pool:
            mode = "typed" if options.typed else "normal"
            replays = pool.map(lambda pair: spawn(options, tool, options.folder / f"{pair[0]}.txt", pair[1], options.sentences, options.state, mode), pairs)
            for (typed, first), text in zip(pairs, replays):
                describe(typed, first, json.loads(text), options.examples, options.typed)


if __name__ == "__main__":
    main()
