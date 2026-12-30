# What the keyboard replay actually found

29 December 2026 · [Plan](011-hex-keyboard-dictation.md) · [Source review](011-hex-source-review.md)

**We can improve the order of suggestions without making Space more aggressive.** A small offline test found 50 gains and 12 losses across 496 eligible prefixes when text and priority matched. This is a reason to run a larger trial. It gives no evidence of a change in typing speed on a phone.

## Baseline at 0495ebf

Ran the repository's [Swift suggestion engine](../Scripts/keyboard-replay/main.swift) via [replay.py](../Scripts/keyboard-replay/replay.py) with the iPhone 18 Pro simulator on iOS 27.3, Xcode 27.3 and Swift 6.4.4. Used the two [30-sentence files](../Scripts/keyboard-replay/sentences), empty personal inputs and the system checker. Reused one optimized build across modes, sequentially under the host lock. Clang emitted a sysroot warning mentioning macOS 27.3 for the simulator target. The selected SDK path was iPhoneSimulator27.3. The simulator processes ran and passed the spelling-state probes. Treat timings as diagnostic.

### Centered typed input

The correct-input control preserved all 210 Portuguese and 221 English attempts for **every** priority and system dictionary state. Those are repeated inputs. The error rows below exclude correct-input controls. “Unchanged” includes cases where the intended choice was available by tapping. “Wrong” means the engine would automatically replace the input with something other than the corpus target. The three outcome columns sum to the trial count.

| Text | Priority | iOS dictionary | Trials | Fixed | Unchanged | Wrong | Offered among unchanged | p95 ms |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| PT | PT | Modern | 639 | 391 | 239 | 9 | 172 | 6.795 |
| PT | EN | Modern | 639 | 390 | 240 | 9 | 173 | 6.019 |
| EN | EN | Modern | 582 | 417 | 159 | 6 | 100 | 4.770 |
| EN | PT | Modern | 582 | 417 | 159 | 6 | 100 | 5.658 |
| PT | PT | Old | 639 | 393 | 237 | 9 | 171 | 4.871 |
| PT | EN | Old | 639 | 392 | 238 | 9 | 172 | 4.720 |
| EN | EN | Old | 582 | 417 | 159 | 6 | 100 | 3.884 |
| EN | PT | Old | 582 | 417 | 159 | 6 | 100 | 4.083 |

The 95th percentile (p95) times a traced mistyped word at the decision boundary. It excludes touch delivery, UIKit layout and the receiving app. It is a different statistic from [historical per-key timings](../docs/ios-benchmarks.md). Single runs cannot establish a speed regression.

Portuguese with Portuguese first had six wrong substitutions on two-slip inputs and three on a missing final letter. Examples include `cpnformar → conformar` when the target was “confirmar” and `celula → célula` when the target was “celular”. The second example can be a perfectly sensible accent correction in another sentence. In English, `sould → would` missed “should”. Keep the full sentence when adjudicating synthetic errors. Do not create a blanket replacement for a single example.

### Simulated finger offsets

With the modern dictionary and matching priority, the seeded Gaussian test uses a spread of 0.30 key pitches. Each row uses the same noisy letters with and without touch information. The name controls are separate.

| Text | Trials | Fixed without → with touch | Unchanged without → with touch | Wrong without → with touch | Centered names rewritten with touch |
| --- | ---: | ---: | ---: | ---: | ---: |
| PT | 77 | 47 → 58 | 30 → 19 | 0 → 0 | 0/5 |
| EN | 100 | 63 → 79 | 33 → 19 | 4 → 2 | 0/5 |

Touch evidence already helps. Five name controls per language leave a lot of uncertainty. These simulated points do not validate handling of physical touches or adaptive personalization.

### Recorded English gestures

Ran [swipes.py](../Scripts/keyboard-replay/swipes.py) through its build helper and [Swift driver](../Scripts/keyboard-replay/swipes.swift) twice with the same 500 recorded strokes on this Mac. No words were excluded. CPU timing uses the first 300, one at a time. The decoder receives no surrounding sentence. The replay compares normalized spelling.

| Priority | Empty | Top 1 | Top 3 | Median CPU | p95 CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| EN | 0% | 423/500 (84.6%) | 460/500 (92.0%) | 4.2 ms | 7.5 ms |
| PT | 0% | 370/500 (74.0%) | 436/500 (87.2%) | 4.5 ms | 8.3 ms |

Changing priority alone cost 53 first choices on English strokes. This test cannot establish the inverse effect on Portuguese. Measure both directions before reducing the preference. It also misses real lifts, event coalescing, accents and how long the host takes to display a word.

### What a user would be offered

The strip probe omits the literal and marks automatic changes with an asterisk. Both dictionary states and priorities gave these same example outcomes except where specified.

| Before the cursor | Observed | Meaning |
| --- | --- | --- |
| `meu pais` / `meus pais` | `país*` / `país` offered only | Preserve the second literal. |
| `Agora faca` / `uma faca` | `faça*` / `faça` offered only | Protect the noun while helping the verb. |
| `mostrarao`, `freind` | `mostrarão*`, `friend*` | Preserve tense and transposition fixes. |
| `transcri` | PT first offers “transcrição”, EN first offers “transcript” | Both require tapping. |
| `bom di`, `good mor` | “disse” before “dia”, “more” before “morning” | Both intended words are available. Reordering can help. |
| `obrigado pe` | “pelo”, “pessoas” | If the speaker means “pela”, swapping slots cannot recover it. Evaluate candidate retrieval separately. |

## Ordering experiment

**Prediction made before scoring.** The previous word should make the desired completion more likely to come first. Freeze the existing two alternatives, require a strictly better stored pair for the second and change nothing else. Count any first choice lost. No edits were applied to a field, codebase engine or word list.

Consider each lowercase alphabetic target with at least four letters and an alphabetic previous token. Take two and three typed letters, retaining real sentence context. Keep only two distinct positions occupied by alphabetic longer completions of the prefix. This excludes the replay's starred automatic choices. For both priorities use the asset for the **known sentence language**. This optimistic assumption isolates ranking from language detection. A production keyboard has no such label.

| Text | Priority | Prefixes | Eligible | Target in either slot | First before → after | Gains | Losses | Total swaps |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| PT | PT | 296 | 256 | 117 | 74 → 95 | 26 | 5 | 39 |
| PT | EN | 296 | 257 | 116 | 73 → 93 | 25 | 5 | 38 |
| EN | EN | 278 | 240 | 112 | 76 → 93 | 24 | 7 | 51 |
| EN | PT | 278 | 240 | 112 | 76 → 93 | 24 | 7 | 51 |

With matching priority this moves first place from 150/496 (30.2%) to 188/496 (37.9%). Only 229/496 even contain the target. For 267 the target is absent. Of 90 swaps, 28 change one miss into another. Count these too. A two-slot ranker cannot improve recall. The two prefixes from one word are correlated and the corpus is small and already familiar. This is exploratory evidence, with no new independent holdout, observed typing-time gain or direct comparison to the Hex app.

## Reproduce the baseline

Run at the pinned Sussurro revision with a booted iPhone 18 Pro simulator. The standard CLI rebuilds per call. The run above used the same build and spawn helpers, reusing binaries and retaining the raw outcome counts. Inspect `tries - right - wrong` for unchanged inputs. Reject a failed dictionary-state probe or zero counts. Run the commands serially.

```sh
sentences=Scripts/keyboard-replay/sentences
for state in modern old; do
  agent-test-lock -- python3 Scripts/keyboard-replay/replay.py "$sentences" --typed --state "$state" --examples || exit 1
  agent-test-lock -- python3 Scripts/keyboard-replay/replay.py "$sentences" --state "$state" --strip \
    "meu pais" "meus pais" "Agora faca" "uma faca" mostrarao freind transcri bota bots Flamengo \
    concerteza "good mor" "bom di" "obrigado pe" || exit 1
done
agent-test-lock -- python3 Scripts/keyboard-replay/replay.py "$sentences" --taps || exit 1
for priority in en pt; do
  agent-test-lock -- python3 Scripts/keyboard-replay/swipes.py --first "$priority" || exit 1
done
```

## Reproduce the ordering experiment

Use a clean local checkout of the [pinned Hex tree](https://github.com/anomalyco/hex/tree/584c4c7bea9ff39c9fd392c3b756ead5ab5cc5f0) as a read-only data source. Run the following Python 3 listing from Sussurro under `agent-test-lock -- python3 -B <listing.py> <hex-checkout>` with the simulator booted. It reads the two [HXTM v3 layouts](https://github.com/anomalyco/hex/blob/584c4c7bea9ff39c9fd392c3b756ead5ab5cc5f0/ios/HEXShared/FullKeyboard/TypingDecoder.swift#L27-L70) without importing or building any Hex code. Costs are in eighths of a natural log unit. The margin of seven is the Swift completion path's frequency fallback. The swap rule is our narrow experiment.

Output gives language, model bytes, words and pairs, followed by each row in the column order above with before and after separate. It deliberately does not output text or touch positions.

<details>
<summary>Exact offline probe used for the table</summary>

```python
from pathlib import Path
from struct import unpack_from
from types import SimpleNamespace
import subprocess, sys, tempfile
sys.path.insert(0, str(Path("Scripts/keyboard-replay").resolve()))
import replay

root = Path(sys.argv[1])
sha = subprocess.check_output(["git", "-C", root, "rev-parse", "HEAD"], text=True).strip()
assert sha == "584c4c7bea9ff39c9fd392c3b756ead5ab5cc5f0"

def pairs(lang):
    b = (root / "ios/HEXKeyboard/TypingModel" / (lang + ".hextm")).read_bytes()
    magic, version, n, m, size, k, tag = unpack_from("<4s5I4s", b)
    assert (magic, version, tag.strip(b"\0").decode()) == (b"HXTM", 3, lang)
    letters = {b[i+4]: chr(unpack_from("<I", b, i)[0]) for i in range(28, 28+8*k, 8)}
    def ints(count, start):
        return unpack_from(f"<{count}I", b, start)
    off = ints(n+1, 28+8*k)
    uni = 28+8*k+4*(n+1)
    rows = (uni+n+3) & ~3
    row = ints(n+1, rows)
    follower = ints(m, rows+4*(n+1))
    cost = rows+4*(n+1+m)
    blob = b[cost+m:]
    assert len(blob) == size == off[-1] and row[-1] == m
    ids = {"".join(letters[x] for x in blob[l:r]): i for i,(l,r) in enumerate(zip(off,off[1:]))}
    assert len(ids) == n
    print(lang, len(b), n, m)
    def prefer_second(previous, first, second):
        if any(word not in ids for word in (previous, first, second)):
            return False
        a, x, y = map(ids.get, (previous, first, second))
        scores = {follower[i]: b[cost+i] for i in range(row[a],row[a+1])}
        return y in scores and scores[y] < min(scores.get(x, 256), b[uni+x]+7, b[uni+y]+7)
    return prefer_second

with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    replay.build(folder)
    options = SimpleNamespace(state="modern", simulator="booted")
    for lang in ("pt", "en"):
        prefer = pairs(lang)
        cases = []
        for sentence in (replay.HERE / "sentences" / (lang+".txt")).read_text().splitlines():
            words = sentence.split()
            for i, word in enumerate(words):
                if i and word.isalpha() and word.islower() and len(word) >= 4 and words[i-1].isalpha():
                    for length in (2, 3):
                        cases.append((" ".join(words[:i]+[word[:length]]), words[i-1].lower(), word))
        inputs = folder / "cases.txt"
        inputs.write_text("".join(case[0]+"\n" for case in cases))
        for priority in ("pt","en"):
            output = replay.spawn(options, folder/"replay", inputs, priority, 0, "modern", "strip")
            lines = output.splitlines()
            assert len(lines) == len(cases) > 0
            eligible = top = offered = wins = losses = swaps = 0
            for line, (prompt, prev, expected) in zip(lines, cases):
                shown, sep, result = line.partition(" →")
                assert sep and shown == prompt
                candidates = result.strip().lower().split(" | ")
                prefix = prompt.split()[-1]
                if len(candidates) != 2 or any(not c.isalpha() or not c.startswith(prefix)
                                              or c == prefix for c in candidates):
                    continue
                x, y = candidates
                eligible += 1
                top += x == expected
                offered += expected in candidates
                if prefer(prev, x, y):
                    swaps += 1
                    wins += y == expected
                    losses += x == expected
            assert 0 < eligible <= len(cases) and 0 <= top+wins-losses <= offered
            print(lang, priority, len(cases), eligible, offered, top, top+wins-losses, wins, losses, swaps)
```

</details>
