// Far trees: three crossed cards per tree, textured from the impostor atlas baked in Blender (tools/blender/build_trees.py).
// One MultiMesh per ground tile holds every species and variant: INSTANCE_CUSTOM = (atlas column of the first view, atlas row, half width, brightness).
shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, specular_disabled;

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 atlas_size = vec2(1024.0, 2048.0);
uniform vec2 tile = vec2(160.0, 256.0);
uniform float pad = 4.0;
uniform float near_start = 270.0;   // closer than this the Terrain3D instancer draws the real mesh
uniform float alpha_cut = 0.4;
uniform float mip_gain = 0.3;       // keeps thin needles from fading away in the small mipmaps
varying float bright;

void vertex() {
	vec3 v = VERTEX;
	v.xz *= INSTANCE_CUSTOM.z;
	float d = distance(MODEL_MATRIX[3].xyz, CAMERA_POSITION_WORLD);
	if (d < near_start) v = vec3(0.0);
	VERTEX = v;
	UV = (vec2(INSTANCE_CUSTOM.x + UV2.x, INSTANCE_CUSTOM.y) * tile + vec2(pad) + UV * (tile - vec2(2.0 * pad))) / atlas_size;
	bright = INSTANCE_CUSTOM.w;
}

void fragment() {
	vec4 c = texture(atlas, UV);
	vec2 dx = dFdx(UV * atlas_size); vec2 dy = dFdy(UV * atlas_size);
	float lod = max(0.0, 0.5 * log2(max(dot(dx, dx), dot(dy, dy))));
	ALBEDO = c.rgb * bright;
	ALPHA = clamp(c.a * (1.0 + lod * mip_gain), 0.0, 1.0);
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	ROUGHNESS = 0.9;
	if (!FRONT_FACING) NORMAL = -NORMAL; // the card normals are bent up and outwards: the same on both sides
}
