shader_type canvas_item;
render_mode unshaded;

uniform sampler2D scene : hint_screen_texture, repeat_disable, filter_linear;
uniform vec2 extent;
uniform vec2 pointer;

// The curved edge bends only the surface under the panel. Text, icons,
// chambers and the map are separate draw calls and remain pixel aligned.
void fragment() {
	vec2 p = (UV - 0.5) * extent;
	vec2 corner = max(abs(p) - extent * 0.5 + 15.0, vec2(0.0));
	vec2 q = abs(p) - extent * 0.5 + 15.0;
	float depth = 15.0 - length(corner) - min(max(q.x, q.y), 0.0);
	float cover = smoothstep(0.0, 1.25, depth);
	vec2 axis = sign(p) * (length(corner) > 0.01 ? normalize(corner) :
		(q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0)));
	float curve = exp(-0.12 * max(depth, 0.0));
	float specular = max(0.0, dot(axis, vec2(-0.53, -0.84)));
	float r = distance(UV * extent, pointer);
	float touch = 1.0 - smoothstep(0.0, 115.0, r);
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 pos = SCREEN_UV - axis * px * (10.0 + 7.0 * touch) * curve;
	pos -= px * (UV * extent - pointer) * touch * 0.15;
	vec2 offset = px * 2.8;
	vec3 bg = texture(scene, pos).rgb * 0.32;
	bg += 0.17 * (texture(scene, pos + offset).rgb + texture(scene, pos - offset).rgb
		+ texture(scene, pos + vec2(-offset.x, offset.y)).rgb + texture(scene, pos + vec2(offset.x, -offset.y)).rgb);
	float glint = (0.10 + 0.31 * specular + 0.32 * touch) * exp(-1.3 * abs(depth - 1.8));
	vec3 tint = mix(vec3(0.055, 0.11, 0.16), vec3(0.12, 0.20, 0.26), 1.0 - UV.y);
	vec3 glass = mix(tint, bg, 0.32 + 0.28 * curve);
	float edge = exp(-0.38 * abs(depth - 4.0)) * touch;
	glass += vec3(0.60, 0.87, 1.0) * (glint + 0.10 * curve + 0.13 * touch * (0.43 + curve));
	glass += vec3(0.13, 0.32, 0.34) * edge;
	glass += vec3(0.035, 0.042, 0.065) * (1.0 - smoothstep(0.0, 0.2, abs(UV.x * 0.62 + UV.y - 0.45)));
	COLOR = vec4(glass, cover * 0.89);
}
