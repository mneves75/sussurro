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

for language, checksum in SOURCES.items():
    url = f"https://raw.githubusercontent.com/hermitdave/FrequencyWords/{REVISION}/content/2018/{language}/{language}_50k.txt"
    with urlopen(url, timeout=40) as response:
        data = response.read()
    if sha256(data).hexdigest() != checksum:
        raise ValueError(f"Upstream checksum changed for {language}")
    buckets = {}
    seen = set()
    for line in data.decode().splitlines():
        word = normalize("NFC", line.split()[0].lower())
        if not 2 <= len(word) <= 18 or not word.isalpha() or word in seen:
            continue
        keys = normalize("NFD", word).encode("ascii", "ignore").decode()
        if len(keys) != len(word) or len(set(keys)) == 1:
            continue
        seen.add(word)
        buckets.setdefault(keys[0] + keys[-1], []).append(word)
        if len(seen) == 30000:
            break
    lines = [key + " " + " ".join(words) for key, words in sorted(buckets.items())]
    (OUTPUT / f"Glide-{language}.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(language, len(seen), "words,", len(lines), "endpoint pairs")
