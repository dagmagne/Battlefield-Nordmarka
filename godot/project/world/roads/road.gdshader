// Plowed winter road as a ribbon mesh draped on the terrain (built by tools/road_mesh.gd).
// UV.x = across the road, -1..1 at the asphalt edges and beyond (out to ±1.35, the snow shoulder); UV.y = metres along the road.
// COLOR.r = how snow-covered the road is (0 main road, ~0.6 residential, ~0.8 driveway), COLOR.g = random per road.
// All noise is sampled in world space at unrelated scales, so nothing repeats.
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D noise_a : filter_linear_mipmap, repeat_enable; // seamless noise, large features
uniform sampler2D noise_b : filter_linear_mipmap, repeat_enable; // seamless noise, fine grain
uniform vec3 asphalt = vec3(0.30, 0.30, 0.31);
uniform vec3 packed_snow = vec3(0.80, 0.82, 0.86);
uniform vec3 fresh_snow = vec3(0.93, 0.95, 0.99);

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// pull the ribbon a little towards the camera so the terrain under it never shows through (no polygon offset in Godot shaders)
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vp.xyz *= 0.9985;
	POSITION = PROJECTION_MATRIX * vp;
}

float n(sampler2D s, vec2 p) { return texture(s, p).r; }

void fragment() {
	float u = UV.x, au = abs(u), along = UV.y;
	vec2 w = wpos.xz;
	float big = n(noise_a, w / 61.0) * 0.6 + n(noise_a, w / 23.0 + 0.37) * 0.4;   // patchiness over tens of metres
	float mid = n(noise_b, w / 3.7 + 0.11);
	float grain = n(noise_b, w / 0.53 + 0.71);
	float cover = COLOR.r;

	// wheel tracks: two per lane, where the asphalt is darker and bare; packed snow between and in the middle
	float tr = 0.5 + 0.5 * cos((au - 0.47) * 6.2832 / 0.44);          // peaks at |u| 0.25 and 0.69
	tr *= smoothstep(1.0, 0.85, au);
	float bare = clamp(tr * 1.2 - cover * 0.9 + (big - 0.5) * 0.8, 0.0, 1.0);
	float mid_ridge = smoothstep(0.12, 0.0, au + (mid - 0.5) * 0.12) * (0.35 + 0.65 * cover); // snow strip on the crown
	float snow = clamp(1.0 - bare + mid_ridge, 0.0, 1.0);
	snow = clamp(snow * (0.55 + 0.6 * cover) + (mid - 0.5) * 0.35, 0.0, 1.0);

	vec3 asph = asphalt * (0.82 + 0.3 * grain + 0.18 * big);
	asph = mix(asph, asph * 0.8, smoothstep(0.6, 1.0, tr));          // darker, polished in the tracks
	vec3 col = mix(asph, packed_snow * (0.93 + 0.1 * mid), smoothstep(0.35, 0.75, snow));

	// edge: plowed snow from the asphalt edge out to the shoulder, ragged, then fresh snow
	float edge = smoothstep(0.86, 1.08, au + (mid - 0.5) * 0.18 + (big - 0.5) * 0.1);
	col = mix(col, mix(packed_snow, fresh_snow, smoothstep(1.0, 1.3, au)), edge);

	ALBEDO = col;
	ROUGHNESS = mix(0.55, 0.85, max(snow, edge)) - 0.15 * smoothstep(0.6, 1.0, tr) * (1.0 - cover);
	SPECULAR = 0.35;
	// fade into the terrain snow with a noisy cut at the outer shoulder
	// UV2 = metres from the start and to the end: dead ends fade out over 4 m (junctions are covered by the other road)
	float ends = smoothstep(0.0, 4.0, min(UV2.x, UV2.y) + (mid - 0.5) * 1.5);
	ALPHA = (1.0 - smoothstep(1.18, 1.34, au + (grain - 0.5) * 0.1 + (mid - 0.5) * 0.08)) * ends;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
