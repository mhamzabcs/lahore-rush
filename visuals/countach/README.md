# Lamborghini Countach concept — classic v2 (not in the game)

A standalone Rosso-red Countach concept built in Blender from `tools/build_countach.py`. Nothing in the game reads these files.

| File | What it is |
|---|---|
| `countach_classic.blend` | Blender scene: car + preview wheels + studio lights/cameras (open in Blender 5.3) |
| `countach_classic.glb` | Car only, single mesh `racecar`, no wheels (25,364 tris, smooth normals) |
| `classic_rear_close.png`, `classic_rear_34.png`, `classic_rear_direct.png`, `classic_chase.png`, `classic_front_34.png`, `classic_front_close.png`, `classic_front_side.png`, `classic_side.png` | Cycles preview renders (1280×800) |

## v2 changes (more detail, realistic curves, front end)
- **Smoother curves:** 18 station body loft with 6 sub-slices per span and 4-point quadratic rounded creases; 19-slice canopy with 10-point rounded cross-section; 48-segment wheel arches, 32-segment rolled arch lips; edge-split + smooth shading on the whole car and wheels.
- **Front rebuilt:** closed pop-up headlight cover seams on the fender tops, centre trunk-lid shut lines, triple slim hood vent slats per side, full-width dark front bumper with chrome slats, wrap-around corner returns, amber + clear corner lamps, black splitter, chrome nose badge bar.
- **Forward side detail:** denser curved windshield/side glass with black rubber trim around every window, curved wipers, tapered paint door mirrors with glass faces, taped scissor-door shut lines and roof cut line, raised-lip NACA ducts, amber front / red rear side markers, chrome fuel cap with dark centre, segmented black sills.
- **Rear:** 12-slat louvred engine cover, layered round tail lamps (2 red + 1 amber per side with dark bezel + chrome ring), centre chrome grille, `COUNTACH` script, `LEA 786` plate, 5-fin diffuser, quad exhaust tips, deck vents, whip antenna, airfoil wing with curved endplates, curved dark uprights and carbon underside strip.
- **Wheels:** rounded 36-segment tyres, deep-dish silver telephone-dial rims with 5 dark holes, hub, five tiny bolts, chrome brake discs and red calipers.
- **Views:** added `front_close` and `front_side` preview renders alongside the existing ones.

## Notes
- Frame: +x forward, +y left, +z up, metres. Axles at `x = 1.28 / -1.22`, preview wheel radius `0.326`.
- Bounds: `x -2.112..2.165`, `y ±1.04`, `z 0.125..1.211`.
- Materials: `paint`, `glass`, `dark`, `ledF`, `ledR`, `chrome`, `amber`, `white`, `red`; wheels add preview-only materials.
- Not wired into the game (`visuals/` is outside the build; `index.html` and `assets/` are untouched). The earlier Pakistan truck-art variant was removed.

## Regenerate
```
blender -b --factory-startup -P tools/build_countach.py -- --draft            # quick low-res previews
blender -b --factory-startup -P tools/build_countach.py                      # full quality + GLB + .blend
blender -b --factory-startup -P tools/build_countach.py -- front_close side  # only named views
```
