# Lahore Rush: graphics v3 prompt pack

Target look: [darveloff's reel](https://www.instagram.com/reels/DhaRHcLN-oH/). Useful pauses:
0:09 instancing, 0:12 PBR, 0:14 wet road, 0:19 neon, 0:22 and 0:28 final grade.
His own 10 prompts are sent only to people who comment; these are written for this codebase instead.

## How to use

1. Run the prompts in order, one opencode session and one commit each.
2. Paste **Shared rules** first, then one prompt.
3. Look at the captures yourself before moving on. Headless tests cannot see a bad picture.

## What the game has today

Measured on an M1 Pro, 1280x720, Rahbar map at s=300, vsync off.

| You asked for | Status | What is actually wrong |
|---|---|---|
| Procedural instancing | Partly there | Buildings are plain boxes. Each mesh spans the whole 8.3 km, so nothing is culled |
| PBR textures | **Missing** | No texture files at all. The five vehicle models have no UVs |
| Planar reflections | There, faulty | Image is tonemapped twice, and the sampling breaks lights into shards |
| Emissive bloom | There, too hot | Signs are blank quads clipped to white. Bloom has no letters or tubes to act on |
| Volumetric light | Faked with cones | Real fog is off. Turned on naively, the moon floods the scene blue |
| Colour grading | Tonemap only | No contrast, saturation or palette control |

| Cost | Result |
|---|---|
| Frame | about 10 ms (about 25 ms rendering at 1440p) |
| Moon shadows | 1.9M of 2.55M primitives, about 1.1 ms |
| Mirror pass | about 1.4 ms, 470 of 1,280 draw calls |
| SSR | about 0.7 ms, and it duplicates the mirror |
| Volumetric fog + 10 spotlights | adds about 1.2 ms |

Fullscreen on a Retina display will need a lower 3D render scale, before or after this work.

Before / after prototypes, no art added. The first is the target for prompt 1. The second shows
direction only, not the target: it combines the mirror, fog, lamp, headlight and grade changes. The
third is the prompt 0 wall fix, tested on a scratch copy.

![Mirror fix](mirror-before-after.jpg)
![Fog, grade, lamp colour](look-before-after.jpg)
![Underpass wall fix](wall-before-after.jpg)

---

## Shared rules (paste before every prompt)

```text
Project: Lahore Rush, Godot 4.8, Forward+, GDScript, in godot/. Read godot/README.md first.
The world is built in code (scripts/city_world.gd, scripts/main.gd), not in .tscn files.

Rules:
- Do only this task. Do not touch physics, AI, traffic logic, networking, scoring or HUD logic.
- City layout comes from the seeded _rng in city_world.gd. Do not add, remove or reorder _rng calls.
  Use a separate RandomNumberGenerator for any new detail.
- The Web export runs the Compatibility renderer: no volumetric fog, no SSR. Gate those with
  RenderingServer.get_current_rendering_method() == "forward_plus" and keep a working fallback.
- Reuse existing helpers (_multimesh, _std_mat, route.frame_at, JRUtil). No new addons.

Before you start, take captures. After you finish, take the same ones and compare them by eye:
  godot --path godot --script res://tools/capture.gd -- res://captures/NAME.png 60 accelerate -1 "" S
  with S = 300 (boulevard), 1000 (underpass), 1700 (zebra and signs), 3000 (gantry).
Also check the Old City map: capture.gd cannot select it, so add an optional 8th argument that sets
main.selected_map (the Old City id is "city") if it is not there yet.
Search the output for "SHADER ERROR", "ERROR" and "WARNING".

Then run smoke_test, route_test, bounds_test and race_test as listed in godot/README.md.
Old City is only 2.2 km long: use S = 300 and 1200 there.

Budget: at most 12 ms median at 1280x720 on an M1 Pro. Measure before and after, with nothing else
using the GPU, and report both lines:
  godot --path godot --script "$PWD/visuals/graphics-v3/perf.gd" -- 300 rahbar
  godot --path godot --script "$PWD/visuals/graphics-v3/perf.gd" -- 300 city
Do not commit. Finish with: files changed, captures taken, test results, anything not verified.
```

---

## Prompt 0: fix visible bugs

```text
Fix these rendering bugs.

1. Underpass walls show dark diagonal slashes. In city_world.gd _build_edges_and_walls(), the outer
   face uses [a1, o1, c1, a1, c0, o1], so it cuts through the wall, and o0 is never used.
   Use [o0, c0, c1, o0, c1, o1]. Capture at S=1000 to confirm the slashes are gone.
2. Checkpoint gantry text has its top half cut off (capture S=3000). The label is made in main.gd
   _build_gantry_labels() and the beam in city_world.gd _build_gantry_frames(). Find what hides it
   and move the label clear of the beam.
3. The HUD is unreadable when a bright sign sits behind it (top-left POSITION, top-right TIME).
   Put a soft dark gradient behind those two panels. Change nothing else in the HUD.
4. The headlight throw (car.gd _build_lights, "HeadlightBeam") is a blown-out white slab with a hard
   near edge. Cut _head_beam_mat.albedo_color from (0.6, 0.83, 1.2) to about (0.15, 0.2, 0.28), fade
   the near edge in JRUtil.make_beam_tex(), and let the existing SpotLight3D do most of the work.
5. Lamp heads and road pools are cool white but the light shafts are orange. Make them all sodium,
   about Color(1.0, 0.72, 0.42): lamp_mat emission, _lamp_lights, LampPools and the shaft tint.

Done when: all five are visibly fixed in the captures.
```

## Prompt 1: planar reflections

Biggest gain for the least work. This exact change was prototyped and costs no extra GPU time.

```text
Repair the wet-road mirror in city_world.gd (_setup_wet_reflection, _update_wet_reflection) and
shaders/wet_asphalt.gdshader. Keep the mirror camera maths and layer exclusions as they are.

1. The mirror camera inherits the main Environment, so its image is tonemapped and bloomed before the
   road samples it, then again on screen. Give _refl_cam its own Environment: a duplicate of the main
   one with ssr, glow, volumetric fog and adjustments off, linear tonemap, exposure 1.0.
   CityWorld is built after the WorldEnvironment, so pass it in or fetch it safely.
2. Set _refl_vp.use_hdr_2d = true, and remove the source_color hint from refl_tex because the texture
   is now linear. Check the Compatibility renderer too; if it differs there, choose by render method.
3. Replace the 9-step march (the jit / t / Q loop) with a projection of the road point itself, blurred
   vertically. The current loop turns lights into broken shards. Tested code:

     vec4 c0 = refl_vp * vec4(world_pos, 1.0);
     vec2 u0 = vec2(c0.x / c0.w * 0.5 + 0.5, 0.5 - c0.y / c0.w * 0.5) + rip * vec2(0.35, 0.5);
     float spread = mix(0.030, 0.008, puddle);   // damp = long streaks, puddle = sharp mirror
     float ws = 0.0;
     for (int k = -6; k <= 6; k++) {
         float fk = float(k) / 6.0;
         float w = exp(-fk * fk * 2.5);
         vec2 u = clamp(u0 + vec2(0.0, fk * spread * 2.2), vec2(0.002), vec2(0.998));
         refl += min(texture(refl_tex, u).rgb, vec3(8.0)) * w;
         ws += w;
     }
     refl *= step(0.0, c0.w) / ws;

4. Turn SSR off in main.gd _build_environment(). It duplicates the mirror and costs about 0.7 ms.
   Check that car paint and glass still look right from the sky reflection.
5. Zebra stripes and lane paint sit above the road and block the reflection. Lower their roughness so
   they look wet too.
6. The mirror plane follows the car, so check the underpass ramps and the bridge near s=5480.

Done when: neon reflects as continuous vertical streaks with no isolated blobs, and frame time has
not gone up. Compare with visuals/graphics-v3/mirror-before-after.jpg (left before, right after).
```

## Prompt 2: procedural instancing

```text
Make the city cheaper to draw, then use that room for real building detail. Two stages; show me
timings after stage A before starting stage B.

Stage A, culling (city_world.gd). Every ribbon and MultiMesh spans the full 8.3 km. Godot culls a
MultiMesh as one object, so the whole city is redrawn for the view, each shadow split and the mirror.
- Set cast_shadow OFF on flat things: road ribbons, pavements, kerbs, lane lines, glow quads, signs.
- Split Buildings, NeonSigns, LampPoles/Arms/Heads, trees, carts and the road ribbons into chunks of
  about 200 m of route. One helper should do the grouping for all of them.
- Set visibility_range_end on small props. Distance is measured from the chunk's centre, so use the
  wanted distance plus half the chunk length: about 350 m for props that should show to 250 m.
  Leave buildings visible for the skyline.
- Do not change the road collider.
- MIRROR_EXCLUDED and other code find nodes by name. Update every lookup for the chunked nodes
  (search for get_node and find_child), or road pieces will appear in their own reflection.
Target: primitives per frame at S=300 from about 2.55M to under 1M.

Stage B, facade kit. Buildings are one scaled box each. Add instanced modules, placed from each
building's existing transform and size, on the road-facing side only:
- floor ledges, a roof parapet, balconies with railings, window AC units, shop shutters, fabric
  awnings, rooftop water tanks and satellite dishes, and a few hanging cable runs.
- Lahore, not Miami: mixed plaster shopfronts, 3 to 5 storeys at street level, some jharokha-style
  projecting windows on the Old City map.
- Low-poly meshes built once in code (under 100 triangles each), one MultiMesh per module per chunk.
- The facade shader draws windows from world position (window_w 2.2, window_h 1.75, window_bottom
  3.9). Align balconies and AC units to that grid so they do not cover windows at random.
- Vary per instance with colour and scale. Show modules to about 180 m: visibility_range_end about
  280 m with 200 m chunks. Drive the route and check that nothing pops in nearby.

Done when: no building near the road reads as a plain box, layout and signs have not moved, primitives
are under 1.5M with stage B in, and the frame stays in budget.
```

## Prompt 3: neon signs and bloom

```text
Turn the blank neon rectangles into real lettered signs, then retune bloom around them.

Signs (city_world.gd _build_buildings_and_signs, shaders/sign.gdshader):
- Write a windowed tool script, godot/tools/bake_signs.gd, that draws the text and saves one atlas PNG
  to godot/assets/textures/signs/. Import it with mipmaps, or distant letters will shimmer. The game
  only loads the PNG, so headless tests keep working. 24 to 32 entries, horizontal and vertical. Include Urdu and English shop names. Use invented names, not real brands:
  e.g. "KARAHI HOUSE", "CHAI 24/7", "DATA CLOTH", "ANARKALI SWEETS", "چائے", "کباب", "ہوٹل".
  Check that the font used really contains Urdu glyphs and joins them correctly; bundle an
  open-licence font such as Noto Nastaliq Urdu if not.
- Turn on use_custom_data on the sign MultiMesh. Put atlas cell, style and flicker seed in it.
  INSTANCE_CUSTOM is only available in vertex(), so pass it to fragment() through a varying.
- Two styles: tube lettering on a dark board with a thin neon border, and a backlit box with dark
  letters. Match the atlas cell shape to the sign shape so letters are not stretched.
- The tube core should be nearly white and the edge saturated. About 5% of signs flicker.
- Add thin neon trim lines along some roof edges and floor ledges.

Bloom (main.gd _build_environment). Starting values that worked in a prototype:
  glow_blend_mode = SCREEN, glow_bloom = 0.0, glow_hdr_threshold = 1.0, glow_intensity = 0.8
  sign boost 3.4 -> 2.0, lamp head emission 7.5 -> 4.0
- glow_bloom above 0 makes the whole picture glow, not just lights. Keep it at 0.
- Only emissive things should bloom: signs, lamps, tail lights, nitro. Road paint must not.

Done when: you can read a sign from 40 m, its colour survives the bloom, and its letters show up as a
smeared reflection in the road.
```

## Prompt 3B: reel neon look

Added after review. In the reel (0:18 and 0:23) neon outlines whole buildings and lights their walls;
separate small signs on black boxes cannot give that look.

```text
Make the neon the main light in the street. City chunks, the facade kit, the sign atlas and the
FacadeNeonTrims module already exist: extend them. Use separate RNGs, never the layout _rng.

1. One neon colour per building. About 45% of road-facing buildings are "neon buildings", in clusters
   of 2 to 4 with dark gaps between, denser at the commercial stretches. Palette: magenta-pink,
   violet, cyan-teal, amber, a little electric blue. Neighbours differ. No white or pale colours.
2. Outline them. Run tubes in that colour along the roof edge, both vertical front corners and one or
   two ledges, about 6 to 8 cm thick, on the facade grid. A coloured edge, a thin hot centre, a halo.
3. Light the walls. Pass the building's neon colour to facade.gdshader as MultiMesh custom data
   (INSTANCE_CUSTOM through a varying) and add a soft wash on the wall that is strongest beside the
   tubes and fades over about 3 m. Do this in the shader, with no extra real lights. The wall must
   visibly take the colour: this matters more than the tubes themselves.
4. Blade signs. Turn vertical signs into tall double-sided blades that stick out from the facade over
   the pavement, facing traffic: 1.0 to 1.4 m wide, 5 to 9 m tall, bottom edge at least 3.5 m up,
   dark board, neon border. Stack upright letters top to bottom for Latin words. Urdu does not stack:
   keep it horizontal. Add 8 to 12 stacked invented names to the atlas and rebake with
   tools/bake_signs.gd. At most one per building, clear of lamps, trees, bulbs and road signs.
5. Quiet everything else. Random cool-white windows are now the brightest thing on screen. Cut their
   energy by about 60%, make most of them warm and dim, and light fewer of them.
6. Sky and road colour. Change the sky from blue-black to a dusky violet, about (0.05, 0.035, 0.075)
   with a slightly lighter, warmer horizon. Move the asphalt from blue towards a near-black neutral so
   the neon supplies the colour.
7. Reflections. Streaks wriggle like snakes; the reel's are straight, soft and long. Cut the sideways
   ripple by about 70%, lengthen the vertical blur, and raise saturation slightly. Shimmer only a
   little with time.
8. Neon spill quads and sign lights near a neon building take that building's colour.

Reference: https://www.instagram.com/reels/DhaRHcLN-oH/ at 0:18 and 0:23. Take captures at the usual
spots plus two close to neon clusters.

Done when: in a small thumbnail of the S=300 capture you see blocks of pink, violet, teal and amber
wall, not scattered white dots; blade signs are readable; streaks run straight towards the camera;
and the frame stays in budget.
```

## Prompt 4: PBR textures, city

Free CC0 sources: [Asphalt 02](https://polyhaven.com/a/asphalt_02),
[Asphalt 026 C](https://ambientcg.com/view?id=Asphalt026C),
[Painted Plaster Wall](https://polyhaven.com/a/painted_plaster_wall),
[Beige Wall 001](https://polyhaven.com/a/beige_wall_001),
[Concrete Wall 008](https://polyhaven.com/a/concrete_wall_008).
Licences: [Poly Haven](https://polyhaven.com/license), [ambientCG](https://docs.ambientcg.com/license/).

```text
Add real PBR texture sets to the road, buildings and concrete.

I will put 1K textures in godot/assets/textures/{asphalt,plaster,concrete}/ as albedo, normal and
roughness (and ao if present). If they are missing, stop and ask me; do not generate stand-ins.
Use OpenGL-style normals (nor_gl / NormalGL). If only a DirectX one exists, flip its green channel.
Import with mipmaps and VRAM compression; import normal maps as normal maps. Record each source URL
and licence in godot/assets/README.md.

The generated meshes have no tangents, so NORMAL_MAP will not work on them. Build the world-space
normal yourself, then write NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz).

- Road (wet_asphalt.gdshader): map by world_pos.xz at about 3 m per tile, and blend a second sample at
  a different scale to hide repeats. Add cracks, tar repair strips, darker tyre tracks along the lanes
  and oil stains. Water fills the low spots: puddles flatten the normal towards the road plane, darken
  albedo and drop roughness to about 0.05; dry patches stay near 0.8. Use the texture normal to
  distort the mirror lookup slightly. Set METALLIC to 0, since asphalt is not a metal.
- Buildings (facade.gdshader): plaster, using the existing along / y coordinates at about 2.5 m per
  tile. Add rain streaks under windows, damp and grime in the lowest 1.5 m, and paint colour per
  building (cream, ochre, faded green, pale blue, brick). Raise base_color to about
  (0.30, 0.27, 0.27); it is nearly black now, so no texture would be visible. Make windows recessed
  glass with varied interiors: curtains, dim rooms, tube light, TV blue.
- Walls, kerbs, median: concrete, world-space triplanar on _wall_mat, _concrete_mat and _kerb_mat.
  Paint the kerbs in worn black and yellow blocks.

- Keep the Prompt 3B neon look: the wall wash, dim windows and near-black neutral road all stay.

Done when: plaster and asphalt grain show at S=300 without obvious tiling or shimmer in motion, wet
and dry road areas look clearly different, and the frame stays in budget.
```

## Prompt 5: PBR textures, car

Overlays: [Scratches 004](https://ambientcg.com/view?id=Scratches004),
[Surface Imperfections 013](https://ambientcg.com/view?id=SurfaceImperfections013).

```text
Give the player car worn, wet, damaged paint.

car.glb has 7 surfaces and no UVs, so map in object space (triplanar from VERTEX in the model's own
space). World space would make scratches slide over the car as it moves.

- New shader godot/shaders/car_paint.gdshader for the "paint" surface, replacing _paint_mat() in
  car.gd. Keep the current colour, metallic 0.42, roughness 0.3 and clearcoat.
- Fine scratches: use the overlay's opacity map to raise roughness, cut clearcoat and lighten albedo
  slightly. Subtle when clean.
- Road grime: darker and rougher towards the sills and behind the wheels.
- Water beads on upward faces from a small procedural normal. Fade them out with distance.
- Metal flake: very fine and only visible close up. Remove it if it shimmers in the chase view.
- Uniform "damage" from 0 to 1. dent() raises it by impact speed; reset_at() returns it to 0, as it
  does for dents. High damage shows deeper scratches with primer and bare metal.
- Add a white racing number and side stripe by object-space projection, like the reel's car.
- Rivals share the car mesh. They may use the shader with damage 0, but never the player's material.
- The car is a dark silhouette from behind, which is the view the player always has. A
  prototype moved BodyFill behind and above it at (0, 2.2, 4.2) with energy 3.2 and a warm colour, and
  the rear was still mostly black. The likely cause is the "dark" material in _build_shell(), albedo
  about 0.02, which barely reflects light. Raise it to about 0.06 to 0.08 as well as moving the light.
  Set BodyFill's light_volumetric_fog_energy to 0.

Done when: the rear panel, wing and number read clearly in the chase view at S=300, scratches stay
fixed to the body while driving, and hitting traffic visibly scuffs the paint until restart.
```

## Prompt 6: volumetric light

```text
Add real volumetric fog on Forward+, and keep the existing cone meshes as the Web fallback.

main.gd _build_environment(), values from a working prototype:
  volumetric_fog_enabled = true          volumetric_fog_density = 0.009
  volumetric_fog_length = 120            volumetric_fog_anisotropy = 0.35
  volumetric_fog_ambient_inject = 0      volumetric_fog_sky_affect = 0.6
  volumetric_fog_albedo = (0.9, 0.85, 0.85)
  volumetric_fog_emission = (0.05, 0.045, 0.08), emission energy 0.35
- Set the Moon's light_volumetric_fog_energy to 0. Otherwise it fills the whole street with blue.
- Density 0.02 looked muddy and hid the shafts. Stay between 0.006 and 0.012.

Lamps (city_world.gd _build_lamps, _process): replace the 10 pooled OmniLight3D with SpotLight3D
pointing straight down: range 14, angle 52, colour (1.0, 0.66, 0.36), energy 8, fog energy 1.6, no
shadows. The pool must follow the player exactly as today, including on the undivided Old City map.
- Keep the cone shafts but cut their strength from 0.3 to about 0.16 on Forward+; fog adds the rest.
- Sign lights: fog energy about 1.5, so neon colours the air near the facades.
- Player headlight: low fog energy (about 0.3). Fog reuses past frames and fast lights leave trails.
- Mirror camera environment: fog stays off.

Haze must stay warm grey-violet with one bright warm glow at the vanishing point, as in the reel at
0:23. It must not turn the whole street brown or dull the Prompt 3B neon.

Rain, as in the reel: one GPUParticles3D that follows the camera, thin stretched streaks, about 1,500
particles, brighter near lamps, none inside the underpass. Add small ripple rings to puddles in
wet_asphalt.gdshader. Reference (MIT, keep the notice if you reuse code):
https://godotshaders.com/shader/rain-ripples-on-a-wet-floor/

Done when: distance fades into warm haze, shafts are still distinct, black areas are not washed grey,
nothing trails at 200 km/h, and fog adds no more than 1.5 ms.
```

## Prompt 7: colour grading

Do this last. Grading earlier only hides problems in the lighting.

```text
Grade the final image in main.gd _build_environment(). Allowed changes: environment and light
values, pavement and median albedo, MSAA, and one grain / chromatic-edge pass.

Palette: warm sodium haze in the distance, cool blue-violet shadows, saturated neon as the accent.
Starting values from a prototype:
  ambient_light_color = (0.36, 0.38, 0.52), ambient_light_energy = 0.75
  fog_light_color = (0.09, 0.085, 0.13)
  adjustment_enabled = true, adjustment_contrast = 1.08, adjustment_saturation = 1.1
  Moon light_color = (0.62, 0.60, 0.90)
- Try AgX against the current ACES, with exposure matched. Keep whichever holds neon hue better, and
  show me both captures.
- Neon hue comes first. If a setting makes pink, violet or teal look duller, reject it.
- The pavement and median are too blue. Correct their albedo rather than grading it out.
- Shadows should be dark but still show facade shape. Ambient too red or purple turns the street
  maroon, which already happened in one prototype.
- Add light film grain and a very slight chromatic edge that grows with speed and nitro. Draw this
  pass below every HUD layer so the HUD is untouched. The vignette
  already exists in hud_vignette.gd; do not add a second one.
- Turn on MSAA 2x for Forward+ and check thin poles, cables and signs.
- No LUT unless I ask. adjustment_color_correction can take one later as a Texture3D.

Done when: captures at all four spots and Old City look like the same film, the car separates from the
road, and the HUD colours have not changed.
```

## Prompt 8: trees

Target: godot/captures/refs/board_trees.png, approved by the user. The concepts in its top row are the
minimum quality, not the ceiling.

```text
Replace the primitive street trees with four Blender models: neem, amaltas, peepal and date palm.

Build them ONE AT A TIME with a new script tools/build_trees.py (bpy, run with blender -b
--factory-startup, same style as tools/build_traffic.py). For each tree: model, render a preview in
Blender, compare it with the board, improve it, export, put it in the game, capture it on the street,
measure, and only then start the next one. Order: neem, date palm, amaltas, peepal.

- Look: a tapered, slightly bent trunk with visible branches; canopy from leaf-cluster cards around
  several clumps with gaps of sky, never a ball; soft, irregular outline. Neem: fine feathery leaves.
  Amaltas: hanging yellow flower chains. Peepal: broad heart-shaped leaves, widest crown. Date palm:
  ringed trunk, about 20 arched feathered fronds, some drooping. Point canopy normals outward from
  each clump so lamps and neon shade it softly.
- Leaf textures: draw them yourself in Python into ONE shared atlas, 1024x1024 or smaller, with
  mipmaps, dilated colour under the transparent area and alpha that still covers at distance. One
  bark area in the same atlas. No downloads.
- Budget per tree: at most 650 triangles near and 160 far, ONE surface and ONE shared material for
  trunk and leaves. Alpha scissor, never alpha blending. No shadow casting beyond what trees do now.
- In the game: extend _build_trees() with _chunked_multimesh. Keep every tree position and the
  existing tree rng calls exactly as they are; choose the species with a separate RNG. Palms mainly
  along the commercial stretches, broad trees elsewhere. Near and far versions switch with
  visibility ranges and must not pop noticeably. Trees may be fewer draw calls than today, not more
  than about 10 percent above.
- Trees must cover fewer signs: raise canopies above shopfronts, and where a tree stands within about
  5 m of a blade sign use a slim species or a smaller scale. Keep trees clear of lamps and bulbs.
- Shader: one small tree shader with a gentle wind sway in the vertex stage, faint light coming
  through leaves, a soft tint from the nearest neon building through instance data if it is nearly
  free, and the same distance haze as the rest of the street. It must not be black at night and must
  not glow. It must work in the Compatibility renderer.
- Mirror: trees in the wet road may use the far version only.

Done when: at S=300 on both maps the trees are recognisable species with leaves and branches, more
signs are readable than before, and neither map is slower than before this prompt.
```

## Prompt 9: people and vehicles

Target: godot/captures/refs/board_shapes.png, approved by the user. The people in its top row are the
minimum quality. For vehicles, keep today's body shapes and add what the board's captions say.

```text
Replace the box people and refine the four traffic vehicles, modelled in Blender. Build them ONE AT A
TIME: model, preview, compare with the board, improve, export, put in the game, capture at night,
measure, and only then start the next. Order: people, rickshaw, truck, hatchback, bus.

People (scripts/peds.gd, new script tools/build_people.py):
- Four bodies: kameez with cap, kameez with waistcoat, woman with kameez and dupatta, shirt with
  trousers. About 650 to 980 triangles each. Rounded head, neck, shoulders, sleeves, hands, shoes, and
  a kameez that flares to the knee. Simple faces: no eyes needed, a hint of nose and hairline is enough.
- Movement stays exactly as it is: walk, fly and down states, speeds, hit sizes, and the leg and arm
  pivots in Ped (leg_l, leg_r, arm_l, arm_r; hips at y 0.86, shoulders at y 1.38). Bake each body with
  a limb id and weight in vertex data and swing the limbs in one vertex shader, or keep the pivots with
  fewer meshes: choose whichever is faster when measured. The kameez hem must follow the legs a little,
  with no leg poking through it.
- Today each person is about nine meshes. Aim for one mesh and one draw per person, or fewer draws with
  a MultiMesh per body. Colours come from instance data: clothes from the existing PED_ palettes,
  existing random calls unchanged so the same people appear in the same places. Any new choice uses a
  separate RNG.
- They must be readable at night against dark walls: same soft night fill as the trees, no glow.

Vehicles (scripts/traffic.gd, extend tools/build_traffic.py):
- Rickshaw: painted back panel with flowers, borders and Urdu lettering; decorated side panels and
  hood trim. It has 9,116 triangles today; reduce hidden and tiny parts while adding this.
- Truck: taller, forward-leaning crown over the cab, painted truck-art panels on the crown, sides and
  tailgate, mirror-work dots, hanging chain fringe. Peacock, flower, heart and border motifs.
- Hatchback: same shape, rounder edges, better headlamps, tail lamps, grille, door lines, plate.
- Bus: same shape, rounder edges, window frames, lit destination board, better lamps, door detail.
- Art: draw all patterns yourself in Python into ONE shared texture atlas, 2048x2048 or smaller, with
  mipmaps. Pakistani truck-art style, original designs, nothing copied from the photos. No brand names,
  no real slogans. Urdu must be real words, spelled correctly, joined and right to left: use only the
  words already on the shop signs in the game, rendered the same way tools/bake_signs.gd does it.
- Surfaces: today 9 to 14 per vehicle. Join them down to 3 or fewer (paint and art, glass, lamps) with
  colour in vertex data or the atlas. The colour variants in TRAFFIC_DEFS must still work.
- TRAFFIC_DEFS sizes, masses and speeds, TRAFFIC_WHEELS axles, collision, lights at night, headlight
  and tail-lamp behaviour do not change. Everything, including the truck crown, stays inside the
  collision box.
- Write the new files only under godot/assets/. The web build in the repository root uses
  assets/*.glb: leave those exactly as they are.
- Leave the player car, the rivals' cars, the trees and the street look alone.

Budget: no model above 7,000 triangles. At S=300 on both maps, and at one busy spot per map with many
people and vehicles in view, the frame median must not rise by more than 0.15 ms and draw calls must
fall. If it rises, simplify.

Done when: at night on the street a person reads as a person in Pakistani clothes, the rickshaw and
truck are clearly Pakistani, all of them still move, crash and light up as before, and neither map is
slower.
```

## Prompt 10: input lag and buildings on the road

Reported by the user while playing full screen on a 3024x1964 MacBook Pro display.

```text
A. Input feels laggy.
Known so far: every frame time in this pack was measured at 1280x720, but full screen renders the 3D
view at the display's full pixel size, about 6.5 times as many pixels, with no render scale set.
On top of that, steering is smoothed twice in a row at rate 12 (main.gd _steer, then car.gd
_steer_angle), which adds well over 0.1 s before the car answers.
1. Measure first: perf.gd in a window that renders 3024x1890 pixels, both maps, S=300 and one busy
   spot, on battery and noting power state. Report median and 95th percentile. Extend perf.gd with an
   optional size argument that keeps the old usage working.
2. Set the 3D render scale automatically from the window's real pixel size, at start and on every
   resize or full-screen change, so the 3D view costs about the same at any window size. The HUD and
   text stay at full resolution. Try the scaling modes this Godot version offers on Metal (FSR 1,
   MetalFX spatial, bilinear) and choose by picture and cost; no temporal mode that adds delay or
   ghosting. Neon signs, the wet road and rain must stay crisp. Compatibility uses bilinear.
   Mirror and screen-space shader code that uses SCREEN_UV, FRAGCOORD or viewport size (wet road,
   tree dither, grain) must still line up at any scale.
   Target full screen: median 12 ms or less and 95th percentile under 16 ms, so it holds 60 fps.
3. Look for frames spikes too: shader compile hitches, first-use loads, per-frame script cost.
4. Check frame queueing (rendering_device/vsync frame queue size, swapchain images) and use the
   lowest-delay setting that does not drop frames.
5. Steering: remove the doubled delay. Raise the first smoothing so a key press reaches 63 percent of
   the front wheel's target angle in at most about 90 ms in total, without making the car twitchy at speed
   or changing top steering angle, grip or physics. Throttle and brake stay immediate.
   Report the time from key press to 63 percent of steering, before and after.

B. Buildings stand on the road.
At Rahbar about S=561, 24 m before the left turn into Main Boulevard, a brown building stands on the
carriageway. Buildings in _build_buildings_and_signs() (main rows, side-street rows and the closing
blocks) are placed from their own stretch of road only; nothing checks whether the box lands on another
stretch at a bend, U-turn, roundabout or side street. The web build has this check: see nearRoad() and
onArm() in src/10_world.js. It was never ported.
1. Write a check that samples each building's whole footprint against the full road width, pavements
   included, of the entire route, the roundabout paths and the side-street arms (except the arm a row
   belongs to, beside it). Different heights count as separate only where a flyover or underpass
   really passes above or below.
2. List every offending building on both maps before the fix (S, side or arm, overlap in metres).
3. Fix with the least change: reduce the depth or width, or push it back along its own normal; drop it
   if it still overlaps. Keep every _rng call in the same order so the rest of the city is unchanged.
   Its signs, facade parts, neon tubes, pools and roof items must follow or go with it: nothing may
   float. No open gap showing emptiness behind the street: if dropping leaves a hole, fill it with a
   building that fits, using a separate RNG.
4. Do the same check for trees, lamps, carts, shelters, billboards and signs standing on a carriageway,
   and fix those in the same way.
5. Add tests/road_clear_test.gd: fails if any building or prop footprint overlaps a carriageway on
   either map.
```

## Prompt 12: monsoon night sky and natural light

Target: row A of godot/captures/refs/board_night.png, chosen by the user. The real photos set the mood;
the painted game picture is only a rough guide. The user's words: "there is no natural light of the
night, no natural sky. Everything feels off."

```text
Causes found: the sky is a two-colour gradient with no clouds although it rains; ambient light is one
flat colour from every direction, so shapes do not read; about half of the picture is close to black
(below 25 of 255); lamps show a beam but hardly light the road, people and walls below them; the peach
haze does not match the violet sky, so far buildings and the tan land forms look like flat cut-outs.

1. Sky (night_sky.gdshader): low, heavy monsoon cloud with real structure. Two layers of tiling noise
   from one small texture made in code, projected on a flat cloud plane so it flattens to the horizon,
   drifting slowly. Lit from below by the city: warm orange-brown near the horizon and over the busy
   parts, falling to dark slate blue overhead. A few thinner places with a faint, cool moon glow behind
   the cloud, no hard moon disc, no stars. No banding: add a little dither. Clouds must not swim or
   pop, and must stay calmer than the neon. An occasional soft distant lightning flicker inside the
   cloud, every 25 to 60 s, no thunder needed, off when reduced motion is on.
   Drifting clouds must not rebuild the sky's reflection map every frame: keep the reflection pass
   static, with colours that match the new sky.
2. Sky light: replace the flat ambient with a cheap directional one: cool slate from above, warm city
   bounce from the sides and below, so tops, sides and undersides differ. Use the sky or a hemisphere
   term, whichever is cheaper, and apply the same to the unshaded materials (trees, people) so
   everything belongs to one night. The moon light becomes a soft, dim, cool key from the direction of
   the moon glow in the sky.
3. Lamps really light things: a visible warm pool on road, pavement, lower walls, cars and people near a
   lamp, fading naturally. Keep the number of real lights as it is; widen or raise the existing ones
   and use the baked glow pools and shader terms for the rest. Neon spills a little onto the pavement
   and neighbouring walls. Nothing may look like a sticker with a hard edge.
4. Haze: one colour family with the sky's horizon at every distance and direction, thinner near, so far
   buildings fade into the cloud glow instead of being cut out. Same colours in the wet-road mirror.
   Give the flat tan land forms near Old City S=1200 a proper dark material that takes the haze.
   Where the view between buildings is open to a bare horizon (Rahbar S=585 after buildings were cleared
   off the road, and the roundabout at S=6642), show a low, hazy far skyline with a few lit windows,
   cheap and well behind the road, so no direction looks empty. Add turn_585 and ring_6642 to the captures.
5. Darkness: at most about 25 percent of the pixels below 25 of 255 at the capture spots, HUD excluded,
   without going grey or milky. Real blacks remain under cars and in doorways. Neon stays the brightest
   and most colourful thing, the road stays wet and mirror-like, the car stays rich red. No blue flood.
6. Compatibility renderer (web): the same sky and a matching ambient, without volumetric fog.

Work in this order, and after each step capture and compare with row A before going on. Make up to
three rounds on the whole picture at the end. Judge it as a driver would: does it feel like a real
rainy night in Lahore?

Done when: the sky reads as monsoon cloud at first glance, shapes are readable away from neon, lamps
light the street, near and far belong together, and full-screen speed is within 0.3 ms of before.
```

---

## References

- Godot: [volumetric fog](https://docs.godotengine.org/en/stable/tutorials/3d/volumetric_fog.html),
  [environment and post-processing](https://docs.godotengine.org/en/stable/tutorials/3d/environment_and_post_processing.html),
  [MultiMesh](https://docs.godotengine.org/en/stable/tutorials/performance/using_multimesh.html),
  [visibility ranges](https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html),
  [spatial shaders](https://docs.godotengine.org/en/stable/tutorials/shaders/shader_reference/spatial_shader.html)
- Wet road shader, MIT: [puddles](https://godotshaders.com/shader/wet-floor-shader-with-puddles/),
  [rain ripples](https://godotshaders.com/shader/rain-ripples-on-a-wet-floor/)

Not recommended now: AreaLight3D for each sign (Godot's docs warn that one in view adds GPU cost to
every rendered object) and SDFGI (a poor fit for a fast 8 km night route already lit by pooled lights).
