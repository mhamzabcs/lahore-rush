shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// Building facades: lit shop-front bays at street level + a grid of upper-floor windows,
// all derived from world position so one MultiMesh draws the whole street wall.

uniform float lit_fraction = 0.2;
uniform float window_w = 2.2;
uniform float window_h = 1.75;
uniform float window_bottom = 3.9;
uniform float energy = 0.8;
uniform float shop_energy = 0.075;
uniform vec3 base_color : source_color = vec3(0.045, 0.06, 0.1);

varying vec3 v_world;
varying vec3 v_normal;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	vec3 n = normalize(v_normal);
	vec3 tint = COLOR.rgb;
	float tone = 0.75 + 0.35 * hash21(floor(v_world.xz * 0.35));
	ALBEDO = base_color * tone * tint;
	ROUGHNESS = 0.88;
	METALLIC = 0.0;
	SPECULAR = 0.3;

	float wall = step(0.5, 1.0 - abs(n.y));
	// horizontal coordinate along any vertical facade (works for curved/angled buildings)
	vec2 flat_n = normalize(n.xz + vec2(1e-5, 0.0));
	vec2 along_dir = vec2(-flat_n.y, flat_n.x);
	float along = dot(v_world.xz, along_dir);
	float y = v_world.y;

	// street-level shop bays: wide glass with pillars between bays
	float bay = fract(along / 7.0);
	float bay_id = floor(along / 7.0);
	float bay_open = step(0.22, bay) * step(bay, 0.68);
	float shop = step(0.6, y) * step(y, 2.95);
	float bay_lit = step(hash21(vec2(bay_id, 3.7)), 0.55);
	float shop_pick = hash21(vec2(bay_id, 9.1));
	vec3 shop_col = mix(vec3(0.35, 0.78, 0.95), vec3(0.85, 0.92, 1.0), step(0.45, shop_pick));
	shop_col = mix(shop_col, vec3(1.0, 0.62, 0.32), step(0.86, shop_pick));
	float shelves = 0.55 + 0.45 * step(0.45, fract(y * 2.1)) * step(0.12, fract(along * 0.9 + bay_id * 0.37));

	// upper-floor windows
	vec2 cell = vec2(along / window_w, (y - window_bottom) / window_h);
	vec2 id = floor(cell);
	vec2 f = fract(cell);
	float upper = step(window_bottom + 0.25, y);
	float win = step(0.28, f.x) * step(f.x, 0.72) * step(0.28, f.y) * step(f.y, 0.74);
	float floor_on = step(0.3, hash21(vec2(id.y, 7.7)));
	float lit = step(hash21(id + 3.1), lit_fraction) * win * upper * floor_on;
	float win_pick = hash21(id + 5.3);
	vec3 win_col = mix(vec3(0.55, 0.82, 1.0), vec3(0.9, 0.96, 1.0), step(0.5, win_pick));
	win_col = mix(win_col, vec3(1.0, 0.78, 0.48), step(0.88, win_pick));

	vec3 emit = vec3(0.0);
	emit += win_col * lit * energy;
	emit += shop_col * shop * bay_open * bay_lit * shop_energy * shelves;
	// faint warm glow along the tops of the bays
	EMISSION = emit * wall * tint;
}
