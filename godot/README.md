# Lahore Rush — v2 (Godot 4.8)

Engine rebuild of the game as a **v2 reset**, not a 1:1 port. The web build in the repo root
(`index.html`, `src/`) stays the reference version — when in doubt about how something should
look, feel or sound, compare against it.

## Requirements

- **Godot 4.8 stable** (pinned; `/Applications/Godot.app` or `brew install --cask godot`).
  `godot` on PATH is a symlink to `/Applications/Godot.app/Contents/MacOS/Godot`.
- Blender (only to regenerate models — `../tools/build_*.py` still produce the GLB files).
- Node (optional: runs the web physics reference harness in `tools/web_physics_reference.mjs`).

## Commands

Run from the repo root (`jakarta-rush/`):

```sh
godot --path godot                  # run the game
godot --path godot -e               # open the editor

# headless checks — run after every change
godot --headless --path godot --script res://tests/smoke_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/bounds_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/physics_probe.gd

# feel-parity reference from the web build's Rapier controller (Node, no browser)
node godot/tools/web_physics_reference.mjs

# windowed screenshot harness (needs a real renderer, NOT headless)
godot --path godot --script res://tools/capture.gd -- res://captures/idle.png 40 ""
godot --path godot --script res://tools/capture.gd -- res://captures/drive.png 150 drive
godot --path godot --script res://tools/capture.gd -- res://captures/drift.png 150 drive 95 "handbrake,steer_right"

# regenerate the input map in project.godot from tools/setup_input.gd
godot --headless --path godot --script res://tools/setup_input.gd
```

`capture.gd` args: `[out.png] [frames] [actions] [switch_frame] [actions2]`. Actions are a
comma-separated list held during the first stage (`drive` = `accelerate,nitro`). With
`switch_frame` + `actions2`, stage 1 is released at that frame and stage 2 is held instead.
Captures go to `godot/captures/` (git-ignored).

## Status

- **Phase 0 — done**: project scaffold, input map, headless smoke test, screenshot harness.
- **Phase 1 — done (feel first)**: night boulevard, player roadster physics + visuals, chase camera,
  speed cluster, kerb clamp, feel-parity tests. No audio, traffic, AI rivals, race flow or real map yet.
- **Phase 2 — next**: one map from exported route data (`../src/05_maps.js`), curved road mesh with
  height/slope (flyover/underpass), procedural city with `MultiMesh`, traffic (IDM / lane changes),
  collisions, checkpoints.
- **Phase 3**: AI rivals, pedestrians, damage/particles, audio buses, full glow/volumetric look.
- **Phase 4**: second map, content pipeline, online (reuse `../server.js` relay), exports.

## Feel parity (Phase 1)

The car is a ray-cast wheel vehicle on **Jolt Physics** in `scripts/car.gd`, ported from
`../src/27_rapier_car.js` with the same `CFG` constants, 6-speed auto gearbox, yaw/attitude assist
and speed curves. `tests/physics_probe.gd` and `tools/web_physics_reference.mjs` run the same
scripted manoeuvres at 120 Hz; measured values:

| Metric | Web (Rapier) | Godot (Jolt) |
| --- | --- | --- |
| 0–100 km/h | 2.70 s | 2.71 s |
| 0–160 km/h | 7.58 s | 7.58 s |
| Top speed (gear 6) | 189.7 km/h | 189.7 km/h |
| Nitro top speed | 245.4 km/h | 245.4 km/h |
| Brake 160 → 0 | 2.08 s / 44.9 m | 2.02 s / 43.0 m |
| Coast 100 km/h, 2 s | 69.1 km/h | 69.5 km/h |
| Reverse 4 s | −30.7 km/h | −30.7 km/h |
| Full-lock yaw @ 30 / 60 / 100 / 160 km/h | −1.00 / −1.02 / −1.48 / −1.09 rad/s | −1.04 / −1.04 / −1.53 / −1.16 rad/s |
| Handbrake turn @ 100 km/h: avg yaw / max slip / speed @ 1.26 s | −1.81 rad/s / 23° / 22 km/h | −1.66 rad/s / 23° / 20 km/h |
| Jump (8.2 m/s impulse): apex / air time | 1.94 m / 0.92 s | 2.01 m / 0.94 s |

Caveat: `steer` tests in the probe run on an open plane; the drivable scene adds the web-style
kerb clamp (`road_min_x` / `road_max_x` in `car.gd`, checked by `tests/bounds_test.gd`).

### Smoothness: 120 Hz physics vs display refresh

Physics runs at 120 Hz but the window renders at the display refresh (60 Hz in the CLI loop here),
so raw physics-tick transforms beat against the frame clock ("phasing") — at 245 km/h one 120 Hz
tick is 0.57 m, so a frame with 1 vs 3 physics steps made the car jump 13 px on screen relative to
the camera. Fixed with **3D physics interpolation** (`physics/common/physics_interpolation=true`):

- `car.gd` calls `reset_physics_interpolation()` on teleport, sets the `Visual` subtree to
  `PHYSICS_INTERPOLATION_MODE_OFF` (wheel spin/suspension/lean are animated per render frame in
  `_process`), so the RigidBody3D itself is interpolated by the engine.
- `chase_camera.gd` is `PHYSICS_INTERPOLATION_MODE_OFF` and reads
  `target.get_global_transform_interpolated()` in `_process`.
- `night_road.gd` is OFF as well (lamp lights repositioned in `_process`).

Measured at ~217 km/h in a windowed run: per-frame car step on screen std **2.46 px → ~0.00 px**
(max 13.35 px → 0.02 px); per-frame world step std 0.224 m → 0.014 m (camera step matches the car).

### Headlight throw

`JRUtil.make_beam_tex()` builds the additive road decal for a `PlaneMesh` whose **v = 1 edge is at
the car's nose** and v = 0 is 20 m ahead: soft ramp-in over the first 9% of the plane, a widening
cone (`half_w` 0.34 → 1.0 across the 7.2 m width) and a smooth power fade to zero at the far edge —
no hard cut-off line. Tint in `car.gd` `_build_lights` (`Color(0.46, 0.37, 0.21)`), sized 7.2 × 20 m,
starting just ahead of the bumper (centre z = −12.35 in the visual frame); the `SpotLight3D`
("Headlight") supplements it with real lighting on the road and other objects.

### Tuning notes (differences from the web CFG)

- Suspension/tyre model is our own (Rapier's internal raycast vehicle formulas are not public
  API): spring `STIFF * MASS`, dampers `COMP/RELAX * MASS`, friction-circle lateral impulses,
  brake force `BRAKE_N_PER_UNIT = 122 N` per web brake unit. Everything else uses the web numbers.
- `FRIC_HB = 0.52` (web 1.2) and `YAW_HB_MUL = 1.5` (web 1.45) were tuned so the handbrake drift's
  measured slip angle (~23°), yaw rate and speed scrub match the web sim.
- Jolt runs at 120 Hz fixed (`physics/common/physics_ticks_per_second=120`), gravity 17 m/s².

## Layout

```
godot/
├── project.godot        Godot 4.8, Forward+, Jolt, 120 Hz physics, gravity 17, input map
├── scenes/main.tscn     root scene: a tiny .tscn with only the Main script attached
├── scripts/
│   ├── main.gd          scene assembly, input → car controls, fuel/nitro, jump, reset, environment
│   ├── car.gd           RigidBody3D raycast-wheel car: physics, gearbox, kerb clamp, visuals
│   ├── chase_camera.gd  chase camera (damped yaw, speed distance/FOV, shift kick, shake, roll)
│   ├── hud_speedo.gd    speed cluster (nitro bar, rev arc, gear + cog, 7-seg speed) via _draw
│   ├── night_road.gd    Phase 1 straight test boulevard (MultiMesh city blocks, lamps, pools)
│   └── util.gd          JRUtil: damp/damp_angle + procedural radial/beam/flame textures
├── shaders/
│   ├── facade.gdshader  buildings: lit shop bays + upper-floor windows (world-space grid)
│   ├── sign.gdshader    HDR neon quads driven by MultiMesh instance colour
│   └── glow_quad.gdshader  additive light pools / neon spill
├── assets/
│   ├── models/          car.glb (copied from ../assets/car.glb); traffic models arrive in Phase 2
│   ├── audio/           engine loops, voice, sfx from ../assets (Phase 3)
│   └── data/            map routes and tuning tables (Phase 2)
├── tests/
│   ├── smoke_test.gd    input map + main scene boots + core nodes + 120 Hz
│   ├── physics_probe.gd scripted feel metrics (mirrors tools/web_physics_reference.mjs)
│   └── bounds_test.gd   kerb clamp: stays on the carriageway, straightens, keeps driving
├── tools/
│   ├── setup_input.gd   input-map generator (source of truth for action names/keys)
│   ├── capture.gd       screenshot harness for CLI/AI visual checks
│   └── web_physics_reference.mjs  runs the web Rapier car in Node for parity numbers
└── captures/            screenshots (git-ignored)
```

## Conventions (AI-first, code-first)

- **GDScript only** (keeps web export open later; C# is not supported on Godot web).
- **Typed GDScript** (`var x: float`, `func f() -> void`) — catches mistakes at parse time in the
  headless smoke test. Note: there is no global `damp()` in GDScript; use `JRUtil.damp`.
- **Scenes are tiny; logic lives in scripts.** Prefer building nodes in code over hand-wiring
  `.tscn`/inspector state; everything stays plain text, diffable and reviewable.
- **Pin Godot 4.8** — API details drift between minor versions.
- **Forward+** renderer (Metal on macOS); use built-in Glow, volumetric fog, SSR, Environment
  adjustments and `CompositorEffect` before writing custom render passes.
- **Reuse from the web build**: GLB models, MP3 clips, map data, tuning numbers (`CFG` in
  `../src/27_rapier_car.js`, `AI_DEFS`, `GRADE_PRESETS`). Don't port rendering/audio/DOM code.
- Frame: local **-Z = forward**, +Y up, +X right; car origin = centre of mass, `REST_H` above road.
  Model (`car.glb`) is +X forward, so the shell rotates `PI/2` about Y.

## Controls (input actions)

| Action | Keys | Web equivalent |
| --- | --- | --- |
| `accelerate` | W / ↑ | same |
| `brake` | S / ↓ | same |
| `steer_left` / `steer_right` | A / ← , D / → | same |
| `jump` | Space | same |
| `handbrake` | C | same |
| `nitro` | Shift | same |
| `start` | Enter | same |
| `pause` | P | same |
| `restart` | R | same |
| `mute` | M | same |
| `online` | O | same |

Physical key codes are used, so WASD stays in place on non-QWERTY layouts.
