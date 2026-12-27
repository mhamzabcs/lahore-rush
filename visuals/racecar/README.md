# Race car v2 concept — white/pink widebody coupe (not in the game)

Built from the reference photo as a standalone concept. Nothing in the game reads these files yet.

| File | What it is |
|---|---|
| `racecar.blend` | Blender scene: car + preview wheels + studio lights/cameras (open in Blender 5.3) |
| `racecar.glb` | Car only, single mesh `racecar`, no wheels (17,564 tris, 7 materials) |
| `rear_close.png`, `rear_direct.png`, `rear_34.png`, `chase.png`, `front_34.png`, `side.png` | Cycles preview renders (1280×800) |

## Design notes

- White widebody fastback coupe with hot-pink accents (`accent` material).
- Roof scoop with red brake-light slit, antenna, louvered rear window showing pink roll bars and six chrome intake stacks.
- Full-width LED matrix tail panel (two 8×3 grids + centre bar), white plate `305 WDG`, pink trim lines, black diffuser with fins, quad exhausts in the same positions as the current game car (`x = -2.365..-2.07`, `y = ±0.42 ± 0.055`, `z = 0.305`).
- Rear wing with dark uprights, white endplates, pink trailing stripes; black engine-cover louvres; pink deck stripes and `86` numbers on the deck and rear quarters.
- Front: splitter with pink lip, canards, round dark LED headlights with white DRL rings, recessed hood vents, bumper intake.
- Dimensions match `tools/build_car.py` conventions: +x forward, +z up, wheelbase axles at `x = 1.42 / -1.40`, preview wheel radius `0.328`, car bounds `x -2.37..2.366`, `y ±1.046`, `z 0.135..1.55`.
- Materials: `paint`, `glass`, `dark`, `ledF`, `ledR`, `chrome`, `accent` (first six match the names the game's `glbGeos()` expects; `accent` is new).

## Not wired into the game (intentional)

If this becomes the racer model later, it needs:
- a move to `assets/car.glb` (or a new `assets/racecar.glb` + build/loader change) — `build.mjs` currently inlines every `assets/*.glb`;
- game code handling of the extra `accent` material/livery and per-racer paint colours;
- removal of the preview plate/numbers (the game draws its own plate mesh and livery);
- wheel fitment: game wheels are 0.62 m diameter at track ±0.91; preview wheels are 0.656 m at ±0.895/0.885.

## Regenerate

```
blender -b --factory-startup -P tools/build_racecar.py             # full quality renders + GLB + .blend
blender -b --factory-startup -P tools/build_racecar.py -- --draft  # quick low-res previews
blender -b --factory-startup -P tools/build_racecar.py -- side     # render only named views (after --)
```
