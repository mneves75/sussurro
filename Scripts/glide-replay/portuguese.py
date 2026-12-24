"""Draw Portuguese words with the errors of real English strokes, because no public Portuguese recordings exist.

usage: python3 -I portuguese.py <strokes.tsv> <Glide-pt_br.txt> <portuguese.tsv>

Each stroke keeps its distance from the ideal path, point by point, and its timing. Only the word changes, for one with a similar
number of keys. Every frequency octave is drawn equally often, which is close to how often people use the words.
Run it on calibrated rows. The output uses the plain rows of extract.py, so replay it with `plain`.
"""
import random
import sys
from unicodedata import normalize

KEYS = {letter: (x + offset, y) for y, (row, offset) in enumerate((("qwertyuiop", 0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)))
        for x, letter in enumerate(row)}
SAMPLES = 48


def resample(points):
    lengths = [0]
    for a, b in zip(points, points[1:]):
        lengths.append(lengths[-1] + ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** 0.5)
    result, i = [], 0
    for n in range(SAMPLES):
        target = lengths[-1] * n / (SAMPLES - 1)
        while i + 2 < len(points) and lengths[i + 1] < target:
            i += 1
        step = lengths[i + 1] - lengths[i]
        share = min(1, (target - lengths[i]) / step) if step else 0
        result.append([a + share * (b - a) for a, b in zip(points[i], points[i + 1])])
    return result


def ideal(word):
    return resample([KEYS[letter] for letter in word])


def main():
    strokes, words, output = sys.argv[1:]
    octaves = {}
    for line in open(words, encoding="utf-8"):
        octave = None
        for word in line.split()[1:]:
            if len(word) == 1:
                octave = word
            else:
                keys = normalize("NFD", word).encode("ascii", "ignore").decode()
                if set(keys) <= KEYS.keys():
                    octaves.setdefault(octave, {}).setdefault(min(len(keys), 10), []).append(keys)
    draw = random.Random(4)
    with open(output, "w", encoding="utf-8") as out:
        for line in open(strokes, encoding="utf-8"):
            if line.startswith("#"):
                continue
            split, user, word, path = line.rstrip("\n").split("\t")
            points = [[float(value) for value in point.split(",")] for point in path.split(" ")]
            if len(set(word)) < 2 or len(points) < 3:
                continue
            choices = draw.choice(list(octaves.values())).get(min(len(word), 10))
            if not choices:
                continue
            drawn = draw.choice(choices)
            real = resample([(x - 0.5, (y - 0.447) / 0.844, ms) for x, y, ms in points])
            moved = [f"{r[0] - a[0] + b[0] + 0.5:.3f},{r[1] - a[1] + b[1] + 0.5:.3f},{r[2]:.0f}" for r, a, b in zip(real, ideal(word), ideal(drawn))]
            out.write("\t".join([split, user, drawn, " ".join(moved)]) + "\n")


if __name__ == "__main__":
    main()
