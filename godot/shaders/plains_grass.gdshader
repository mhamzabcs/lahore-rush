shader_type spatial;
render_mode world_vertex_coords, cull_disabled, diffuse_lambert, specular_disabled;
// Silky meadow: many thin blades, all combed downwind, with ripples and a sheen running along them.
// A blade starts in the colour of the ground under it and is lit like the ground, so the field reads as
// one soft mass. The mesh only holds upright blades: UV = root in the patch, UV2.x = side * (1 - t) with
// t = 0 at the root and 1 at the tip, UV2.y = rank 0..1. High ranks go first with distance (see
// plains_world.gd, GRASS_LODS) and the blades left get wider to cover for them.

#include "res://shaders/plains.gdshaderinc"

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 tip_gold : source_color = vec3(1.0, 0.84, 0.44);
uniform vec3 tip_amber : source_color = vec3(0.97, 0.64, 0.28);
uniform vec3 sheen : source_color = vec3(1.0, 0.93, 0.66);
uniform float half_width = 0.012;
uniform vec2 keep = vec2(0.25, 0.08); // share of blades left in the middle and far meshes
uniform float fade_from = 150.0;
uniform float fade_to = 225.0; // the grass has sunk into the field here

// one value per blade: interpolated, they overshoot at the edges of the thinnest blades (black dots)
varying flat vec3 v_root;
varying flat vec3 v_tip;
varying float v_t;

// where the player's car has just been, newest first: x, z, pressed down 0..1, blown by its draught 0..1
uniform vec4 trail[8];
uniform vec3 trail_area = vec3(0.0); // circle around all of it: x, z, radius. Other blades skip the loop

void vertex() {
	vec3 root = (MODEL_MATRIX * vec4(UV.x, 0.0, UV.y, 1.0)).xyz;
	vec2 to_cam = CAMERA_POSITION_WORLD.xz - root.xz;
	float dist = length(to_cam);
	v_t = 1.0 - abs(UV2.x);
	float n = textureLod(noise_tex, field_uv_a(root.xz), 0.0).r;
	float m = textureLod(noise_tex, field_uv_b(root.xz), 0.0).r;
	float drift = textureLod(noise_tex, root.xz * 0.021 + 0.61, 0.0).r;

	float left = mix(1.0, keep.x, smoothstep(12.0, 34.0, dist));
	left = mix(left, keep.y, smoothstep(75.0, 110.0, dist));
	float size = mix(0.55, 1.2, smoothstep(0.34, 0.62, drift)); // low hollows, taller drifts
	size *= 1.0 - smoothstep(left * 0.8, left, UV2.y * 0.999);
	size *= 1.0 - smoothstep(fade_from, fade_to, dist);
	float y = (VERTEX.y - root.y) * size;

	// long gusts, and finer ripples that follow them
	float gust = wind_gust(root.xz);
	float ripple = 0.5 + 0.5 * sin(dot(root.xz, wind_dir) * 0.62 - cloud_time * 3.4 + drift * 14.0);
	float flow = gust * (0.65 + 0.35 * ripple);
	float turn = (drift - 0.5) * 1.6 + (UV2.y - 0.5) * 0.35; // the combing curves gently over the field
	vec2 dir = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * wind_dir;
	float bend = 0.45 + 0.75 * flow;
	vec2 lean = dir * bend;
	float rise = 1.0 - 0.32 * bend * v_t;
	if (distance(root.xz, trail_area.xy) < trail_area.z) {
		float press = 0.0;
		float wash = 0.0;
		vec2 press_dir = vec2(0.0);
		vec2 wash_dir = vec2(0.0);
		for (int i = 0; i < 7; i++) {
			vec4 a = trail[i];
			vec4 b = trail[i + 1];
			vec2 ab = a.xy - b.xy;
			float len = length(ab);
			if (len < 0.01) {
				continue;
			}
			vec2 from_b = root.xz - b.xy;
			float h = clamp(dot(from_b, ab) / (len * len), 0.0, 1.0);
			vec2 off = from_b - ab * h;
			float d = length(off);
			vec4 at = mix(b, a, h);
			vec2 away = off / max(d, 0.05);
			float k = at.z * (1.0 - smoothstep(1.0, 1.8, d));
			if (k > press) {
				press = k;
				press_dir = away * 0.7 + ab / len * 0.7;
			}
			k = at.w * (1.0 - smoothstep(1.2, 5.5, d));
			if (k > wash) {
				wash = k;
				wash_dir = away * 0.6 + ab / len * 0.9;
			}
		}
		wash *= 0.85 + 0.15 * sin(cloud_time * 23.0 + dot(root.xz, vec2(1.7, 2.3)));
		lean = mix(lean, wash_dir * 1.1, wash);
		lean = mix(lean, press_dir, press);
		rise = mix(rise * (1.0 - 0.35 * wash * v_t), 0.14, press);
	}
	VERTEX = root;
	VERTEX.xz += lean * y * v_t;
	VERTEX.y += y * rise;
	// always broadside to the camera
	float w = half_width * pow(left, -0.75) * max(1.0, dist / 110.0);
	VERTEX.xz += vec2(-to_cam.y, to_cam.x) / max(dist, 0.01) * sign(UV2.x) * sqrt(abs(UV2.x)) * w;

	vec3 ground = field_color(n, m);
	v_root = ground * vec3(0.84, 0.78, 0.78);
	vec3 tip = mix(tip_gold, tip_amber, smoothstep(0.44, 0.60, m * 0.5 + drift * 0.5));
	v_tip = mix(ground, tip, 0.70);
	v_tip = mix(v_tip, sheen, 0.60 * smoothstep(0.38, 0.85, flow));
}

void fragment() {
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	ALBEDO = mix(v_root, v_tip, clamp(v_t, 0.0, 1.0));
	ROUGHNESS = 1.0;
}
