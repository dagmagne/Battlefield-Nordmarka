// Heightfield terrain: flat grid chunks displaced in the vertex shader from the exported 2 m heightmap (R32F).
// texelFetch + manual bilinear, so it also runs on WebGL2 (float textures are not filterable there).
shader_type spatial;
render_mode cull_back;

uniform sampler2D hmap : filter_nearest, repeat_disable;
uniform sampler2D matmap : filter_linear, repeat_disable; // R lake, G road ramp, B bog, A alpine
uniform float tex = 2.0;
uniform float half_ws = 2048.0;
uniform int hn = 2048;

varying vec3 wpos;

float H(vec2 w) {
	vec2 f = clamp((w + half_ws) / tex - 0.5, vec2(0.0), vec2(float(hn) - 1.001));
	ivec2 i = ivec2(floor(f));
	vec2 t = f - vec2(i);
	float a = texelFetch(hmap, i, 0).r, b = texelFetch(hmap, i + ivec2(1, 0), 0).r;
	float c = texelFetch(hmap, i + ivec2(0, 1), 0).r, d = texelFetch(hmap, i + ivec2(1, 1), 0).r;
	return mix(mix(a, b, t.x), mix(c, d, t.x), t.y);
}

void vertex() {
	vec2 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	float h = H(w);
	VERTEX.y = h;
	float e = tex;
	NORMAL = normalize(vec3(H(w - vec2(e, 0.0)) - H(w + vec2(e, 0.0)), 2.0 * e, H(w - vec2(0.0, e)) - H(w + vec2(0.0, e))));
	wpos = vec3(w.x, h, w.y);
}

void fragment() {
	vec4 m = texture(matmap, (wpos.xz + half_ws) / (2.0 * half_ws));
	vec3 n = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec3 snow = vec3(0.86, 0.89, 0.94);
	vec3 col = snow;
	float rock = smoothstep(0.62, 0.75, 1.0 - n.y);
	col = mix(col, vec3(0.32, 0.31, 0.30), rock);
	col = mix(col, vec3(0.62, 0.70, 0.78), smoothstep(0.45, 0.6, m.r));      // lake ice
	col = mix(col, vec3(0.70, 0.71, 0.72), smoothstep(0.6, 0.72, m.g));      // plowed road / parking (packed snow)
	col = mix(col, vec3(0.78, 0.80, 0.76), m.b * 0.5);                      // bog
	ALBEDO = col;
	ROUGHNESS = mix(0.85, 0.35, smoothstep(0.45, 0.6, m.r));
	SPECULAR = 0.3;
}
