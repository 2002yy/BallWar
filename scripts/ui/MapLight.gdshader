shader_type canvas_item;
render_mode unshaded;

// Local coordinates keep the light continuous across separately drawn cells.
uniform vec2 extent = vec2(1.0);
varying vec2 board;

void vertex() {
	board = (VERTEX - extent * 0.5) / max(1.0, min(extent.x, extent.y));
}

void fragment() {
	vec2 offset = board + vec2(0.075, 0.13);
	float light = 1.15 - 0.37 * smoothstep(0.01, 0.43, dot(offset, offset));
	float grain = fract(52.982 * fract(dot(floor(board * 440.0), vec2(0.0671, 0.00584))));
	COLOR.rgb = COLOR.rgb * (light + 0.047 * (grain - 0.5));
}
