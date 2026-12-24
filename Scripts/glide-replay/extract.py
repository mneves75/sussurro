"""Turn the How We Swipe logs (MIT, https://osf.io/sj67f/) into one stroke per line, in key units.

usage: python3 -I extract.py <swipelogs.zip> <strokes.tsv>

Columns: split, user, word, then x,y,ms triples. x counts key columns and y counts rows, both from the corner of the letters.
Users go to `tune` or `held` by a hash of their log name, so nobody is in both. Rejected attempts are left out.
"""
import sys
import zipfile
from hashlib import sha256


def strokes(lines):
    current = []
    for line in lines:
        fields = line.split(" ")
        if len(fields) < 12:
            continue
        event = fields[4]
        if event == "touchstart":
            current = [fields]
        elif current:
            current.append(fields)
            if event == "touchend":
                yield current
                current = []


def main():
    archive, output = sys.argv[1:]
    count = {"tune": 0, "held": 0}
    with zipfile.ZipFile(archive) as logs, open(output, "w", encoding="utf-8") as out:
        names = sorted((name for name in logs.namelist() if name.endswith(".log")), key=lambda name: sha256(name.encode()).digest())
        for user, name in enumerate(names):
            split = "tune" if user < 0.7 * len(names) else "held"
            for stroke in strokes(logs.read(name).decode("utf-8", "replace").splitlines()[1:]):
                word = stroke[0][10]
                # A failed attempt repeats its error flag in extra columns.
                if not (word.isascii() and word.isalpha()) or any(row[10:] != [word, "0"] for row in stroke):
                    continue
                began = int(stroke[0][1])
                points = [f"{10 * float(row[5]) / float(row[2]):.3f},{3 * float(row[6]) / float(row[3]):.3f},{int(row[1]) - began}" for row in stroke]
                out.write("\t".join([split, str(user), word.lower(), " ".join(points)]) + "\n")
                count[split] += 1
    print(count)


if __name__ == "__main__":
    main()
