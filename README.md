# Lahore Rush — One Night in Lahore

A quick, playable **night-neon** 3D street-racing prototype set on a rush-hour boulevard in Lahore, Pakistan.
Textures, UI and sound effects are procedural; the models and the recorded V8 engine are inlined in the file — no network needed.

The player's roadster is driven by **Rapier 3D** (embedded WASM rigid-body vehicle physics: sprung chassis, ray-cast wheels, tyre grip, jumps, rigid-body collisions) — inlined in the same single HTML file, still fully offline.

## Run it

Double-click **`index.html`** (modern desktop browser: Chrome, Edge, Firefox, Safari).
It is fully self-contained (~6 MB: Three.js + Rapier WASM + game) — you can copy that single file anywhere and it still works offline. The embedded physics engine takes a fraction of a second to compile on load.

WebGL 2 is required. On desktop use a keyboard (best on a 1280×720 or larger window).

**On a phone (mobile Chrome):** open the same link — touch controls appear automatically (◀ ▶ steering bottom-left with JUMP / DRIFT above; NITRO / GAS / BRAKE bottom-right — NITRO alone is gas + boost; pause / restart / mute bottom-centre). Callouts (SLIPSTREAM, CLOSE CALL…) appear as small carbon-style strips stacked just above the minimap. Tap **TAP TO START** (it asks for fullscreen + landscape on Android), and rotate the phone to landscape for the intended view. Phones use a lighter render path automatically: 1× pixel ratio, no planar wet-road mirror, no volumetric smog/light-cone passes, reduced bloom/shadow cost, and the internal resolution drops further if frames run long. Online rooms work over the same tap-driven UI (`TAP TO START`, room buttons, on-screen Enter/Restart equivalents).

## Play online with friends (easiest way)

1. **Host runs the tiny relay** that ships in this folder (zero dependencies — it serves the game and relays room messages):
   `node server.js`  → prints `http://localhost:8080` plus a `Network:` address.
2. **Everyone opens that link.** Same Wi-Fi: use the printed `Network:` URL. Remote friends: deploy this folder to any free Node host (Railway / Render / Fly), or start a quick tunnel and share its link: `npx cloudflared tunnel --url http://localhost:8080` (or `ngrok http 8080`).
3. On the title screen press **`O`** (or click *Online Race with friends*). The host clicks **Create Room** and shares the 4-letter code; everyone else types the code and clicks **Join Room**.
4. Host presses **`ENTER`** (or *Start Race*) — up to **8 humans** race together. `ESC` leaves the room; on the results screen the host presses `ENTER` for a rematch.

**How it works:** each client runs its own car's physics and broadcasts road position `(s, d)`, height, velocity and finish time 15×/s through the relay; the other cars are carried on at that velocity between packets. They are solid (collisions, slipstream and close-call nitro work as against the AI, which is parked online). The host simulates the traffic and sends the cars near any player 10×/s; a guest who hits a car reports it to the host. The relay is `server.js` (raw WebSocket frames over Node's `http` module, no npm packages); the client is `src/45_net.js`.

**Known limits:** There is no anti-cheat. Latency is covered by dead reckoning plus each side's measured ping. Pedestrians are local, so traffic may brake for one only the host sees. The host must keep the game tab visible: a hidden tab stops updating, and the traffic stops with it. No pause online.

## Maps

Pick one on the title screen (the choice is remembered; `index.html#rahbar` / `#city` opens one directly). Best times are kept per map.

- **Gulberg → DHA Rahbar** (default, 8 km): the real drive from Firdous Market to DHA Rahbar Phase 1, turn by turn. Corners, junctions, the Kalma Chowk underpass, the U-turn on Shaukat Ali Road, the Khayaban-e-Jinnah flyover and the two roundabouts (you go round the island, oncoming traffic goes round the other side) are close to life size; only the plain road between them is shortened (20 km in real life). Roads are divided, with oncoming traffic across a median. 94 side streets leave at their real positions and angles (the ones crossing over the underpass are squared up), 42 of them with street-name plates, and are closed off with barricades; neon arrows, signs and a sat-nav prompt mark the turns. The flyover and the Pine Avenue bridge really climb, and the Kalma Chowk underpass goes down once, runs straight for its whole length and comes up once, with the crossing streets passing under or over you. Buildings are generated, not copies of the real ones.
- **Old City** (2.2 km): the original course, Mall Road to Lahore Fort.

Maps live in `src/05_maps.js`: the track as `[length m, turn °]` pieces (positive = left) plus where the side streets, signs, lights and so on go. Everyone in an online room must be on the host's map; joining with another one tells you which to pick.

Route shape and place names © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the Open Database License (ODbL).

## Controls

| Key | Action |
| --- | --- |
| `W` / `↑` | Accelerate |
| `S` / `↓` | Brake, then reverse |
| `A` `D` / `←` `→` | Steer |
| `Space` | Jump — ~2 m hop; clears cars and AI racers, not rickshaws, trucks or buses (or pedestrians) |
| `C` | Handbrake — hold while turning to drift (drifts bank points when you straighten out) |
| `Shift` | Nitro boost (burns fuel fast) |
| `Enter` | Start race / race again (from the result screen) |
| `P` | Pause / resume |
| `R` | Restart race |
| `M` | Mute / unmute sound |
| `O` | Online Race panel (title screen) · `Esc` leaves the room |

## Car physics — Rapier 3D (player's roadster only)

The player's car is a real Rapier rigid body; traffic, AI rivals and pedestrians are still simulated in the game's fast road-coordinate logic.

- **Chassis**: dynamic rigid body, 1400 kg, low centre of mass, box collider (0.86 × 0.27 × 2.05 m half-extents, CCD on), on a flat ground slab. Physics runs in **≥110 Hz substeps** (2 substeps per 60 fps frame), independent of display refresh.
- **Wheels**: Rapier `DynamicRayCastVehicleController` with 4 ray-cast wheels at the real track/wheelbase. Each wheel has a sprung suspension (stiffness 34, compression 4.2, relaxation 2.6, travel 0.18 m), tyre grip (friction slip 3.2 front/rear; 1.2 rear while handbraking) and its own engine force / brake / steering angle. Suspension compresses under braking and in corners, extends under acceleration and droops when airborne — the visual wheel pivots follow the ray-cast suspension lengths. The visual wheels are 0.62 m diameter / 0.20 m wide and sit at track 0.91 m, inside the painted flares (body width 2.0 m + flares to 2.06 m).
- **Driving**: the old arcade speed/acceleration curves are kept as targets and delivered through the tyres — 0–100 km/h in ~3 s, ~187 km/h flat out, ~240 km/h on nitro, 150 brake impulse. A thin driver-assist layer keeps it playable: yaw rate tracks a grip-limited steering target (yaw assist after the wheel impulses, 40/s normal, 28/s handbrake), handbrake lowers rear grip for controllable drifts, anti-roll/air attitude damping keeps landings clean, and collision yaw whips decay over ~0.7 s. Braking/reverse, aerodynamic drag and rolling resistance are applied as central impulses.
- **6-speed automatic gearbox**: shift points at 30 / 56 / 85 / 117 / 153 / 240 km/h (gear 6 is the overdrive that covers both normal and nitro top speed). Each upshift cuts the drive for 0.16–0.20 s (lower gears shift quicker) with light clutch drag, so the car pauses briefly and dips ~1 km/h while the HUD gear number and cog turn amber. When the next gear bites, a gentle gear-scaled nose-up settle (Rapier pitch impulse + smoothed body pivot) and a small camera pull-back/FOV nudge ease the car forward, the HUD gear number pulses white, and a smooth +14% torque swell (sine-eased over 0.34 s) pulls it into the next gear — no hard lurch. Downshifts (below 82% of the previous gear's top) and reverse (`R`) are automatic; downshifts give a tiny nose dip and a rev-match blip. Per-gear pull multipliers keep the 0–100 / 0–160 pace close to the non-gearbox tune.
- **Gear audio**: the V8 follows speed over gear, so revs climb through each gear and drop to the next gear's revs on an upshift (the rev counter on screen falls further, to idle). `shiftCut` adds a clutch/throw tick + whoosh; `shiftEngage` layers a drivetrain thunk and metallic clack.
- **Jumping**: `Space` applies an upward impulse (8.2 m/s) to the chassis; Rapier gravity (17 m/s²) brings it back for a ~1.9 m apex / ~0.95 s air time. Landing compression, dust and audio are driven by the wheel contacts and impact velocity.
- **Traffic / AI / peds**: still use the road-coordinate simulation (`s`, `d`, IDM car-following, lane changes, knock-back). When the player hits something, the momentum-based impact model in `collideWith` computes the impulse as before and now writes the positional correction, velocity change and yaw whip straight into the Rapier chassis; the other vehicle reacts through the existing knock dynamics. Curb scrapes and the start-line wall are applied as corrections to the rigid body.
- **Visuals**: the car group takes Rapier's chassis quaternion (so it pitches under braking/acceleration); a visual sprung-body pivot adds roll out of corners (about the forward axis) and squat/dive (about the left-right axis), and the wheels follow suspension travel and steering. Jump tilt is layered on top as a visual pitch.
- **Offline**: Rapier 3D 0.21 (`@dimforge/rapier3d-compat`, Apache-2.0) is bundled as `rapier.min.js` with the WASM embedded as base64, so `file://` works with no server and no network.

## The race

- 8 electric roadster-style race cars on a grid (you start P8, plate `LEA 786`), an 8 km or 2.2 km course (see Maps) through the city at night, 8 checkpoints, the last one is the checkered finish line under the **FINISH** gantry.
- 7 AI rivals (`TEJA`, `GILANG`, `RIZKY`, `BAGAS`, `DIMAS`, `FARHAN`, `YOGA`) race the same route: they plan about 4 seconds ahead through moving traffic (`aiPlan`: thread gaps, hold back for one, overtake in the oncoming lanes where there is no median), brake when boxed in, fire their own nitro on clear straights (saved to last the race, used sooner when you are close), and drive the same car as you: same motor, gearbox, nitro, fuel burn, slipstream, close-call refuel and V8. No rubber-banding and no head start in speed for anyone.
- **Lahore traffic at night**: local cars, three variant **auto-rickshaws**, decorated **jingle trucks** ("LAHORE CARGO", "HORNS OK PLEASE" vibes), and **LAHORE METRO** / **PUNJAB ROADS** city buses, in 3 race-direction lanes plus 3 oncoming lanes.
  - Every vehicle follows the one ahead (brakes, queues in jams, changes lanes to get around a slow rickshaw, yields to you or a jaywalker). Traffic cars collide with each other and with AI racers — nothing drives through anything.
  - Traffic is modelled in low-poly (`TRAFFIC_MODELS` in `20_vehicles.js`): all modelled in Blender (see below): Mehran-style hatchbacks, open-sided three-wheel rickshaws with a driver, truck-art jingle trucks with a crown over the cab, and buses with lit windows and passengers. Each kind/variant is two shared meshes: a lit body (its `uv` holds roughness and metalness per part, `TRAFFIC_MR`; road dirt comes from the shader) and an unlit "glow" mesh for lamps, plates and painted panels.
- **Impact physics (momentum-based)**: cars have masses (roadster 1400 kg, rickshaw 420 kg, car 1350 kg, truck 5200 kg, bus 9500 kg). A hit resolves as an equal-and-opposite normal impulse (small 8% restitution) plus tangential friction, so **both** vehicles feel it:
  - a vehicle hit at more than 3 m/s is knocked off its rails for ~2 s — it slides sideways, gets punted forward/back and spins (yaw whip from which corner was hit), scrubs speed, then regains grip, straightens up and drives off in the nearest lane (or the next one, if you are right behind it); light vehicles get launched, heavy trucks/buses barely budge;
  - a softer touch is only a nudge: the other car stays under control and can't be pushed past its own pace. While it is spinning or recovering, only a new hit above 6 m/s restarts the spin, so leaning on a wreck no longer shoves it down the road;
  - after a hit above 9 m/s a traffic vehicle rolls to its kerb, stands there for 3–6 s with its hazard lights on, then carries on. Traffic behind slows down and changes lane early to go round it;
  - AI rivals get shoved off-line, spin and rejoin the race;
  - you get the opposite impulse (applied to the Rapier rigid body), a steering-neutral yaw whip that decays over ~0.7 s, and a capped rebound (max ~3 m/s thrown back on top of your closing speed) — the momentum you don't take is transferred to the other vehicle, so heavy head-on hits never fling you across the road.
  - Damage, sparks, camera shake and crash sound follow the speed *into* the other car, not the speed along it, so a scrape stays light however fast you go. Glass and debris fly above 6 m/s; above 11 m/s there is a 0.35 s beat of slow motion (not in online rooms, where the others' clocks keep running).
- **Visible damage** (`dentCar` in `20_vehicles.js`): panels crumple and paint scrapes off where the car was hit, deeper for harder hits, on your car, rivals and traffic. A hit above 7 m/s near a corner breaks that lamp; losing a headlamp also dims your beam. Struck cars blink hazards after a hit above 8 m/s (rivals at the rear only). Hard kerb hits mark your car too. Restarting repairs everything; a traffic vehicle is also repaired when it leaves one end of the route and re-enters at the other.
- **Condition** is switched off (commented out in `30_game.js` and `40_hud.js`): hits dent the car but never slow it.
- **Fuel**: drains slowly while driving, very fast while boosting. Nitro switches off when fuel hits zero.
- **Jumping**: press `Space` while on the road to launch the Rapier chassis about 1.9 m into the air for ~0.95 s. In the air the car keeps its momentum (wheels leave the ground, no engine/brake traction), pitches nose-up then nose-down, and its shadow stays on the road. Clearing a car or rival **in the air** scores a **Hopped It!** bonus (+150, grows with combo, counted as HOPS on the results screen).
- **Pedestrians**: ~58 (Old City) to ~100 (DHA Rahbar) low-poly locals — people strolling the pavements, kerb-lane walkers just inside the white line, and jaywalkers crossing the road (traffic brakes for crossers). Hit one and they go flying, tumble, lie there for a moment and dust themselves off — cartoonish, no gore. Each one gives **OOPS! Pedestrian +50** and adds to the **PEDESTRIANS** counter. AI rivals knock them flying too; jump and you clear them.
- **Scoring**: checkpoints (+100), close calls with traffic (more for oncoming, grows with combo), hopped-over cars (+150), pedestrians (+50), and banked drifts. Combo resets on a crash or after 6 s without another close call / hop / drift.
- **Slopes and slipstream**: ramps slow you on the way up and speed you up on the way down (the `push` line in `updatePlayer`, 2.4× the game's gravity along the road so short ramps are felt; rivals change pace too). Tuck in within 22 m behind traffic or a rival above 72 km/h and its slipstream pulls you along — soft white-cyan wind wisps wrap the car while you hold the tow and flare into a burst when you pull out to pass. Even without a tow, raw speed grows its own rushing streamers from about 137 km/h, fully developed around 216 km/h (`WIND_V0` / `WIND_V1` in `30_game.js`).
- **Risk refuels**: a close call gives back 2 fuel, a banked drift up to 8 (less on the long map, where fuel also burns slower).
- Wrong-way warning, pause, restart and a persistent best time per map (localStorage keys `lahoreRushBest.rahbar4` and `lahoreRushBest`) are included.

## Night Neon Lahore — visual design

- **Post-processing**: custom bloom written in-house (no external modules): scene renders to a half-float MSAA render target → bright-pass threshold → three widening separable gaussian blur passes at ¼ resolution (tight core + wide soft halo) → composite with a soft vignette and sRGB encode. Emissive HDR materials feed the bright-pass: LED light bars, headlamps/tail lamps, lamp heads, neon signs, billboards, road signs, gantries, traffic lights, string lights, the Minar's golden crescent and the `bloomMat()`-boosted sign/window textures. `bloomMat()` is selective: only texels above a brightness/threshold (and, on facades, per-region UV weights — signs strongest, shop interiors gentle, near-white bulbs extra, upper windows soft) are pushed into HDR, so walls, plaster and dark shutters do not bloom. No extra render pass is needed.
- **Volumetric lighting** (`15_volumetrics.js` + `PostFX` in `30_game.js`): the night smog is lit by its own lights, in two layers added in the composite before grading. 1) **Smog scattering**: `rtScene` carries a depth texture; a half-res HDR pass (`mVol`) rebuilds each view ray and sums the closed-form in-scattering of the 16 nearest fog lights along the camera-to-surface segment (`I = (atan((T+b)/h) − atan(b/h)) / h`, `h = √(dist⊥² + soft²)`), modulated by drifting fog noise and windowed by each light's range so halos hug their source, plus a faint height-weighted ambient ground haze. Every frame `VOL.collectLights` picks the strongest lights around the camera from `world.fogLights`: street lamps (Old City poles, Rahbar median twin lamps, roundabouts, flyover), underpass wall lamps, bridge under-lights, bus stops, shop-sign neon, billboards, bazaar string lights, the Minar floodlight and the racers' headlamps (the last added live by `racerFogLights()` in `30_game.js`). 2) **Ray-integrated light volumes**: additive cones drawn into a full-res HDR target in an extra scene pass with the camera on layer 1 only — street-lamp shafts, underpass beams, bus-stop pools and two headlight cones per racer (children of the car group, listed in `userData.beams`, so they switch on with the headlights and are hidden on the title grid). One instanced unit-cone proxy covers every lamp shaft (`world.shafts`, 68 on Old City / 518 on Rahbar, one draw call); the fragment shader intersects each view ray with the real cone (quadratic), clips the path at the scene depth (so cars, walls and the road occlude the beam softly) and applies drifting noise + Beer–Lambert extinction. Skipped cleanly when WebGL2 / HDR float targets are unavailable. Tuning: `VOL_DENSITY` / `VOL_AMBIENT` / `VOL_MAX_DIST` in `PostFX`; per-light `power`, `soft`, `range` at the `addFogLight(...)` calls and cone `density` / `tanA` / `fade` at the `addShaft(...)` calls in `10_world.js`; headlight cone shape in `headlightBeamGeometry` (`15_volumetrics.js`).
- **Speed and grading**: the composite pass streaks the screen edges with speed, nitro and slipstream (`P.rush`); engaging nitro or pulling out of a slipstream fires a short burst of crisp cyan-white radial speed lines (`P.lineBurst` → `burst` uniform), then drains the colour a little (lamps and neon keep theirs) and adds film grain.
- **Damp road**: `damp_` in `10_world.js` gives the road planar reflections: `PostFX` renders the city from a camera mirrored across a plane tangent to the road under the player (`wet.planeP` / `wet.planeN`, set each frame by `syncPlane` in `30_game.js` from `heightAt(s)`, `gradeAt(s)` and `roadAngle(s)`) into a half-res HDR target with an oblique near plane, blurs it, and the shader samples it through 9 smeared Fresnel- and puddle-weighted taps (`wet.reflVP`, `wet.tRefl`). The moving plane keeps the mirror exact on the flat road, the Khayaban-e-Jinnah flyover, the Pine Avenue bridge and the Kalma Chowk underpass — including the ramps, where the plane tilts with the grade. Fragments more than ~1–3 m from that plane (another deck, the street below the flyover, the crossing above the underpass) crossfade to the old previous-frame-bloom reflection, as does everything when the target can't be created (WebGL1 / no float buffers, `wet.planar = 0`, or the camera behind the mirror plane). The mirror pass skips road-hugging decals (`wet.skip`: road, ground, glow pools, beams, blob shadows, skids) and reuses the frame's shadow map. `world.wet.setWeather({ wetness, rain })` (0..1) tunes the sheen and adds raindrop ripple rings + drifting shimmer in the puddles; `PostFX.render` feeds `wet.time`.
- **Road PBR maps**: `makePBRMaps(size, seed, drawHeight, opts)` in `10_world.js` builds a procedural PBR set from a painted height field — a Sobel tangent-space normal map and a packed ORM map (R cavity AO, G roughness, B metalness), both `LinearEncoding` + repeat. `makeRoadMaps()` derives the road's relief and roughness from the same `roadLayout()` as `makeRoadTex()` (aggregate grain, proud repairs and tar seams, recessed trench and open cracks, raised manholes, painted markings, polished wheel tracks, oily drips) and feeds `roadMat.normalMap` / `roughnessMap` / `aoMap` (`strip()` writes `uv2` for AO). `damp_` keeps the map's dry roughness and blends the damp film and puddle water on top.
- **Surface detail**: `DETAIL` in `10_world.js` is one tileable grit texture (slope + brightness) shared by asphalt, concrete, plaster and pavement. Lamp pools and headlight beams multiply the road (`pooled`) so its texture shows in the light.
- **Underpass**: precast panels recessed over a hazard-striped plinth, a tiled band, piers, cable tray and lamps (`makeUnderpassTex`, `uwall`). Nothing at car height sticks out past the collision line.
- **Buildings**: upper windows have modelled sills, hoods, jambs and bars, drawn within 320 m; side walls are patchy plaster over brick (`makeWallTex`).
- **Moving lights**: a real spotlight for the player's headlights, plus one point light each for the nearest street lamp and nearest shop sign, so their colour sweeps over the car.
- **Motion details**: brake lights on the player, rivals and traffic; tyre marks from drifts and hard braking; rivals lean and point their nose into lane changes.
- **Sky & lighting**: smoggy grey-brown night sky lit from below by the city, with a small crescent moon and few stars, matching distance haze (`FOG_COLOR`), pale moonlight and warm bounce light. `grimy()` in `10_world.js` adds dirt and rain streaks to walls, pavement, concrete and ground; trees and hedges are leaf cards (`foliageGeo`).
- **Neon city**: shopfronts are self-lit night textures — glowing sign boards with neon tube borders, lit shop interiors with stocked shelves, counters, doorways, shutters, hanging bulbs and customers, arched Mughal-style windows on heritage buildings, lit/unlit upper-floor windows, neon vertical banners. `bloomMat()` makes the sign boards, neon borders, hanging bulbs, soft shop interiors and lit windows feed the bloom (lit villa windows and skyline towers carry HDR window colours, and traffic atlas lights/saloon strips get a capped `bloomMat()` lift). Building trims: cornices, parapets, ledges, balconies, AC boxes and rooftop water tanks. Street dressing: hanging vertical neon signs, neon spill on the pavement, produce crates, and zig-zag HDR strings of coloured bulbs over the bazaar stretches.
- **Signage & landmarks**: 20 Lahore shopfronts (LAHORE NIHARI, CHAI KHANA, BIRYANI INN, KARAHI HOUSE, CHAAT CORNER, SAMOSA KING, LASSI BAR, PARATHA POINT, FALOODA HOUSE, LAHORE BAKERY, SHALWAR KAMEEZ, HOTEL SHAHI, ANARKALI ARCADE, FRESH SABZI MARKET…), 8 neon billboards (DOODH PATTI, LAHORE NIGHTS, NIGHT RUN 2026, TOUR LAHORE FORT…), glowing green road signs (MALL ROAD / GULBERG, MINAR-E-PAKISTAN / IQBAL PARK, LAHORE FORT / OLD CITY), BUS STOP · LAHORE Metrobus shelters, mast-arm traffic lights, zebra crossings, utility poles with sagging cables, and a floodlit **Minar-e-Pakistan–style landmark** (fluted tapering tower, balcony, dome crown, golden crescent) in Iqbal Park (Old City map).
- **Wet-night road**: PBR-mapped asphalt with planar neon/lamp reflections, sodium lamp pools + long wet-look streaks and coloured neon washes on the road (instanced additive glow planes), contact shadows under vehicles.
- **Body lighting**: cars are lit mainly by reflections of a painted night street (`makeEnvTex`), with only a trace of self-light. `creaseNormals()` in `25_roadster.js` rounds shallow edges and keeps sharp ones crisp, dents included.
- **Paint wear & scratches**: `paintMat()` / `scuffable()` in `20_vehicles.js` layer per-car procedural wear over the paint (seeded uniforms, one shared `carpaint` program for player + rivals): dull oxidised patches, road film climbing from the sills, long hairline and cross scratches and wash-swirl arcs in model space (`vScP` — the GLB has no UVs), with `fwidth`-widened lines, roughness/metalness response and view-space normal perturbation so scratches catch lamp/neon highlights. Crash scrapes (`vScuff` from `dentCar`) wear paint → matte primer rim → bare-metal core and boost scratch density around the impact; `trafficMat()` keeps its own dirt/scrape shader on the same `scuffable` base.
- **Headlights everywhere**: the player, all AI rivals and every traffic vehicle throw a soft warm headlight beam onto the asphalt ahead; traffic vehicles also carry HDR lamp-glow quads (white headlights, red tail lights — instanced, 2 draw calls for the whole fleet) that feed the bloom, so oncoming traffic sparkles and same-direction traffic shows glowing tail lights.
- **Bus shelters** (`BUS STOP · LAHORE`, strip-lit, glass back, bench, sign) sit on the left pavement — kerb-side at 11.95–14.2 m lateral, well clear of the carriageway.
- **HUD** (`40_hud.js`): bottom-left, a heading-up minimap (route, side streets, rivals, checkpoint stars) with the combo and its timer around it; bottom-right, nitro fuel bar, gear, seven-segment speed and a rev counter. No panels, only a soft lens vignette.
- **Chase camera** (`updateCamera` in `30_game.js`): low and nearly level, horizon just above mid-screen.

## Sound (WebAudio synthesis + a recorded V8)

- **The racers' engine** (`ENGINE_LOOPS`, `V8` and `updateV8` in `00_core.js`): five loops of real Ford V8s, at idle, 1550, 2740, 5360 and 6480 rpm, crossfaded by revs and muffled off the throttle. `V8` holds the idle and redline (6400 rpm), the level of yours (`gain`) and of rivals (`rival`) and `grit`, the overtones that let small speakers carry it. If the clips can't be decoded, the old synth motor plays instead.
- To change the clips, edit `tools/build_engine.py`, which lists the CC0 sources, run it on a folder with the raw recordings (not in the repo), copy the numbers it prints into `ENGINE_LOOPS`, then run `node build.mjs`.
- **Master chain**: gain → dynamics compressor → speakers, plus a generated 1.9 s "street canyon" stereo convolution reverb used as a send bus.
- **Player layers (physics-driven, continuous)**: low road rumble, speed-tracking tyre hiss, wind that takes over at high speed, two-formant tyre squeal tied to drift slip, and a nitro jet. Everything cross-fades smoothly.
- **Surround voices**: the 4 nearest traffic/AI vehicles are mixed live (your V8 for rivals, on their own revs and throttle, two-stroke putter for rickshaws, diesel growl for cars/trucks/buses) with distance falloff and stereo panning; distant two-tone truck horns colour the night air.
- **SFX (layered, not blips)**: stereo noise whooshes for hopping over a vehicle (panned to its side; the close-call whoosh and checkpoint chime are commented out), multi-layer crashes (sub thump + falling-noise crunch + metallic clang partials + glass debris), thud/noise landings, gear-shift clutch tick + drivetrain thunk/clack/surge, whoosh-note overtakes, a synth-brass chord swell with arpeggio + bell for the finish, and tuned countdown notes.

## Roadster hero model (v3, `tools/build_car.py` + `src/25_roadster.js`)

- Low-poly wedge supercar modelled in Blender by a script: raked screen, framed windows, engine louvres, bonnet vents, side intakes, shut lines, wing, diffuser and cut wheel arches. The shell is lofted smoothly between hand-placed stations with rounded edges, plus arch lips, lamp clusters, hollow exhausts, grille and shut lines. About 5,500 triangles, 82 KB, one mesh with six materials (`paint`, `glass`, `dark`, `chrome`, `ledF`, `ledR`); the game swaps in its own materials, so every racer shares the geometry in its own colour.
- To change the shape, edit `tools/build_car.py`, then run `/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P tools/build_car.py` and `node build.mjs`. Add `-- some_folder` to the Blender command for preview renders. The script stops if the shell outgrows the collision box or paint covers a wheel arch. Blender is only needed for this, not to play or build.
- Wheels are built in code because they spin and steer: tyres 0.62 m in diameter and 0.20 m wide, 5-spoke rims with brake discs.
- PBR `MeshStandardMaterial` paint / glass / rims with the night-street environment map (paint carries the procedural wear + scratch shader above); **HDR LED light bars** that bloom, headlight throw on the road, nose halos, red tail wash and twin exhaust afterburner jets (`G.plume` / `G.plumeCore`, `setFlames`: blue-white core + cyan plume on the player, warm amber on rivals, with nozzle glow and cyan/amber road spill), plus the slipstream wind ribbons (`makeSlipstreamFx`). No underglow pads — the body is lit by self-lit materials, the night-sky env map and neon fill lights.
- **Visible wheel rotation**: tyres carry a canvas tread texture (40 raised lugs + grooves), sidewall lettering blocks and an amber marker ring; rims are 5-spoke with a brake disc and a fixed amber brake caliper on the steering pivot, so spinning wheels read clearly even at night. Front wheels steer; spokes, tyres and discs spin with speed.
- **Sprung body**: the shell sits on a visual roll pivot; it leans out of corners, squats under power and dives under braking, while wheel pivots follow Rapier's suspension travel (scaled slightly so wheels stay tucked in the arches).
- Pedestrians (`35_peds.js`) are built in code: sculpted heads, hands and bodies with bending elbows and knees, in shalwar kameez, waistcoats, dupattas or shirt and trousers. One InstancedMesh per body part (`PED_GEO`), outfits picked per person in `createPeds`, drawn within 150 m of the camera.

## Traffic vehicles (`tools/build_traffic.py`)

All four kinds are modelled in Blender by one script, without real brand logos. Triangle counts include the wheels.

| Kind | File | Triangles | Colours |
|---|---|---|---|
| Mehran-style hatchback | `hatch.glb` | 6,772 | 7, taxi included |
| Auto rickshaw with driver and passenger | `rickshaw.glb` | 11,889 | 3 |
| Jingle truck with crown, pennants and painted panels | `truck.glb` | 7,880 | 3 |
| Metrobus with lit windows and doors | `bus.glb` | 7,197 | 2 |

- Each file has one material per part: two paints, glass, trim, front and rear lamps. `stampVehicle` colours them; `TRAFFIC_MODELS` adds the plates, signs and truck art on top. `dentCar`, `breakLamp` and `repairCar` work on the result, so there are no separate dented models.
- Wheels turn with road speed. One wheel model (in `hatch.glb`), scaled per kind, serves every vehicle in one instanced draw call (`updateTrafficWheels`), drawn within 260 m.
- To change a model, edit the script and run `blender -b --factory-startup -P tools/build_traffic.py -- some_folder` (the preview folder is optional), then `node build.mjs`. The script stops if a model outgrows its `TRAFFIC_DEFS` size. Keep the axles in step with `TRAFFIC_WHEELS` and the lamps with `TRAF_LIGHT`.

## Street pieces (`tools/build_street.py`)

- Eight reusable pieces modelled in Blender, all in `assets/street.glb`: shop window, doorway, rolled-down shutter, striped awning, balcony section and its end, AC unit, roof tank. 24 to 194 triangles each.
- `shop()` in `10_world.js` places them with `piece()`. Windows, doors and shutters stand in front of the bays `drawFacade` painted, AC units under the painted windows. Shop signs, names and neon are the same as before, and AC units keep clear of the vertical neon signs. Shops in side streets get no shopfront pieces.
- Awnings and tanks are part of the `trims` mesh. The finer pieces are one mesh per 200 m block, cast no shadow and are drawn within 320 m. On Rahbar, trims, hanging signs and lamps that are completely in the fog are skipped (`nearOnly`), which pays for the new detail.
- To change a piece, edit the script and run `blender -b --factory-startup -P tools/build_street.py -- some_folder` (the preview folder is optional), then `node build.mjs`. Colours are in `PIECE` and the `piece()` calls.

## Fruit carts (`tools/build_cart.py`)

- A Pakistani rehri modelled in Blender: wooden handcart on four spoked wheels, sagging cloth canopy, a pile of oranges, three hands of bananas and a hanging bulb. 930 triangles, 2.0 × 1.1 × 2.2 m, 36 KB, one mesh with a material per part.
- About 60 stand in the Old City and 80 on DHA Rahbar, at the kerb in front of shops and facing the road, in six canopy colours. They are decoration only: no collision. The whole fleet is three instanced draw calls (body, cloth, bulb), and the bulb's light is baked into the vertex colours.
- Placement is under "fruit carts" in `buildWorld` (`10_world.js`): on the half of the shopfront away from the door, clear of trees, poles, shelters, crossings, side streets, ramps, the underpass, bends and roundabouts. The `0.4` there sets how many shops get one, the `30` the shortest gap in metres. Strolling pedestrians keep to the shop side of the pavement.
- To change the model, edit the script and run `blender -b --factory-startup -P tools/build_cart.py -- some_folder` (the folder gets preview renders and is optional), then `node build.mjs`. The game's colours are in `10_world.js`.

## Procedural instancing & street props (`src/12_instancing.js`)

- `instanceField()` draws many transformed copies of one prefab as tile-chunked `InstancedMesh`es. Copies are bucketed into 500 m square tiles so frustum culling still works (three r147 culls the whole mesh by `geometry.boundingSphere`, never the instance bounds, and defaults `InstancedMesh.frustumCulled` to false). Each item has world `x, y, z`, optional `yaw/pitch/roll`, scale and `tint`; `tile: 1e5` puts a sparse field in one always-drawn chunk. `MeshBuilder` merges primitives into one vertex-coloured prefab with slight baked top/bottom grounding.
- `makeStreetPropPrefabs()` models low-poly plastic monobloc chairs, round chai tables (kettle and cups on top), slatted fruit crates, terracotta pots with leaf-card foliage, and parked bicycles (torus wheels, tube frame, spokes, saddle, handlebars) in code. Their materials are instance-only: vertex-coloured Lambert for solid props, `LEAF_MAT` for foliage; tinted fields use `setColorAt` (r147 has program-cache trouble if instance and plain meshes share a material).
- The “procedural street props” block in `buildWorld` (`10_world.js`) scatters them from a separate seeded RNG so new props never reshuffle the city: about 409 props on Rahbar (38 chai-table clusters with 103 chairs, 108 crates, 126 potted plants and 34 parked bikes; pots and foliage are separate instanced fields) and 386 on Old City. Placement goes through the same road helpers as the rest of the map — `plain`, `edgeD`, shop frontage/door side, a grid of low `concreteBatch` feet (poles, shelters, billboard posts, gantry legs), trees, fruit carts and zebra/halt crossings — and table sets add a small warm light pool on the pavement.
- Props are decoration only (no collision). `world.propBlockers` is returned for pedestrians: strolling pedestrians sidestep round a prop towards the kerb (`pd.homeOut` / `pd.out` in `35_peds.js`) and crossers avoid spawning through one; `resetPeds` puts every stroller back on its lane.
- Separate meshes that repeated the same geometry are now single-chunk instanced fields — traffic-light heads and red/green faces, bus-shelter glass and signs, billboard backs, green road-sign backs, checkpoint-gantry backs — leaving only the unique textured faces as individual meshes. All scatter fields cast and receive shadow; set `cast: false` per field if the shadow pass needs trimming.

## Project layout

```
jakarta-rush/  (repo folder name kept)
├── index.html          ← the game (single self-contained file, ~6 MB, open this)
├── server.js           ← optional zero-dependency Node relay for online rooms (node server.js, port 8080)
├── three.min.js        ← three.js r147 (MIT), inlined into index.html by the build
├── rapier.min.js       ← Rapier 3D 0.21 embedded-WASM bundle (Apache-2.0), inlined into index.html by the build
├── RAPIER-LICENSE.txt  ← Apache-2.0 license text for the bundled Rapier engine
├── package.json        ← only needed to regenerate rapier.min.js (npm run build:rapier); not needed to play/build
├── assets/car.glb      ← hero car model, inlined into index.html by the build (every assets/*.glb is: car.glb becomes CAR_GLB)
├── assets/cart.glb     ← fruit cart model
├── assets/hatch.glb, rickshaw.glb, truck.glb, bus.glb ← traffic models
├── assets/street.glb   ← shopfront, balcony and rooftop pieces
├── assets/engine/*.mp3 ← the racers' V8, inlined as ENGINE_MP3
├── tools/build_engine.py ← cuts assets/engine out of the CC0 recordings
├── tools/build_car.py  ← Blender script that generates assets/car.glb
├── tools/build_cart.py ← Blender script that generates assets/cart.glb
├── tools/build_traffic.py ← Blender script that generates the four traffic models
├── tools/build_street.py ← Blender script that generates assets/street.glb
├── tools/check_ai.js      ← paste into the browser console, then `await checkAI()`: a bot races the rivals and checks their driving
├── tools/check_recovery.js ← paste into the browser console: rams a car and checks that it recovers
├── tools/rapier-entry.js ← entry that bundles @dimforge/rapier3d-compat as window.RAPIER
├── build.mjs           ← bundles src/* + assets/*.glb + assets/engine/*.mp3 + three.min.js + rapier.min.js into index.html
├── README.md
└── src/
    ├── index.template.html   HUD / overlay markup
    ├── style.css             HUD styling + vignette
    ├── 00_core.js            helpers, input, WebAudio sound engine v2 (layered synth, reverb, sfx)
    ├── 05_maps.js            the two maps: track shapes, place names, street furniture positions
    ├── 10_world.js           route, road, Lahore night city, textures, light pools
    ├── 12_instancing.js      chunked instancer, prefab mesh builder, street-prop models
    ├── 15_volumetrics.js     volumetric lighting: smog scattering shader, ray-integrated light cones, fog-light selection
    ├── 20_vehicles.js        low-poly traffic models + truck-art atlases
    ├── 25_roadster.js        hero roadster: lofted body, canopy, sprung-body pivot, wheels, lights
    ├── 27_rapier_car.js      Rapier physics for the player's car: chassis, ray-cast wheels, suspension, assists
    ├── 30_game.js            renderer, PostFX bloom, env/shadows, AI, traffic, race logic, camera, visual lean
    ├── 35_peds.js            instanced animated pedestrians + knock-over
    ├── 40_hud.js             speed cluster, minimap, callouts, results
    ├── 45_net.js             online rooms: WebSocket client, lobby UI, other players' cars, shared traffic, online ranking
    └── 50_boot.js            async boot (Rapier init) + debug hooks (window.__JR)
```

Edit anything in `src/`, then run `node build.mjs` to regenerate `index.html` (no `npm install` needed — Three.js and the prebuilt Rapier bundle are in the repo).
To regenerate the embedded Rapier bundle (e.g. after changing the version in `package.json`): `npm install && npm run build:rapier`.

## Prototype notes & tuning

- The version before the low-poly visual overhaul was verified at ~60 fps on an Apple M1 Pro at 1440×810 (bloom + shadows on, Rapier 120 Hz substeps); live frame rate has not been re-measured since.
- Car physics tuning lives in `src/27_rapier_car.js` `CFG`: `A_NORM` / `A_BOOST` (engine acceleration), `VMAX` / `VMAX_BOOST`, `BRAKE`, `HB_BRAKE`, `FRIC_F` / `FRIC_R` / `FRIC_HB` (tyre grip and handbrake drift), `STIFF` / `COMP` / `RELAX` / `MAX_TRAVEL` (suspension), `REST_H` (ride height), `STEER_MAX` (full lock, sets the crawling turning circle), `YAW_LOW` (low-speed turn rate), `CURVE_FAST` (turn sharpness at speed), `K_YAW*` / `YAW_HB_MUL` / `GRIP_USE` (steering/drift assist), `G` (gravity, also sets jump air time with `JUMP_V` in `30_game.js`). Gearbox feel lives in the same `CFG`: `GEAR_TOPS` (upshift km/h), `GEAR_PULL` (per-gear torque multipliers), `GEAR_DOWN` (downshift hysteresis), `SHIFT_UP_T` / `SHIFT_DOWN_T` (base drive-cut pause; upshifts scale 0.82–1.0× by gear), `SHIFT_DRAG`, `SHIFT_SURGE` / `SHIFT_SURGE_T` (eased torque swell), `SHIFT_KICK_UP` / `SHIFT_KICK_DOWN` (Rapier pitch impulses; upshift kick scales with gear). Visual lean/squat/shift-settle amounts and camera shift pull are at the bottom of `updatePlayer` and in `updateCamera` in `30_game.js`.
- Road, weather & paint tuning: `makePBRMaps` options (`normalStrength`, `aoStrength`, `aoRadius`, `drawRough`, `metal`), `world.wet.setWeather({ wetness, rain })`, `world.wet.planar` (0 forces the bloom fallback; `uPlanar` is the per-frame flag), `world.wet.planeP` / `planeN` (mirror plane, updated by `syncPlane` in `30_game.js`), the planar-to-bloom fade range (`nearM` smoothstep, 1–3 m off the plane) and reflection tap counts/weights in `damp_` (`10_world.js`), and `CLIP_BIAS` / `REFL_BLUR` / mirror target size in `PostFX` (`30_game.js`), paint wear range (`uPaintWear`) and scratch densities in `paintMat` (`20_vehicles.js`).
- Volumetric lighting tuning: `VOL_DENSITY` (smog scattering gain), `VOL_AMBIENT` (ground haze), `VOL_MAX_DIST` (scattering reach in metres) at the top of `PostFX` (`30_game.js`); fog-light strength, softness and reach in the `power` / `soft` / `range` arguments of `addFogLight(...)` and cone density, spread and axial fade in `addShaft(...)` (`10_world.js`); headlight cone length / spread / density in `headlightBeamGeometry` (`15_volumetrics.js`); `uConeGain` in `VOL.updateConeView` for a global multiplier on all light volumes.
- Other tuning constants: afterburner flame length/flicker and road-spill fade in `setFlames` (`30_game.js`), flame colours in `makeCar` (`25_roadster.js`), slipstream ribbon width/brightness/fade and the raw-speed streamer set in `makeSlipstreamFx` (`25_roadster.js`), high-speed wind thresholds `WIND_V0` / `WIND_V1` (`30_game.js`), radial burst strength in `compFrag` / `PostFX` (`30_game.js`), `AI_DEFS` (rival names, neon colours, plates), `AI_BOOST` / `AI_GRIP` / `AI_BRAKE` (rival nitro, cornering, braking), `JUMP_V` (jump launch speed), `clearHeightOf` (which vehicles can be hopped), `25_roadster.js` `CAR` (body stations, materials), `spawnTraffic` (density & per-lane speed), `updateTraffic` (car-following / lane changes), `collideWith` (impact impulse model + Rapier commit, and the speed thresholds for each effect), `KNOCK_TIME` / `SLOW_TIME`, `kerbD` (where wrecks park), `dentCar` / `DENT_MAX` (dent size and depth), `SUN_DIR` & shadow frustum (moonlight), `PostFX` threshold/strength/bloom division and blur spreads in `30_game.js`, `bloomMat()` / `FACADE_BLOOM_WEIGHT` gain & threshold tuning in `10_world.js`, `FACADE_DEFS` + `BILLBOARDS` (Lahore signage), `MAPS` in `05_maps.js` (tracks, road signs), street-prop scatter (pick thresholds, `rngP` seed, `tile` in `buildWorld`), `makeSkyTex` (night sky), `createPeds` / `knockPed` (pedestrians).
- Real high-poly art would need authored GLB assets (≤100k tris, 1–2K PBR textures, wheels as separate nodes) swapped in behind `makeCar`, `makeTrafficMesh` and the pedestrian parts, with `GLTFLoader` + a local server or bundled assets.
