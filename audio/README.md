# Audio Folder Convention

The soundtrack system discovers audio files automatically using this folder structure.
**You never need to write paths in JSON — just place files in the right folders.**

Offsets and levels are **inferred from the folder structure** — you do not need to
list them in the instrument JSON.  The system scans `audio/{instrument_id}/{snippet_id}/`
for numbered subdirectories (offsets) and `l{level}.{ext}` files within them (levels).

## Structure

```
audio/
└── {instrument_id}/           # e.g. "kick"
    └── {snippet_id}/           # e.g. "kick_basic"
        └── {offset}/           # pitch offset in semitones: 0, 3, 5, …
            ├── l2.ogg          # main sound, level 2
            ├── l3.ogg          # main sound, level 3
            ├── l2_drop_out.ogg # drop-out variant, level 2 (optional)
            ├── l3_drop_out.ogg # drop-out variant, level 3 (optional)
            ├── l2_drop_in.ogg  # drop-in variant, level 2 (optional)
            └── l3_drop_in.ogg  # drop-in variant, level 3 (optional)
```

## Supported Formats

- `.ogg` (recommended — Vorbis)
- `.wav`
- `.mp3`

## Offsets & Levels

- **Offsets** map to numbered subdirectories under the snippet folder (e.g. `0/`, `3/`, `5/`).
  They represent pitch offsets in semitones.
- **Levels** map to files named `l{level}.{ext}` inside each offset directory.
  Level 1 means silence — the system does **not** look for an `l1.ogg` file.
  If a level resolves to 1 and no `silence_levels` are configured, the slot is silent.

Both offsets and levels are auto-discovered by scanning the filesystem. You can
override them in JSON if needed, but normally **you don't need to specify them**.

## Level Fallback

When the soundtrack needs audio for level N but no file exists:
1. Try level N (exact match)
2. Try level N−1
3. Try level N−2 … (skipping silence_levels)
4. Down to level 2

Level 1 is always silence by convention — no audio file is needed.

## Drop-out / Drop-in

- **Drop-out**: played when a snippet ends at the loop boundary AND a level switch is pending.
  If the snippet already started playing before the level switch signal, drop-out is skipped.
- **Drop-in**: played at beat 0 of the first loop after a level switch.

Both fall back to the main sound at the same level, then lower levels, if no drop file exists.

## Tails / Fade-outs

Audio files can be **longer** than the snippet's beat duration. The system only uses the
beat count for scheduling — the audio plays to its natural end. This allows reverb tails,
fade-outs, etc. Multiple overlapping players per track handle this automatically.
