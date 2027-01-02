shader_type canvas_item;
render_mode unshaded;

uniform vec4 livery : source_color = vec4(1.0);
uniform float wind = 0.0;

void fragment() {
	// The source's blue channel carries the silk folds. Leave gold fittings intact.
	vec2 p = UV;
	p.x += 0.023 * wind * sin(TIME * 2.1 + UV.y * 5.5) * smoothstep(0.14, 1.0, UV.y);
	vec4 cloth = texture(TEXTURE, p);
	float fabric = smoothstep(0.04, 0.2, cloth.b - cloth.r);
	cloth.rgb = mix(cloth.rgb, livery.rgb * (cloth.b * 1.18) + vec3(0.035), fabric);
	COLOR = cloth;
}
