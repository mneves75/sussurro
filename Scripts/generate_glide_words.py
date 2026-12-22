"""Regenerate the two CC BY-SA 4.0 swipe indexes. See THIRD_PARTY_NOTICES.md."""
from hashlib import sha256
from pathlib import Path
from unicodedata import normalize
from urllib.request import urlopen

REVISION = "525f9b560de45753a5ea01069454e72e9aa541c6"
SOURCES = {
    "pt_br": "a61d6f2ede97c5daad5fb3907b72a228f0aff12668be6d24da590d20804fa611",
    "en": "5351ff405b1126ef555791dd4d9798a48e3e9a501a9fc481a9da957752cfb458",
}
OUTPUT = Path(__file__).resolve().parents[1] / "ios" / "SussurroKeyboard"

indexes = {}
for language, checksum in SOURCES.items():
    url = f"https://raw.githubusercontent.com/hermitdave/FrequencyWords/{REVISION}/content/2018/{language}/{language}_50k.txt"
    with urlopen(url, timeout=40) as response:
        data = response.read()
    if sha256(data).hexdigest() != checksum:
        raise ValueError(f"Upstream checksum changed for {language}")
    buckets = {}
    seen = set()
    # Existing candidates keep their original ranking. Add missing everyday terms last.
    common = (line.split()[0] for line in data.decode().splitlines())
    everyday = (OUTPUT / f"Everyday-{language}.txt").read_text(encoding="utf-8").split()
    for words, limit in ((common, 30_000), (everyday, None)):
        for term in words:
            word = normalize("NFC", term.lower())
            if word in seen:
                continue
            keys = normalize("NFD", word).encode("ascii", "ignore").decode()
            if not (2 <= len(word) <= 18 and word.isalpha() and len(keys) == len(word) and len(set(keys)) > 1):
                if limit is None:
                    raise ValueError(f"Unsupported {language} term: {term}")
                continue
            seen.add(word)
            buckets.setdefault(keys[0] + keys[-1], []).append(word)
            if len(seen) == limit:
                break
    lines = [key + " " + " ".join(words) for key, words in sorted(buckets.items())]
    indexes[language] = "\n".join(lines) + "\n"
    print(language, len(seen), "words,", len(lines), "endpoint pairs")

# Validate both languages before replacing either checked-in index.
for language, content in indexes.items():
    (OUTPUT / f"Glide-{language}.txt").write_text(content, encoding="utf-8")
