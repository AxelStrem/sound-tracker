# Instrument Setup Guide

An **instrument** is defined by a JSON file in `instruments/` and a corresponding
folder of WAV/OGG files in `audio/{instrument_id}/`.

---

## Quick Start — Minimal Instrument

### 1. Create the JSON

`instruments/my-sound.json`:
```json
{
  "id": "my-sound",
  "name": "My Sound",
  "allowed_tracks": [1, 2, 3, 4, 5, 6, 7],
  "snippets": [
    {
      "id": "loop",
      "pulse": "90507030"
    }
  ]
}
```

### 2. Create the audio folder

```
audio/my-sound/loop/0/
├── l2.ogg       ← level 2 audio
├── l3.ogg       ← level 3 audio
└── l4.ogg       ← level 4 audio
```

That's it. The system auto-discovers the offset `0` and levels `2, 3, 4`.
Level 1 is silence — no file needed.

---

## JSON Reference

### Top-level fields

| Field | Required | Description |
|-------|----------|-------------|
| `id` | yes | Unique string identifier (matches folder name in `audio/`) |
| `name` | no | Human-readable display name (defaults to `id`) |
| `allowed_tracks` | yes | Array of track indices this instrument may be assigned to |
| `incompatible` | no | Array of instrument `id`s that cannot share the arrangement |
| `snippets` | yes | Array of snippet definitions (see below) |
| `effects` | no | Array of audio effects applied to this instrument's track bus |

### Snippet fields

| Field | Required | Description |
|-------|----------|-------------|
| `id` | yes | String identifier (matches folder name in `audio/{inst}/`) |
| `pulse` | yes | Pulse intensity string — one digit per beat (see below) |
| `notes` | no | Pitch annotations for harmony scoring (see below) |
| `beats` | no | Duration in beats (auto-derived from `pulse` length if omitted) |
| `offsets` | no | Available pitch offsets in semitones (auto-discovered from folders) |
| `levels` | no | Available intensity levels (auto-discovered from folders) |
| `silence_levels` | no | Levels that are explicitly silent (empty audio, no file needed) |

### Effects

Each effect in the `"effects"` array has this structure:

```json
{
  "type": "eq6",
  "params": {
    "band_0_db": [2.0, 1.0, 0.3, 0.0]
  }
}
```

| Field | Description |
|-------|-------------|
| `type` | Effect name: `"volume"`, `"compressor"`, `"reverb"`, or `"eq6"` |
| `params` | Map of parameter name → `[mean, std, p1_coef, p2_coef]` |

Each parameter value is computed as:
```
value = clamp( Normal(mean, std) + p1 × p1_coef + p2 × p2_coef,  min,  max )
```
- **mean / std**: sampled once per arrangement generation (normal distribution)
- **p1_coef / p2_coef**: continuous modulation from real-time p1/p2 sliders

Available effect types and their parameters:

#### `volume` — Bus gain control
`gain` — dB, range −80 to +24, default 0

#### `compressor` — Dynamics
`threshold` (dB, −60..0), `ratio` (1..30), `attack_us` (1..2000),
`release_ms` (1..5000), `gain` (dB, −60..60), `mix` (0..1)

#### `reverb` — Room/hall
`room_size` (0..1), `damping` (0..1), `wet` (0..1), `dry` (0..1),
`predelay_msec` (0..500), `spread` (0..1)

#### `eq6` — 6-band equaliser
`band_0_db` through `band_5_db` — each in dB, range −24..+24
(Actual band frequencies are fixed by Godot's EQ6 preset.)

---

## Pulse Strings

The `pulse` field is a string of digits `0`–`9` (one per beat) that defines
the **rhythmic intensity** of the snippet.

```
pulse: "90507030"
        ││││││││
        │││││││└─ beat 7: intensity 0 (rest)
        ││││││└── beat 6: intensity 3
        │││││└─── beat 5: intensity 0
        ││││└──── beat 4: intensity 7
        │││└───── beat 3: intensity 0
        ││└────── beat 2: intensity 5
        │└─────── beat 1: intensity 0
        └──────── beat 0: intensity 9 (strongest)
```

- `0` = rest/silence on that beat
- `9` = strongest pulse
- The length of the pulse string determines the snippet's duration in beats
- The pulse pattern is used to score how well snippets align when layered together

## Notes

The `notes` field describes what pitch(es) each beat plays, used for harmony
scoring between instruments.

Format: `"beat:note1,note2|beat:note3"`

```
"0:36|2:40|4:43"
  │     │     └─ beat 4 plays MIDI note 43
  │     └─────── beat 2 plays MIDI note 40
  └───────────── beat 0 plays MIDI note 36
```

Notes use **MIDI note numbers** (36 = C2, 60 = C4, etc.). Multiple notes on
one beat are comma-separated (chords). If omitted, the snippet contributes
no harmony signal to the arranger's scoring.

## Offsets

Offsets are **pitch transpositions in semitones**. The system discovers them
by scanning for numbered subdirectories under `audio/{inst}/{snip}/`.

```
audio/acid/sample1/
├── 0/     ← offset 0 (original pitch)
│   ├── l2.ogg
│   └── l3.ogg
├── 5/     ← offset 5 (+5 semitones)
│   └── l2.ogg
└── 7/     ← offset 7 (+7 semitones)
    └── l3.ogg
```

The arranger will randomly pick one of the available offsets per snippet slot.
You can also list offsets explicitly in JSON to override or restrict the
auto-discovered set.

## Levels

Levels represent **intensity/difficulty tiers**. Higher level numbers should
correspond to more complex/tense audio. The system discovers levels by
scanning for `l{level}.{ext}` files in each offset directory.

- Level 1 is **silence** by convention — no `l1.ogg` file is needed.
- Level 2+ should have audio files.
- Use `silence_levels` to mark additional levels as silent if needed.

## Full Example

```json
{
  "id": "acid",
  "name": "Acid",
  "allowed_tracks": [1, 2, 3, 4, 5, 6, 7],
  "incompatible": [],
  "effects": [
    {
      "type": "eq6",
      "params": {
        "band_0_db": [2.0, 1.0, 0.3, 0.0],
        "band_1_db": [0.0, 2.0, 0.0, 0.0],
        "band_3_db": [0.0, 1.0, 0.0, 0.0],
        "band_4_db": [1.0, 2.0, 0.0, 0.1],
        "band_5_db": [2.0, 2.0, 0.1, 0.0]
      }
    },
    {
      "type": "compressor",
      "params": {
        "threshold": [-18.0, 4.0, 0.0, 0.2],
        "ratio":     [4.0, 1.0, 0.0, 0.0],
        "attack_us": [15.0, 5.0, 0.0, 0.0],
        "release_ms":[150.0, 30.0, 0.0, 0.1],
        "gain":      [2.0, 1.0, 0.1, 0.0],
        "mix":       [1.0, 0.0, 0.0, 0.0]
      }
    },
    {
      "type": "reverb",
      "params": {
        "room_size":     [0.35, 0.1, 0.0, 0.1],
        "damping":       [0.6, 0.1, 0.0, 0.0],
        "wet":           [0.22, 0.07, 0.0, 0.05],
        "dry":           [0.9, 0.05, 0.0, 0.0],
        "predelay_msec": [80.0, 20.0, 0.0, 0.0],
        "spread":        [0.7, 0.15, 0.0, 0.1]
      }
    },
    {
      "type": "volume",
      "params": { "gain": [-4.0, 1.0, 0.2, 0.0] }
    }
  ],
  "snippets": [
    {
      "id": "sample1",
      "pulse": "93509350",
      "notes": "0:36"
    }
  ]
}
```

This defines an instrument named "Acid" that:
- Can be placed on tracks 1–7
- Has one snippet with an 8-beat pulse pattern, pitched at MIDI 36
- Gets an EQ6 → Compressor → Reverb → Volume effect chain on its track bus
- Offsets and levels are auto-discovered from `audio/acid/sample1/*/`
