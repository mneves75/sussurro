# Keyboard improvements

| Priority | Finding | User risk | Effort |
| --- | --- | --- | --- |
| 1 | [Two dictionaries](001-valid-words.md) | Unwanted replacements | Small |
| 2 | [Document identity](002-targets.md) | Editing another word | Small |
| 3 | [Touch ownership](003-glide.md) | Extra keystrokes | Medium |

The owner delegated decisions. All three changes are in scope for 0.5.0.

## After build 17

| Priority | Finding | User risk | Effort |
| --- | --- | --- | --- |
| 1 | [Keyboard decoding v2](004-keyboard-decoding-v2.md) | 16–24% of real swipes inserted nothing. Accents and typos in typed words are fixed in 0.11.0, and swipes in 0.12.0. The phone session and sentence context remain | Large, in two stages |

Plan 004 replaces the key-centre swipe fixtures as the acceptance evidence. It uses held-out real gestures and device counters instead.

## After build 22

[Keep the first word and the strip current](005-keyboard-reopen.md) covers dictionary loading, ambiguous accents, emoji mode and transient controls.

## Companion and recovery after build 27

| Order | Verified risk | Status at 8df20d3 |
| --- | --- | --- |
| 1 | [Recovery source removed before the clip was saved](007-audio-recovery.md) | Implemented, Swift boundary checks passed |
| 2 | [Request outliving cancellation](008-companion-cancellation.md) | Implemented, loopback checks passed |
| 3 | [Listener surviving a stop](009-companion-listeners.md) | Implemented, restart checks passed |

The three changes can be verified independently. Keep the local API port configurable. Port 8421 is the default. Increasing the client deadline alone would leave the server's short test window unchanged.

## Build 29 integration review

[English dictation and launch](007-english-dictation.md) covers ambiguous amounts, warm-up retries and the keyboard ledger. Its final fixtures were integrated in `b1f71dd`.

[Interrupted recovery, corrections and concurrent pairing](010-integrated-replay.md) records the independent checks added after plans 007–009. Implemented and verified at `5d3c2fe`.
