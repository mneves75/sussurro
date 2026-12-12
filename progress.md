# Sussurro 0.5.0 keyboard

- Fetched and fast-forwarded against origin/main at 841441f. Installed and launched the 0.4.1 (7) baseline on macOS and iMarcus.
- Chose bilingual by default. Both system dictionaries validate every ordinary word. The primary language orders results. Glide is optional and independent of autocorrection and Apple Intelligence.
- The public iOS spelling API supplies guesses, not a gesture recognizer. Match finger paths locally against key centers and separate, attributed frequency data. No text or gestures go to a service.
- Red-green seams measured with cccc before writing behavioral checks. KeyboardAutocorrectEngine.suggestions (34) protects legitimate mixed-language words and corrects typos. KeyboardGlideDecoder.suggestions (9) ranks sampled paths with noise, accents and repeated letters. These checks do not exercise hardware or live iOS dictionaries.
- Independent improve reviews found ambiguous contractions, stale suggestions and competing pending taps. See plans/README.md.
