// Plowed winter road as a ribbon mesh draped on the terrain (built by tools/road_mesh.gd), and the junction pads where roads meet.
// Strips: UV.x = across the road, -1..1 at the asphalt edges, out to ±1.3 on the shoulder (whose outer vertices are sunk into the terrain,
// so the edge is wherever the ribbon dips under the snow); UV.y = metres along the road; UV2 = metres from the start / to the end.
// Pads (COLOR.b = 1): UV.x = distance from the junction centre / pad radius, a plowed open patch with no wheel tracks.
// COLOR.r = how snow-covered the road is (0 main road, ~0.55 residential, ~0.8 driveway), COLOR.g = random per road, COLOR.a = 1 two lanes.
// All noise is in world space or along the road with a per-road seed, at unrelated scales, so nothing repeats.
shader_type spatial;
render_mode cull_disabled;

uniform sampler2D noise_a : filter_linear_mipmap, repeat_enable; // seamless noise, large features
uniform sampler2D noise_b : filter_linear_mipmap, repeat_enable; // seamless noise, fine grain
uniform vec3 asphalt = vec3(0.31, 0.31, 0.32);
uniform vec3 packed_snow = vec3(0.80, 0.82, 0.86);
uniform vec3 fresh_snow = vec3(0.90, 0.92, 0.96);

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
	vec2 w = wpos.xz;
	float big = n(noise_a, w / 61.0) * 0.6 + n(noise_a, w / 23.0 + 0.37) * 0.4;   // patchiness over tens of metres
	float mid = n(noise_b, w / 3.7 + 0.11);
	float grain = n(noise_b, w / 0.53 + 0.71);
	float cover = COLOR.r;
	float pad = COLOR.b;
	vec3 asph = asphalt * (0.84 + 0.26 * grain + 0.16 * big);
	vec3 col; float snow; float edge; float alpha;

	if (pad > 0.5) {
		// junction pad: plowed, scraped, patchy slush, no lanes or tracks; ragged round edge
		float r = UV.x;
		snow = clamp(cover * 0.8 + (big - 0.5) * 0.9 + (mid - 0.5) * 0.5 + 0.15, 0.0, 1.0);
		col = mix(asph, packed_snow * (0.93 + 0.1 * mid), smoothstep(0.35, 0.75, snow));
		edge = smoothstep(0.72, 0.95, r + (mid - 0.5) * 0.25 + (big - 0.5) * 0.15);
		col = mix(col, packed_snow, edge);
		alpha = 1.0 - smoothstep(0.92, 1.0, r + (grain - 0.5) * 0.08 + (mid - 0.5) * 0.1);
	} else {
		float u = UV.x, along = UV.y, seed = COLOR.g * 97.0;
		// wheel tracks wander sideways and come and go along the road; each track has its own wander
		float wob1 = (n(noise_a, vec2(along / 47.0, seed)) - 0.5) * 0.3;
		float wob2 = (n(noise_a, vec2(along / 31.0, seed + 5.3)) - 0.5) * 0.22;
		float show = smoothstep(0.2, 0.8, n(noise_a, vec2(along / 70.0, seed + 11.7)) + (big - 0.5) * 0.3); // tracks fade in and out slowly
		float uu = u + wob1;
		float lane = abs(uu) + wob2;
		float width = 0.09 + 0.05 * n(noise_b, vec2(along / 9.0, seed + 2.1));
		// two lanes: a track pair in each; a single-lane road: one pair, one vehicle wide, near the middle
		float tr = COLOR.a > 0.5 ? max(smoothstep(width, 0.0, abs(lane - 0.28)), smoothstep(width, 0.0, abs(lane - 0.66)))
			: smoothstep(width * 1.3, 0.0, abs(lane - 0.42));
		tr *= show * smoothstep(1.0, 0.82, abs(u));
		if (cover < 0.3) {
			// main road: bare asphalt, slush in patches along the crown and the edges, tracks only as a faint polish
			float slush = smoothstep(0.55, 0.85, big + mid * 0.35) * (smoothstep(0.15, 0.0, abs(uu)) + smoothstep(0.7, 0.95, abs(u)));
			slush += smoothstep(0.78, 0.95, big) * 0.6;
			snow = clamp(slush * (1.0 - tr * 0.8) + (grain - 0.5) * 0.15, 0.0, 1.0);
			asph = mix(asph, asph * 0.88, tr * 0.6);
		} else {
			// snow-packed minor road: packed snow with darker, partly bare wheel tracks
			snow = clamp(1.0 - tr * (0.6 + 0.6 * (1.0 - cover)) * (0.6 + 0.8 * mid) + (big - 0.5) * 0.3, 0.0, 1.0);
		}
		col = mix(asph, packed_snow * (0.93 + 0.1 * mid), smoothstep(0.3, 0.75, snow));
		edge = smoothstep(0.84, 1.1, abs(u) + (mid - 0.5) * 0.22 + (big - 0.5) * 0.12);
		col = mix(col, mix(packed_snow, fresh_snow, smoothstep(1.0, 1.3, abs(u))), edge);
		float ends = smoothstep(0.0, 4.0, min(UV2.x, UV2.y) + (mid - 0.5) * 1.5); // dead ends fade out; junctions get a pad on top
		alpha = (1.0 - smoothstep(1.2, 1.3, abs(u) + (grain - 0.5) * 0.06)) * ends;
	}
	ALBEDO = col;
	ROUGHNESS = mix(0.5, 0.85, max(snow, edge));
	SPECULAR = 0.35;
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
