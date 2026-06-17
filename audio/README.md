# Audio Folder Convention

The soundtrack system discovers audio files automatically using this folder structure.
**You never need to write paths in JSON — just place files in the right folders.**

## Structure

```
audio/
└── {instrument_id}/           # e.g. "kick"
    └── {snippet_id}/           # e.g. "kick_basic"
        └── {offset}/           # pitch offset in semitones: 0, 3, 5, etc.
            ├── l1.ogg          # main sound, level 1 (required)
            ├── l2.ogg          # main sound, level 2
            ├── l3.ogg          # main sound, level 3
            ├── l1_drop_out.ogg # drop-out variant, level 1 (optional)
            ├── l2_drop_out.ogg # drop-out variant, level 2 (optional)
            ├── l1_drop_in.ogg  # drop-in variant, level 1 (optional)
            └── l2_drop_in.ogg  # drop-in variant, level 2 (optional)
```

## Supported Formats

- `.ogg` (recommended — Vorbis)
- `.wav`
- `.mp3`

## Level Fallback

When the soundtrack needs audio for level N but no file exists:
1. Try level N (exact match)
2. Try level N-1
3. Try level N-2 ...
4. Down to level 1

## Drop-out / Drop-in

- **Drop-out**: played when a snippet ends at the loop boundary AND a level switch is pending.
  If the snippet already started playing before the level switch signal, drop-out is skipped.
- **Drop-in**: played at beat 0 of the first loop after a level switch.

Both fall back to the main sound at the same level, then lower levels, if no drop file exists.

## Tails / Fade-outs

Audio files can be **longer** than the snippet's beat duration. The system only uses the
beat count for scheduling — the audio plays to its natural end. This allows reverb tails,
fade-outs, etc. Multiple overlapping players per track handle this automatically.
