// Plowed winter road as a ribbon mesh draped on the terrain (built by tools/road_mesh.gd). Every strip is drawn twice, alpha blended:
// surface = 0: the shoulder, packed snow under the whole strip that fades softly into the terrain snow outside the road edge;
// surface = 1: the road itself, asphalt and/or packed snow with wheel tracks, with a soft uneven edge that lets the shoulder show.
// UV.x = metres from the centre line, UV.y = metres along the road; UV2.x = half width of the road here, UV2.y = 1 on two-lane roads.
// COLOR.r = how snow-covered the road is (0 main road, ~0.55 residential, ~0.8 driveway; blended towards the other road near a junction),
// COLOR.g = random per road, COLOR.b = 1 close to a junction (no wheel tracks there), COLOR.a = fade at the ends of the strip.
// All noise is in world space or along the road with a per-road seed, at unrelated scales, so nothing repeats.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

uniform float surface = 1.0;
uniform sampler2D noise_a : filter_linear_mipmap, repeat_enable; // seamless noise, large features
uniform sampler2D noise_b : filter_linear_mipmap, repeat_enable; // seamless noise, fine grain
uniform vec3 asphalt = vec3(0.30, 0.30, 0.31);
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
	float wave = n(noise_a, w / 27.0 + 0.19);                       // smooth, several metres long: the shape of the edges
	float off = UV.x, along = UV.y, hw = UV2.x;
	float out_m = abs(off) - hw;                                  // metres outside the road edge (negative on the road)
	float ends = smoothstep(0.0, 1.0, COLOR.a * 1.6 - 0.3 + (wave - 0.5) * 0.5);
	vec3 packed = packed_snow * (0.94 + 0.09 * mid + 0.04 * big);

	if (surface < 0.5) {
		// shoulder: packed snow by the road, lighter outwards, gone SHOULDER metres out
		ALBEDO = mix(packed, fresh_snow, smoothstep(0.0, 1.5, out_m));
		ROUGHNESS = 0.85;
		ALPHA = (1.0 - smoothstep(0.15, 1.7, out_m + (wave - 0.5) * 0.6)) * ends;
	} else {
		float cover = COLOR.r, seed = COLOR.g * 97.0;
		// one pair of wheel tracks on the snow roads, wandering sideways and fading in and out along the road; none on bare asphalt
		float wander = (n(noise_a, vec2(along / 53.0, seed)) - 0.5) * 0.7;
		float gauge = 0.78 + (n(noise_a, vec2(along / 37.0, seed + 5.3)) - 0.5) * 0.25;
		float tw = 0.3 + 0.2 * n(noise_b, vec2(along / 11.0, seed + 2.1));
		float tr = smoothstep(tw, 0.05, abs(abs(off + wander) - gauge));
		tr *= smoothstep(0.15, 0.7, n(noise_a, vec2(along / 70.0, seed + 11.7)) + (big - 0.5) * 0.3) * (1.0 - COLOR.b);
		// snow on the road: none on main roads, all over the small ones, in patches where one turns into the other
		float snow = smoothstep(0.18, 0.5, cover + (big - 0.5) * 0.3 + (n(noise_a, w / 9.0 + 0.53) - 0.5) * 0.3);
		vec3 asph = asphalt * (0.86 + 0.22 * grain + 0.16 * big);
		// main roads: faintly darker where the wheels run in each lane, a little grit and salt between
		float lanes = UV2.y > 0.5 ? smoothstep(0.3, 0.0, abs(abs(off / hw) - 0.5)) : smoothstep(0.45, 0.1, abs(abs(off / hw) - 0.42));
		asph *= 1.05 - 0.09 * lanes * (0.6 + 0.8 * big);
		vec3 worn = mix(packed, asph, 0.35 + 0.3 * (1.0 - cover) * mid);   // grey, partly worn-through snow in the tracks
		vec3 col = mix(asph, mix(packed, worn, tr * (0.55 + 0.6 * mid)), snow);
		ALBEDO = col;
		ROUGHNESS = mix(0.55, 0.85, snow);
		// soft uneven edge, wandering up to ~half a metre in over the asphalt
		ALPHA = (1.0 - smoothstep(-0.5, 0.0, out_m + (wave - 0.5) * 0.8 + (big - 0.5) * 0.3)) * ends;
	}
	SPECULAR = 0.35;
}
