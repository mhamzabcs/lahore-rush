# Assets (v2)

Assets are reused from the web build in `../../assets/`, copied here as Godot imports them from the project folder:

- `models/` — `car.glb` (hero roadster), `hatch.glb`, `rickshaw.glb`, `truck.glb`, `bus.glb`, `street.glb`, `cart.glb`
- `audio/` — `engine/*.mp3` (V8 loops), `voice/*.mp3` (3-2-1-GO), `sfx/` (hit screams)
- `data/` — route/map data exported from `src/05_maps.js` and tuning tables

Regenerate models with the Blender scripts in `../../tools/build_*.py` (they write to `../../assets/`).
