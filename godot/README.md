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

# re-export the map data from ../src/05_maps.js -> assets/data/maps.json
node godot/tools/export_map.mjs

# headless checks — run after every change
godot --headless --path godot --script res://tests/smoke_test.gd
godot --headless --path godot --script res://tests/route_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/bounds_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/plains_test.gd   # Open Plains: lanes, grass, fence, rails
godot --headless --path godot --fixed-fps 120 --script res://tests/race_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/look_back_test.gd   # hold B: view of the nose and the road behind, and back
godot --headless --path godot --fixed-fps 120 --script res://tests/traffic_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/ai_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/peds_test.gd
godot --headless --path godot --fixed-fps 120 --script res://tests/net_test.gd   # spawns node server.js on :18091
godot --headless --path godot --script res://tests/net_jitter_test.gd   # remote car stays smooth on a jittery tunnel
godot --headless --path godot --fixed-fps 60 --script res://tests/collision_test.gd   # one crash = one sound, one jolt
godot --headless --path godot --fixed-fps 120 --script res://tests/rear_hit_test.gd   # a tap from behind does not stop you
node tools/check_rtc.mjs   # after a web export: two real Chromes race over a direct link, then with it cut
godot --headless --path godot --script res://tests/net_pause_test.gd    # a driver going silent does not slide backwards
godot --headless --path godot --fixed-fps 120 --script res://tests/physics_probe.gd

# feel-parity reference from the web build's Rapier controller (Node, no browser)
node godot/tools/web_physics_reference.mjs

# exports (needs Godot 4.8 export templates installed; see "Exports" below)
godot --headless --path godot --export-release "macOS" ../builds/macos/LahoreRush.zip
godot --headless --path godot --export-release "Web" ../builds/web/index.html

# online races: start the repo-root relay, then play via the title's "ONLINE RACE WITH FRIENDS [O]"
node server.js                      # ws://localhost:8080 (override with LR_SERVER=ws://host:port godot --path godot)

# windowed screenshot harness (needs a real renderer, NOT headless)
godot --path godot --script res://tools/capture.gd -- res://captures/idle.png 40 ""
godot --path godot --script res://tools/capture.gd -- res://captures/drive.png 150 drive
godot --path godot --script res://tools/capture.gd -- res://captures/drift.png 150 drive 95 "handbrake,steer_right"
# spawn further down the route (6th arg): underpass at 1040, checkpoint gantry at 772; 7th arg "countdown" keeps the countdown
godot --path godot --script res://tools/capture.gd -- res://captures/gantry.png 30 "" -1 "" 772

# regenerate the input map in project.godot from tools/setup_input.gd
godot --headless --path godot --script res://tools/setup_input.gd
```

`capture.gd` args: `[out.png] [frames] [actions] [switch_frame] [actions2]`. Actions are a
comma-separated list held during the first stage (`drive` = `accelerate,nitro`). With
`switch_frame` + `actions2`, stage 1 is released at that frame and stage 2 is held instead.
Captures go to `godot/captures/` (git-ignored).

## Maps

- `rahbar`, `city`: from the web build's `src/05_maps.js`, built by `city_world.gd`.
- `plains`: Open Plains, a daylight highway with three lanes each way, no divider, and drivable grass
  up to a fence. Godot only: its route is in `tools/export_map.mjs` and its look in `plains_world.gd`.
  Solid guardrails (`Route.rails`) follow the outside of its bends and guard the posts of the overhead
  signs; everywhere else the grass stays open. A golden meadow
  (`shaders/plains_grass.gdshader`) fills the verge; it takes its root colour from the ground shader and
  moves with the bushes and trees in one shared wind (`shaders/plains.gdshaderinc`).
  The golden-hour sky, its clouds and the mountains are all drawn by `shaders/day_sky.gdshader`. A farm
  stands behind the fence every 600 m or so (`_build_farms`), with a gap in the trees in front of it.
  Trees and bushes are Blender models (`../tools/build_plains_trees.py`), painted in three flat tones like
  the clouds by `shaders/plains_tree.gdshader`; their colours are in `_build_scatter`.

A new map needs an entry in the exporter and its id in `Route.IDS`.

## Status

- **Phase 0 — done**: project scaffold, input map, headless smoke test, screenshot harness.
- **Phase 1 — done (feel first)**: roadster physics + visuals, chase camera, speed cluster, kerb clamp,
  feel-parity tests.
- **Phase 2 — done**: real Gulberg → DHA Rahbar route (L = 8267 m) with height/slope (Kalma Chowk
  underpass −5.6 m, Khayaban-e-Jinnah flyover +7 m, Pine Avenue bridge +2.4 m), curved road mesh +
  trimesh collider, procedural city (MultiMesh buildings, 1385 neon signs, 298 lamp posts with pooled
  real lights, light pools/spills, checkpoint gantries), rush-hour traffic (297 vehicles, IDM, lane
  changes, wall breaker, knock/pull, traffic-traffic + player momentum collisions), race flow
  (3-2-1-GO countdown, timer, 8 checkpoints, place banners, FINISH, R/Enter restart), HUD additions.
- **Phase 3 — done**: 7 AI rivals (grid start P8, planner, nitro, slipstream, knock dynamics, rank),
  190 pedestrians (pavement strollers, kerb-lane walkers, jaywalkers; traffic brakes for crossers;
  cartoon knock-over with OOPS + scream), crash/scrape/drift particle effects + player-shell vertex
  dents (repaired on reset), audio buses (recorded V8 loops + rival bank, 3-2-1-GO voice, recorded
  scream, synthesised ambience layers and SFX), painted-night-sky reflections + clearcoat on the
  car, heading-up minimap and POS readout.
- **Phase 3 extras — HUD/flow parity pass** (the in-race HUD described here has since been replaced, see
  "Road-sign HUD" below): the entire HUD and overlay flow is now rebuilt 1:1
  from the web build's HTML/CSS (`hud_panels.gd`, `hud_overlays.gd`, `hud_vignette.gd`): title
  screen (ONE NIGHT IN LAHORE card, route-outline map picker for Rahbar / Old City with an enlarged
  full-track map preview — selection only, nothing loads until start — blinking PRESS ENTER TO
  START, best time), POSITION panel (italic rank + gap/name ahead &
  behind), next-checkpoint box (turn arrow, distance, sat-nav turn/finish labels), TIME panel
  (time + CHECKPOINT n/8), skewed callout strips (place names, CHECKPOINT n/8 · time · +100,
  OVERTAKE!/OVERTAKEN!, CLOSE CALL!/ONCOMING DODGE!, HOPPED IT!, DRIFT!, CRASH!, OOPS!), big italic
  centre overlay messages with pop animation (3-2-1, GO!, NTH PLACE, WRONG WAY!), bottom key-hint
  pill, minimap combo ring + flame, result card (finish position, time/best/score, stats, standings
  table) and a pause menu (Esc / P: Resume or Back to map selection). Scoring/combo/near-miss/hop/drift/overtake/wrong-way logic ported from
  web updateRaceLogic/checkNearMiss/finishRace; best time saved in `user://best.cfg`. Old City is
  selectable from the title picker (city_world handles single-carriageway roads, kerb-side lamps,
  full-width gantries). Rivals now face the right way (their car model forward is -Z like the
  player's) and the crash FX were rebuilt with procedural soft-sprite particles (spark streaks
  aligned to velocity, billboard smoke clouds, tumbling glass shards, impact flash, drift smoke).
- **Phase 4 — done**: online rooms over the existing `../server.js` WebSocket relay (same JSON
  protocol as `src/45_net.js`, ported in `scripts/net.gd` using `WebSocketPeer`):
  title "◉ ONLINE RACE WITH FRIENDS [O]" bar + the web's online panel (NAME / ROOM CODE inputs,
  Join Room / Create Room / Back, status line; lobby with big room code, player pills in
  `NET_COLORS`, host ★ / (YOU), host-only Start Race ▶, Leave Room; keyboard typing + Tab focus +
  Enter/Esc + mouse). Host `{t:'start'}` broadcasts a shared traffic seed; every client spawns the
  same fleet, parks the 7 AI rivals and drives the other humans as solid ghosts (15 Hz state
  packets extrapolated by one-way ping lag, grid slots = room order). Host streams the traffic
  10 Hz (all every second), guests follow it (`followHost`), traffic hits are reported to the host
  (`th`), solid bump impulses go to the hit driver (`bump`). Live online rank/ahead/behind with
  room size (`POSITION n OF N`, HUD `/N`), online finish rank + live result standings table
  (`BEST —`, `ENTER BACK TO ROOM`); P/R/pause disabled online, Esc mid-race leaves the room.
  The room stays: after a race everyone goes back to its lobby, where the host can pick another map
  (Left/Right or a click) and start again. The connection is kept while the scene reloads with the new
  map (`main.load_room_map`), the start waits up to 20 s for whoever is still loading, and an empty room
  keeps its code for 10 minutes. Each player has a colour and number (`slot`, from the server) that all screens
  show, their own included. The race clock is the server's: everyone starts at the same moment and times
  compare, also on a computer that stutters. Relay URL defaults to
  `ws://localhost:8080` (`LR_SERVER` env overrides). `tests/net_test.gd` covers the game-level
  online race plus a real relay integration (spawns `node server.js`, two clients, typing/join via
  the title UI).
- **Phase 5 — done**: web-build extras + exports.
  - **Slipstream**: tucked in behind a traffic car / rival at speed (`car.v_f > 20`, within 22 m
    ahead, same lane) fills the draft and adds `draft * 3.2` push along the nose; `SLIPSTREAM! ·
    PULL OUT AND PASS` callout (once per 8 s), pull-out wind burst + radial speed-line flash, nitro
    engage burst. `scripts/wind_fx.gd` ports the web's 24 additive wind ribbons (flank/roof
    slipstream streamers, wing-tip vortices, raw-speed wake ribbons off the bumper/wheel arches
    above ~137 km/h) onto the car in local space; `scripts/hud_fx.gd` draws the screen-space radial
    dash bursts (`lineBurst`) and edge speed streaks (`rush`).
  - **Tyre marks**: `scripts/skids.gd` — 900-segment ring buffer laid behind the rear wheels while
    drifting / handbraking / hard braking, cleared on reset.
  - **Underpass wall lamps**: warm emissive fixtures + additive wall-wash quads along both trench
    retaining walls every ~11 m plus static warm omni lights in the trench.
  - **Cross-street arms**: the 85 street-level arms from `MAP.arms` now open through the facade
    line (building rows split around each arm), with asphalt slabs, raised footpaths, warm light
    pools, flanking shop-front buildings, a closing block and a barrier at the far end.
  - **Score/combo tuning**: verified the Godot scoring constants already match the web
    (`updateRaceLogic`/`checkNearMiss`: hop 150+25×(combo−1), close call/oncoming dodge 80+20×
    (combo−1) ×1.5, drift bank +fuel, combo cap 20 / 6 s decay, checkpoint +100, OOPS +50).
  - **Exports**: `export_presets.cfg` with **macOS** (universal .app zip, ad-hoc/unsigned) and
    **Web** (nothreads WASM) presets; builds go to `builds/macos/LahoreRush.zip` and
    `builds/web/index.html` (git-ignored). `JRUtil.glyph()` falls back to ASCII for symbol glyphs
    missing from the Web export's system fonts. Verified the macOS app boots headless and the Web
    build boots the title screen in Chromium.
- **Phase 6 — done (city landmarks & street furniture parity)**: ported the remaining visible web
  landmarks/detail into `city_world.gd` (route fields loaded from `maps.json`):
  checkered finish line under the FINISH gantry, zebra crossings, mast-arm traffic lights
  (alternating red / green at `MAP.lights`), "BUS STOP · LAHORE / LAHORE METRO · CITY LINE" shelters
  on the left pavement (posts, roof, glass back, bench, strip light + pool, sign), the DHA Rahbar
  entrance gate (heavy stone pillars + full-width banner with `MAP.gate` text), Old City overhead
  flyover decks, roadside billboards (web BILLBOARDS + `MAP.ads` overrides, 3 poles, lit face,
  accent stripes, titles, road spill), bazaar zig-zag bulb strings with wires (`MAP.bulbs`),
  Minar-e-Pakistan landmark in Iqbal Park on Old City (tapering tower, balcony, dome, gold finial +
  crescent, aura, floodlight; buildings cleared around the park) and instanced street trees
  (clear of arms / crossings / halts / underpass).
- **Phase 7 — done (volumetric shafts, wet-road mirror, direction signs/carts, reconnect)**:
  - **Volumetric lamp shafts**: additive warm cones under the street lamp heads near the player
    (pool of 10 following the pooled lamp lights) rendered by a spatial shader — soft view-angle
    edges, falloff along the cone and near-camera fade, working in both Forward+ and the Web
    Compatibility renderer.
  - **Wet-road planar reflection**: `shaders/wet_asphalt.gdshader` replaces the plain asphalt
    material on all road ribbons and side-street slips — same asphalt texture/roughness plus a damp
    film, puddle/grit masks, roughness response and a 9-tap projective reflection sampled from a
    half-res `SubViewport` mirror camera rendered from the tangent road plane under the player
    (follows underpass/ramp grade, disables when the camera is below the plane). Road surfaces,
    markings, zebra/finish decals, lamp/neon pools, car headlight beam / tail pool / exhaust pool,
    traffic/rival contact shadows and skid marks are on layer 2 (main camera only, mirror camera
    excludes bit 2) so the mirror pass never draws ground decals.
  - **Green direction signs**: `MAP.signs` + turn-ahead signs derived from `MAP.turns` (filtered
    like the web), with post + arm, white-rimmed green panel, Label3D destination lines and
    procedural white arrow meshes (straight / left / U-turn / roundabout) — `RoadSign%d`.
  - **Fruit carts**: 133 instanced kerbside carts (wood body, iron wheels, corner poles, tinted
    cloth canopies, glowing bulb) with warm light pools, kept clear of side-street arms, bus
    halts, zebra crossings, traffic lights and the gate; street trees now also skip cart and
    roadside-sign spots.
  - **Online reconnect**: `net.gd` retries failed connections (3 × 0.35 s, status “Cannot reach
    the relay — retrying…”) before reporting failure; a guest whose socket drops in the lobby
    automatically reconnects and rejoins the same room code/name (fresh relay id, status
    “Reconnected to room XXXX.”); a guest dropped mid-race, a host dropped from the relay, or a
    room closed by a relay restart all exit cleanly to the title/form with a clear disconnect
    status. `tests/net_test.gd` covers guest lobby auto-rejoin, host drop, mid-race drop and the
    unreachable-relay retry sequence. `smoke_test.gd` asserts signs, carts, lamp shafts, the
    reflection rig and road-decal layers.
- **Phase 8 — next**: keep polishing (e.g. remaining street props like chai tables/crates/bikes,
  wet-road rain shimmer/weather API, sign texture parity via generated atlas, replay/highlights).

## Exports

Install the Godot 4.8 export templates once (they are not bundled with the editor):
download `Godot_v4.8-stable_export_templates.tpz` from the Godot 4.8 release and copy
`macos.zip`, `web_release.zip`, `web_debug.zip`, `web_nothreads_release.zip`,
`web_nothreads_debug.zip` and `version.txt` into
`~/Library/Application Support/Godot/export_templates/4.8.stable/`. Then:

```sh
godot --headless --path godot --export-release "macOS" ../builds/macos/LahoreRush.zip   # ~60 MB universal app
godot --headless --path godot --export-release "Web" ../builds/web/index.html           # ~35 MB WASM build
```

The macOS zip unpacks to `Lahore Rush.app` (unsigned: right-click → Open the first time).
The Web build is static files. The repo-root `node server.js` serves `builds/web/` at `/play/` (`/` leads there; the old game is at `/old/`), and
a browser game connects to the relay on the page's own host; the browsers then link up
directly (WebRTC, `scripts/rtc.gd`) where their networks allow, and use the relay otherwise. For networks
that block direct links, put a Cloudflare TURN key in `.env` next to `server.js`: `TURN_KEY_ID=…` and
`TURN_KEY_API_TOKEN=…`. So friends only need one link:
`http://<your-ip>:8080` on the same Wi-Fi, or `ngrok http 8080` and the link it prints.
While browsers are in a room, `builds/net.log` gets a line per player every 5 s: frame rate, round trips and
the kind of route (host = same network, srflx/prflx = direct, relay = Cloudflare).
Re-export after changing the game. The desktop app uses `ws://localhost:8080` unless the
`LR_SERVER=wss://…` environment variable is set when it starts.

## Feel parity (Phase 1)

The car is a ray-cast wheel vehicle on **Jolt Physics** in `scripts/car.gd`, ported from
`../src/27_rapier_car.js` with the same `CFG` constants, 6-speed auto gearbox, yaw/attitude assist
and speed curves. `tests/physics_probe.gd` and `tools/web_physics_reference.mjs` run the same
scripted manoeuvres at 120 Hz; measured values.
Steering differs from the web on purpose: turns build and fade gradually (`smooth_steer`), and full lock
at speed keeps some tyre grip in reserve:

| Metric | Web (Rapier) | Godot (Jolt) |
| --- | --- | --- |
| 0–100 km/h | 2.70 s | 2.67 s |
| 0–160 km/h | 7.58 s | 6.68 s |
| Top speed (gear 6) | 189.7 km/h | 231.2 km/h after 30 s (less drag than the web, on purpose) |
| Nitro top speed | 245.4 km/h | 301.6 km/h |
| Brake 160 → 0 | 2.08 s / 44.9 m | 2.05 s / 43.7 m |
| Coast 100 km/h, 2 s | 69.1 km/h | 71.2 km/h |
| Reverse 4 s | −30.7 km/h | −30.7 km/h |
| Full-lock yaw @ 30 / 60 / 100 / 160 km/h | −1.00 / −1.02 / −1.48 / −1.09 rad/s | −1.01 / −1.01 / −1.41 / −0.93 rad/s (2 s average, including the build-up) |
| Handbrake turn @ 100 km/h: avg yaw / max slip / speed @ 1.26 s | −1.81 rad/s / 23° / 22 km/h | −1.68 rad/s / 22° / 19 km/h |
| Jump (8.2 m/s impulse): apex / air time | 1.94 m / 0.92 s | 2.01 m / 0.94 s |

Jump thrusters (Godot only): a tap is the jump above; holding Space burns on from `LIFT_FROM` to `LIFT_TO` at
`LIFT_ACC` (`car.gd`) for a 2.8 m apex, over a rickshaw but under a truck. Blue jets (`RaceCar.add_jets`) fire on
take-off and again just above the road; the second burst is only for show. Hopping a vehicle pays turbo, 1.5×
for oncoming and more for each further one in the same jump. Checked by `tests/jump_test.gd`.

Turn-in (key press → 63 % of the full turn rate) takes 0.17 / 0.19 / 0.23 s at 60 / 100 / 160 km/h. Tune it with
`STEER_IN_SLOW` and `STEER_IN_FAST` in `car.gd`: lower is more gradual, higher is sharper.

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

### Headlight throw & cool night grade (reference: Asphalt-style blue night)

`JRUtil.make_beam_tex()` builds the additive road wash for a `PlaneMesh` (texture row 0 / `v = 0`
is the **far** edge, `v = 1` is the nose): two cool-white hot cores merge into a wide soft fan
(half-width 0.44 → 1.0 across the 11.5 m plane), bright right in front of the bumper and fading
smoothly to zero at the 34 m far edge with subtle longitudinal wet streaks. Decal tint
`Color(0.6, 0.83, 1.2)` additive; `SpotLight3D` "Headlight" is cool `(0.78, 0.9, 1.0)`, energy 11,
range 56 m, 33°. The look was moved from warm sodium/purple to the reference's cool blue night:
navy sky/fog/volumetric haze, cool LED lamp heads + lights + pools, blue-slate wet asphalt
(metallic 0.32, SSR 56 steps), cool facade windows/shopfronts with cyan/blue/pink neon signs and
spills, cool body-fill light (red paint reads red), and a pink-red tail-light wash on the road
behind the car that flares under braking.

## Layout

```
godot/
├── project.godot        Godot 4.8, Forward+, Jolt, 120 Hz physics, gravity 17, input map, physics interpolation
├── scenes/main.tscn     root scene: a tiny .tscn with only the Main script attached
├── scripts/
│   ├── main.gd          scene assembly, race flow (countdown/timer/checkpoints/finish/restart), inputs, env, HUD labels
│   ├── route.gd         Route: centreline from maps.json, height/grade ramps, road_at/world_to_road, rings, bends, checkpoints
│   ├── city_world.gd    road ribbons + collider, markings, pavements, underpass walls/bridge parapets, buildings, signs,
│   │                    lamps + pooled lights, glow pools, gantry frames
│   ├── car.gd           RigidBody3D raycast-wheel car: physics, gearbox, route kerb clamp, slope push, visuals
│   ├── traffic.gd       road-coordinate traffic sim (Veh class): IDM, lane changes, wall breaker, collisions, visuals
│   ├── rivals.gd        AI rivals (Racer class): grid, aiPlan planner, nitro/draft/gearbox, collisions, rank, GLB visuals
│   ├── peds.gd          190 pedestrians: walkers / kerb-lane walkers / jaywalkers, knock-over, scream callout
│   ├── effects.gd       pooled GPU particle bursts (sparks, debris, smoke) + continuous drift smoke
│   ├── audio.gd         audio buses (Engine/SFX reverb/Ambience, Master compressor), V8 crossfade banks,
│   │                    countdown voice, scream, synthesised loops + SFX
│   ├── chase_camera.gd  chase camera with road-height / slope following, shift kick, shake, roll
│   ├── hud_sign.gd      drawing kit of the road-sign HUD: day / neon palettes, layout, plates, text
│   ├── hud_fx.gd        speed streaks
│   ├── hud_panels.gd    in-race HUD: place, road strip, time, speed + turbo, notes beside it, top sign, countdown, keys
│   ├── hud_overlays.gd  title / pause / result cards + global keys & clicks (Enter, P, R, M, Left/Right)
│   ├── hud_vignette.gd  soft lens vignette over the 3D view
│   └── util.gd          JRUtil: damp/damp_angle + procedural radial/beam/flame textures + night env panorama
├── shaders/             facade / sign / glow_quad / wet_asphalt (road mirror shader; lamp shafts shader inline in city_world)
├── assets/
│   ├── data/maps.json   exported from ../src/05_maps.js by tools/export_map.mjs (+ checkpoints, finishS, L, N)
│   ├── models/          race car and wheel, trees, people, traffic (see assets/README.md)
│   └── audio/           engine/*.mp3 (V8 loops), voice/*.mp3 (3-2-1-GO), sfx/infantry_dying.mp3 (scream)
├── tests/
│   ├── smoke_test.gd    input map, main scene boots, 120 Hz, route + traffic + 8 gantries + landmarks/furniture/wet rig
│   ├── route_test.gd    exported maps, centreline, road_at<->world_to_road round-trip, underpass/bridge heights
│   ├── bounds_test.gd   route kerb clamp on the real road: stays on carriageway, straightens, keeps driving
│   ├── race_test.gd     title -> Enter -> countdown lock -> GO -> checkpoints/callouts/score -> FINISHED -> result -> Enter restart -> P pause
│   ├── traffic_test.gd  fleet spawn/movement, wrap-around, player momentum collision
│   ├── ai_test.gd       grid start, rivals launch & race 12 s, rank, player-rival momentum collision
│   ├── peds_test.gd     pedestrian kinds, audio wiring, OOPS knock-over + recovery, dent + repair
│   └── physics_probe.gd feel metrics vs tools/web_physics_reference.mjs (flat plane, route == null)
├── tools/
│   ├── setup_input.gd   input-map generator
│   ├── export_map.mjs   src/05_maps.js -> assets/data/maps.json
│   ├── capture.gd       screenshot harness (two-stage actions, start_s override, countdown arg)
│   └── web_physics_reference.mjs  web Rapier car metrics in Node
└── captures/            screenshots (git-ignored)
```

### Phase 2 notes

- **Route data**: `Route.load_map("rahbar")` builds the 1 m sampled centreline from `maps.json` with the
  same formulas as `buildRoute` in `../src/10_world.js` (including centring long maps on the origin, ring
  oncoming paths, bend-speed table `BEND_V`). `height_at(s)` applies smoothstep ramps for `under` and
  `bridges`; `frame_at(s, d)` is `roadAt` (with ground-level pavements beside the underpass and ring
  oncoming path); `world_to_road` is the windowed nearest-sample projection.
- **Road collider**: a trimesh of the race carriageway ribbon (d 0..11, 2 m rows) on layer 1 — the car
  physically climbs/descends the ramps. Slope push adds `G·sin(slope)·1.4` on route (trimesh gravity
  already gives 1×, matching the web's 2.4×).
- **City**: asphalt ribbon including median + oncoming, solid lines as thin ribbons, lane dashes as one
  merged mesh, median/pavement/kerb ribbons (median skipped through the trench), retaining walls for
  underpasses and parapets for elevated decks, ~1000 building boxes in one MultiMesh (facade shader uses
  world position + facade tangent so window grids stay straight on curved streets), 1385 neon sign quads
  in one MultiMesh, 298 median lamp posts (3 MultiMeshes), 10 pooled `OmniLight3D`s on the nearest 5 lamps,
  6 pooled coloured lights on the nearest signs, lamp pools + neon spills in 2 MultiMeshes.
- **Traffic** (`traffic.gd`, ported from `src/30_game.js`): 297 vehicles at web-like spacing (slightly
  thinned: `thin = 1.45`), 4 vehicle kinds / 16 variants from the traffic GLBs, IDM + lane-change
  behaviour + wall breaker + knock/pull + traffic-traffic collisions + player momentum model
  (`_collide_with_player`). Runs in `_process` at render rate (like the web build), with an incremental
  insertion-sort of the fleet, zero-allocation obstacle scan (`Veh.obs_*` fields), nearby-only visual
  sync (|Δs| < 370 m). Collisions move/impulse the RigidBody3D directly before the next physics tick.
- **Race flow** (`main.gd`): `countdown` (3 s, throttle/steer locked, handbrake held, 3-2-1-GO) → `race`
  (timer, place banner) → `finished` at the arch (`route.checkpoints[-1]`; the others only space out signs
  and billboards now) → `result` (auto-brake, frozen time, Enter/R restarts).
- **Performance** (M1 Pro, 1280×720): Phase 2 measured ~149 fps uncapped with the full scene + 297
  traffic vehicles; with Phase 3 (7 rivals, 190 peds, effects, audio, reflections) ~120 fps idle /
  ~117 fps driving uncapped (≈8.5 ms/frame) — 60 fps with vsync. Volumetric froxel fog disabled,
  SSR 24 steps, depth fog + glow carry the haze; rival obstacle scans use the traffic sorted window
  and far walkers are frozen.

### Phase 3 notes

- **AI rivals** (`rivals.gd`): 7 rivals (TEJA, GILANG, RIZKY, BAGAS, DIMAS, FARHAN, YOGA) in the same
  roadster with their own liveries and the player's motor/gearbox/nitro. Grid: the player takes
  `gridSlot(0)` = P8 at the back; rivals fill slots 7..1. Ported from `src/30_game.js`: bend-speed
  table `AI_V`, rolling 14×~21 sideways-grid planner (`aiPlan`) with "boxed in → wait for a gap"
  retries, `aiClearSpeed` braking, nitro on clear straights (saved for late / used early near the
  player), slipstream tow + close-call fuel, 6-speed shift cut, gear/grade push, knock/spin
  dynamics and rejoin, collisions with the player (same momentum model as traffic, dents both) and
  with traffic (`collideTrafficRacer` rules). Rank (`POS n / 8`) uses finish times once rivals
  cross the line. Traffic/rival obstacle scans use the traffic `_sorted` window (only neighbours).
- **Pedestrians** (`peds.gd`): ~190 people built from primitives — 96 pavement strollers, 47
  kerb-lane walkers (hittable if you hug the kerb) and 47 jaywalkers crossing the road (traffic
  brakes for them via `traffic.peds.crossers`). Far walkers (>240 m) are frozen for CPU. Getting
  hit (player or rival) flings them with a tumble, a lie-down pause and a walk-off; player hits
  show **OOPS! PEDESTRIAN** and play the recorded scream at most once per 0.1 s.
- **Effects & dents** (`effects.gd`, `car.gd`): pooled one-shot `GPUParticles3D` bursts — sparks on
  every hit/scrape, debris chunks above ~4.5 power, smoke puffs on hard landings/big hits, plus a
  continuous rear-tyre drift smoke emitter. Collisions and hard kerb scrapes crumple the player's
  car shell: vertices within 0.62 m of the impact point are pushed inward (up to 0.13 m) on the
  player's own duplicated `race_car.glb` mesh; `reset_on_route` restores the clean shell.
- **Audio** (`audio.gd`): buses `Master` (compressor threshold −14 dB, ratio 4.5) ← `Engine`,
  `SFX` (light reverb), `Ambience`. The 5 recorded V8 loops (idle/low/mid/high/top at 715–6475 rpm)
  cross-fade by `log(rpm/neighbour)` weights exactly like the web `updateV8`; a second silent bank
  voices the nearest rival within 38 m. Countdown/GO use the recorded voice clips (3-2-1-GO), the
  pedestrian scream is the recorded clip, and the rest is synthesised at startup into
  `AudioStreamWAV`: wind / road rumble / tyre squeal / nitro jet / city ambience loops plus crash,
  scrape, land, jump, shift-cut, shift-engage, nitro-on, checkpoint chime and finish chord SFX.
  `M` toggles mute.
- **Light on the car**: a painted night-street equirect panorama (`JRUtil.make_night_env_tex`)
  drives sky reflections (`reflected_light_source = SKY`, background stays `BG_COLOR`), with
  clearcoat paint, glossier glass and a cool ground-bounce light ahead of the nose; pooled neon
  sign lights (Phase 2) still wash over the car as you pass.
- **Road-sign HUD** (`hud_panels.gd` on `hud_sign.gd`): enamel signs by day, the same shapes as
  neon at night. Place on a route shield that turns over when it changes, with the gap ahead and behind
  (red under 10 m); the race as a strip of road with a dot for everyone; speed on a limit sign over seven
  turbo arrows. Slipstream, wrong way, what was just earned and the combo are small text left of those
  arrows; **nothing is drawn over the cars or the road ahead**. Close calls get 1-3 stars
  (`main.near_stars`) and that much turbo. The top sign shows the next turn, else the street just reached.
  On undivided roads the nearest two cars about to meet us (`main.meeting`) hoot and flash once.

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
  Model (`race_car.glb`) is +X forward, so the shell rotates `PI/2` about Y.

## Controls (input actions)

| Action | Keys | Web equivalent |
| --- | --- | --- |
| `accelerate` | W / ↑ | same |
| `brake` | S / ↓ | same |
| `steer_left` / `steer_right` | A / ← , D / → | same |
| `jump` | Space (tap: 2.0 m hop, hold: 2.8 m) | tap only |
| `handbrake` | C | same |
| `nitro` | Shift | same |
| `look_back` | B (hold) | none, Godot only |
| `start` | Enter | same |
| `pause` | P | same |
| `restart` | R | same |
| `mute` | M | same |
| `online` | O | same |

Physical key codes are used, so WASD stays in place on non-QWERTY layouts.
