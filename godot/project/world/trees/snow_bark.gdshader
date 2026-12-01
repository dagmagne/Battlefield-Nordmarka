// Bark with snow lying on the upward-facing sides of the branches. albedo x vertex colour (the variant tint from Blender).
shader_type spatial;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float snow : hint_range(0.0, 1.0) = 1.0;
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.97);
uniform float snow_from : hint_range(0.0, 1.0) = 0.3;   // how steep a surface still holds snow (world normal y)
uniform float snow_soft : hint_range(0.01, 1.0) = 0.25;
varying float up;
varying vec3 wpos;

void vertex() {
	up = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	// break the edge up with the bark pattern and a little position noise
	float n = (a.r + a.g + a.b) / 3.0 - 0.5 + 0.35 * sin(wpos.x * 9.0 + wpos.y * 5.0) * sin(wpos.z * 8.0 - wpos.y * 3.0);
	float s = snow * smoothstep(snow_from, snow_from + snow_soft, up + n * 0.25);
	ALBEDO = mix(a.rgb * COLOR.rgb, snow_color, s);
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 1.0 - s;
	ROUGHNESS = mix(0.8, 0.9, s);
	SPECULAR = 0.3;
}
