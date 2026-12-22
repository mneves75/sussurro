#!/usr/bin/env bash
# Re-encode the landing-page films from lossless or archival masters.
# Usage: Scripts/encode_films.sh MASTER_DIR
#   MASTER_DIR holds sussurro-{festa,voo}-{pt-BR,en-US}.mp4 masters.
# Writes docs/assets/filmes/<name>.mp4 (H.264, every browser) and <name>.av1.mp4
# (AV1 10-bit, chosen by app.js when the browser decodes it smoothly).
set -euo pipefail

masters="${1:?master directory}"
out="$(cd "$(dirname "$0")/.." && pwd)/docs/assets/filmes"
audio=(-c:a aac_at -b:a 96k)

for film in festa voo; do
  for lang in pt-BR en-US; do
    name="sussurro-$film-$lang"
    src="$masters/$name.mp4"
    ffmpeg -v error -y -i "$src" -map 0:v -map 0:a \
      -c:v libx264 -preset slower -crf 25 -profile:v high -pix_fmt yuv420p -tune animation -x264-params aq-mode=3 \
      "${audio[@]}" -movflags +faststart "$out/$name.mp4.tmp.mp4"
    ffmpeg -v error -y -i "$src" -map 0:v -map 0:a \
      -c:v libsvtav1 -preset 5 -crf 46 -g 240 -pix_fmt yuv420p10le -svtav1-params tune=0 \
      "${audio[@]}" -movflags +faststart "$out/$name.av1.mp4.tmp.mp4"
    mv "$out/$name.mp4.tmp.mp4" "$out/$name.mp4"
    mv "$out/$name.av1.mp4.tmp.mp4" "$out/$name.av1.mp4"
  done
done
