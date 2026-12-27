# Color grading comparisons

Reference captures of the three grading presets, made from the built `index.html` (1280×720, headless Chromium, NVIDIA RTX 3070 Ti via ANGLE/D3D11). Each sheet stacks the same frozen frame rendered with Original, Lahore Night (default) and Neon Night — only the 3D view changes; the HUD is the normal HTML overlay on top of the canvas.

- `start-comparison.jpg` — starting grid on Firdous Market (HOTEL SHAHI / SAMOSA KING signs, rivals, crescent moon).
- `market-comparison.jpg` — Barkat Market at s = 1550 m (CHAI KHANA / BOOK ST / LAHORE BAKERY signs, string lights, wet road).
- `drive-comparison.jpg` — driving at 145 km/h on the bot-driven race (rush streaks, "CHAI KHANA" sign, traffic ahead).

Presets and tuning live in `src/16_grading.js` (`GRADE_PRESETS`); open `index.html?dev=1` and press `` ` `` to tune live.
