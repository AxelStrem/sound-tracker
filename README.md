# SoundTracker

Procedural music generation for Godot 4.7+. Generates arrangements from a library of instrument snippets using seed-based RNG, plays them back on a dedicated audio bus hierarchy with per-track effects and optional multiband OTT compression.

## Quick start

```gdscript
# 1. Load configuration and instruments
Soundtrack.configure("res://config/soundtrack_config.json")
Soundtrack.load_instruments([
    "res://instruments/kick.json",
    "res://instruments/bass.json",
    "res://instruments/pad.json",
])

# 2. Generate arrangement candidates
var candidates = Soundtrack.generate_candidates(20)
# candidates is Array[ArrangementCandidate], sorted by total_score() descending

# 3. Pick one and play
Soundtrack.set_arrangement(candidates[0])
Soundtrack.play()
```

## Project setup

### Autoload

SoundTracker registers itself as a **global autoload singleton** named `Soundtrack`. Add this to your `project.godot`:

```ini
[autoload]
Soundtrack="*res://src/soundtrack.gd"
```

You do **not** need to add a `Soundtrack` node to any scene — the autoload handles everything.

### Audio bus layout (important)

Soundtrack **creates and manages its own audio buses at runtime** via
`AudioServer.add_bus()`. It does **not** modify your `default_bus_layout.tres`.

**Key concept:** In Godot 4, the editor runs games as a **separate OS process**
(`godot.exe --remote-debug --scene ...`). The editor and the game each have
their own `AudioServer` singleton. When your game calls `AudioServer.add_bus()`,
only the game's AudioServer is affected — the editor's Audio tab (which shows
the editor's AudioServer) never changes.

**This means the Audio tab CANNOT show runtime audio activity.** Its meters
and sliders are for the editor's own AudioServer, which processes editor
audio previews only — not the running game.

**How it works at runtime (game process):**

```
[Game's AudioServer — completely separate from the editor's]
  Master                   (engine default)
  Music        → Master    (created by Soundtrack from soundtrack_target_bus)
  Soundtrack   → Music
  BandLow      → Soundtrack   (if multiband enabled)
  BandMid      → Soundtrack
  BandHigh     → Soundtrack
  Mix          → [splits to band buses]
  track_0      → Mix
  ...
  track_7      → Mix
```

**Important notes:**

- **Ignore the Audio tab while the game is running.** It shows the editor's
  AudioServer (static `.tres` layout), not the game's runtime buses. This is
  by design in Godot 4.

- Volume control is via `Soundtrack.set_volume_db(db)`. Wire this to your
  in-game settings/options menu.

- For debugging, the console prints `=== Audio Bus Topology ===` on every
  `set_arrangement()` call. Call `Soundtrack.log_volume()` to verify routing.

- Use `soundtrack_target_bus` in your config to name Soundtrack's output bus
  (e.g. `"Music"`). If the bus doesn't exist at runtime, Soundtrack creates it
  automatically, routed to `Master`.

- Do **not** name your own editor buses `Soundtrack`, `Mix`, `track_0`–`track_N`,
  `BandLow`, `BandMid`, or `BandHigh` — Soundtrack cleans up and recreates buses
  with those names on every `set_arrangement()` call.

### Quick test: verify routing

```gdscript
Soundtrack.log_volume()            # prints current output bus volume
Soundtrack.set_volume_db(-80.0)    # should go silent
await get_tree().create_timer(1.0).timeout
Soundtrack.set_volume_db(0.0)      # should come back
```

If muting works, the routing is correct — the game's audio is flowing properly.

### Volume & monitoring

```gdscript
# Set volume in dB (linear_to_db(0.5) ≈ −6 dB)
Soundtrack.set_volume_db(-6.0)

# Print runtime bus volumes to console
Soundtrack.log_volume()
```

The `set_volume_db()` / `log_volume()` methods target the bus named by
`soundtrack_target_bus` in your config.

## API reference

### Soundtrack (global autoload)

| Method | Description |
|---|---|
| `configure(path: String)` | Load `SoundtrackConfig` from a JSON file |
| `load_instruments(paths: Array[String])` | Load instrument definitions from JSON files |
| `generate_candidates(count: int = 20) -> Array` | Generate `count` arrangement candidates. Returns `Array[ArrangementCandidate]` sorted by `total_score()` descending. |
| `generate_one()` | Generate a single candidate (convenience). Returns `ArrangementCandidate` or `null`. |
| `score_arrangement(arr) -> Dictionary` | Score an existing arrangement. Returns `{pulse: float, harmony: float}`. |
| `set_arrangement(candidate_or_arrangement)` | Load an arrangement for playback. Accepts an `ArrangementCandidate` or raw `Arrangement`. |
| `play()` | Start playback. Must call `set_arrangement()` first. |
| `stop()` | Stop playback immediately. |
| `next_level()` | Smoothly advance to the next intensity level at the next loop boundary. |
| `get_state() -> Dictionary` | Returns `{playing, current_level, current_beat, beat_fraction, loop_beats, bpm}`. |
| `get_current_arrangement()` | Get the currently playing `Arrangement` (or null). |
| `get_best_candidate()` | Get the top candidate from the last `generate_candidates()` call. |
| `get_candidate(index: int)` | Get the Nth candidate from the last generation run. |
| `set_modulation(p1: float, p2: float)` | Set realtime modulation parameters (-1 to 1). These feed into all effect chains. |
| `set_volume_db(db: float)` | Set the output volume (dB) on the bus named by `soundtrack_target_bus` in config. |
| `log_volume()` | Print the current output bus and Master bus volumes to the console (debug builds only). |

**Signals:**

| Signal | Description |
|---|---|
| `level_changed(new_level: int)` | Emitted when the intensity level changes |

### ArrangementCandidate

| Field | Description |
|---|---|
| `arrangement` | The `Arrangement` object |
| `pulse_score: float` | 0–1, rhythm alignment quality |
| `harmony_score: float` | 0–1, note harmony quality |
| `total_score() -> float` | `(pulse_score + harmony_score) / 2.0` |

### Arrangement

| Field | Description |
|---|---|
| `tracks: Array` | Array of `TrackArrangement` |
| `loop_beats: int` | Loop length in beats |
| `bpm: int` | Tempo |

### TrackArrangement

| Field | Description |
|---|---|
| `track_index: int` | 0-based track number |
| `instrument_id: String` | Which instrument plays on this track |
| `slots: Array` | Array of `SnippetSlot` |

### SnippetSlot

| Field | Description |
|---|---|
| `snippet_id: String` | Which snippet to play |
| `offset: int` | Pitch offset in semitones (0–11) |
| `start_beat: int` | Beat index where this snippet starts |

## Example: game integration

```gdscript
# In your game's ready() or a GameManager node:

func _ready() -> void:
    # Configure Soundtrack once
    Soundtrack.configure("res://config/soundtrack_config.json")
    Soundtrack.load_instruments([
        "res://instruments/kick.json",
        "res://instruments/bass.json",
        "res://instruments/pad.json",
    ])

    # Connect the level-changed signal
    Soundtrack.level_changed.connect(_on_level_changed)


func start_music() -> void:
    # Pick a random seed for variety
    Soundtrack.config.rng_seed = randi()
    var candidates = Soundtrack.generate_candidates(20)
    if candidates.is_empty():
        return
    Soundtrack.set_arrangement(candidates[0])
    Soundtrack.play()


func _on_level_changed(new_level: int) -> void:
    # Level 1 = calm, Level 2 = medium, Level 3+ = intense
    # Use this to trigger gameplay changes
    print("Music intensity level: %d" % new_level)


func _process(_delta: float) -> void:
    # Drive modulation from gameplay values
    Soundtrack.set_modulation(
        _get_player_health_normalized(),   # p1: e.g. health
        _get_enemy_density_normalized()    # p2: e.g. enemy count
    )


func stop_music() -> void:
    Soundtrack.stop()


func set_music_volume(linear: float) -> void:
    # Uses the bus named by soundtrack_target_bus in your config.
    Soundtrack.set_volume_db(linear_to_db(linear))
```

## Configuration files

### soundtrack_config.json

```json
{
    "loop_beats": 16,
    "bpm": 114,
    "track_count": 8,
    "seed": 12345,
    "required_tracks": [0, 3, 7],
    "soundtrack_target_bus": "Master",
    "bus_index_offset": 0,
    "effects": [
        {
            "type": "compressor",
            "params": {
                "threshold": [-6.0, 2.0, 0.0, 0.3],
                "ratio": [2.5, 0.5, 0.0, 0.1],
                "attack_us": [30.0, 5.0, 0.0, 0.0],
                "release_ms": [200.0, 30.0, 0.0, 0.0],
                "gain": [3.0, 1.0, 0.0, 0.1],
                "mix": [1.0, 0.0, 0.0, 0.0]
            }
        }
    ],
    "multiband": {
        "enabled": true,
        "amount": 0.6,
        "output_gain_db": 0.0,
        "low": {
            "threshold_db": -24.0, "ratio": 8.0,
            "attack_us": 2000.0, "release_ms": 80.0,
            "upward_threshold_db": -40.0, "upward_ratio": 3.0,
            "upward_attack_us": 8000.0, "upward_release_ms": 200.0,
            "gain_db": 14.0
        },
        "mid": {
            "threshold_db": -24.0, "ratio": 6.0,
            "attack_us": 2000.0, "release_ms": 100.0,
            "upward_threshold_db": -40.0, "upward_ratio": 2.5,
            "upward_attack_us": 8000.0, "upward_release_ms": 250.0,
            "gain_db": 12.0
        },
        "high": {
            "threshold_db": -28.0, "ratio": 10.0,
            "attack_us": 1000.0, "release_ms": 60.0,
            "upward_threshold_db": -44.0, "upward_ratio": 3.5,
            "upward_attack_us": 5000.0, "upward_release_ms": 150.0,
            "gain_db": 16.0
        }
    }
}
```

#### Config fields

| Field | Type | Default | Description |
|---|---|---|---|
| `loop_beats` | int | 32 | Loop length in beats |
| `bpm` | int | 120 | Tempo |
| `track_count` | int | 8 | Number of parallel audio tracks |
| `seed` | int | 0 | RNG seed (same seed = same arrangement). Override at runtime with `Soundtrack.config.rng_seed = randi()`. |
| `required_tracks` | int[] | [0] | Track indices that must have an instrument assigned |
| `soundtrack_target_bus` | string | "Master" | Which bus the Soundtrack bus sends to |
| `bus_index_offset` | int | 0 | First index used for Soundtrack buses (0 = append after existing buses) |
| `effects` | array | [] | Soundtrack bus effects (same format as instrument effects) |
| `multiband` | object | null | Multiband OTT compressor settings |
| `multiband.enabled` | bool | false | Enable multiband compression |
| `multiband.amount` | float | 1.0 | OTT depth: 0.0 = dry, 1.0 = full |
| `multiband.output_gain_db` | float | 0.0 | Final gain on the Soundtrack bus |

#### Per-band settings (multiband.low / .mid / .high)

| Field | Type | Default | Description |
|---|---|---|---|
| `threshold_db` | float | -24 | Downward compression threshold |
| `ratio` | float | 8 | Downward compression ratio |
| `attack_us` | float | 2000 | Attack in μs |
| `release_ms` | float | 80 | Release in ms |
| `upward_threshold_db` | float | -40 | Upward compression threshold (Godot fork only) |
| `upward_ratio` | float | 3 | Upward compression ratio |
| `upward_attack_us` | float | 8000 | Upward attack in μs |
| `upward_release_ms` | float | 200 | Upward release in ms |
| `gain_db` | float | 14 | Makeup gain applied to the band |

### Instrument JSON format

```json
{
    "id": "bleeps",
    "name": "Bleeps",
    "allowed_tracks": [1, 2, 3, 4, 5, 6, 7],
    "incompatible": [],
    "probability": 1.0,
    "effects": [
        {
            "type": "reverb",
            "params": {
                "room_size": [0.85, 0.05, 0.0, 0.05],
                "damping": [0.25, 0.08, 0.0, 0.0],
                "wet": [0.65, 0.08, 0.0, 0.1],
                "dry": [0.7, 0.05, 0.0, 0.0],
                "predelay_msec": [50.0, 15.0, 0.0, 0.0],
                "spread": [0.95, 0.05, 0.0, 0.0]
            }
        }
    ],
    "snippets": [
        {
            "id": "riff1",
            "beats": 4,
            "pulse": "2210",
            "notes": "0:36,48|1:36|2:48",
            "offsets": [0, 5],
            "levels": [1, 2],
            "silence_levels": [],
            "probability": 1.0
        }
    ]
}
```

| Field | Type | Description |
|---|---|---|
| `id` | string | Unique instrument id |
| `name` | string | Display name |
| `allowed_tracks` | int[] | Track indices this instrument can be placed on |
| `incompatible` | string[] | Instrument ids that cannot share the arrangement |
| `probability` | float | Weight for random selection (0 = inactive) |
| `effects` | array | Per-instrument effect chain (reverb, eq6, compressor, volume, etc.) |
| `snippets` | array | Audio snippet definitions |

**Effect parameter format:** `[base, stddev, p1_coef, p2_coef]` — the runtime value for each effect parameter is computed as:

```
value = clamp(base + sample(stddev) + p1 * p1_coef + p2 * p2_coef, min, max)
```

Where `sample(stddev)` is a normal-distribution sample applied once at setup time, and `p1`/`p2` are the realtime modulation values set via `Soundtrack.set_modulation(p1, p2)`.

**Supported effect types:** `volume`, `compressor`, `reverb`, `eq6`, `filter`, `delay`, `distortion`.

## Audio sample layout

Place instrument audio files next to the instrument JSON, organized by snippet/offset/level:

```
instruments/bleeps/
├── bleeps.json
├── sample1/
│   ├── 0/                          # offset = 0 semitones
│   │   ├── 1.wav                   # level 1
│   │   ├── 2.wav                   # level 2
│   │   └── 3.wav                   # level 3
│   └── 5/                          # offset = 5 semitones
│       ├── 1.wav
│       └── 2.wav
└── sample2/
    └── 0/
        └── 1.wav
```

Supported formats: `.wav`, `.ogg`, `.mp3`, `.import`.

## Required Godot fork features

SoundTracker's multiband OTT compressor relies on custom properties added to `AudioEffectCompressor`:

- `upward_threshold_db`
- `upward_ratio`
- `upward_attack_us`
- `upward_release_ms`

And the custom `AudioEffectSend` node:

- `send_bus`
- `send_amount_db`

Without these fork features, multiband compression will still work using a serial fallback chain (squash → lift → limit) with only stock downward compressors. Disable the fork path by removing `multiband` from your config or setting `"enabled": false`.

## License

MIT
