shader_type canvas_item;
render_mode unshaded;

// Local coordinates keep the light continuous across separately drawn cells.
uniform vec2 extent = vec2(1.0);
uniform bool lit = true;
uniform bool square = true;
uniform float radius = 15.1;
uniform float inset = 0.9;
varying vec2 board;
varying vec2 local;

void vertex() {
	local = VERTEX - extent * 0.5;
	board = local / max(1.0, min(extent.x, extent.y));
}

void fragment() {
	// Clip the map cells and their rim to the same radius in preview pixels.
	vec2 bounds = square ? vec2(min(extent.x, extent.y)) : extent;
	vec2 corner = max(abs(local) - (bounds * 0.5 - radius - inset), vec2(0.0));
	COLOR.a *= 1.0 - smoothstep(radius - 0.5, radius + 0.5, length(corner));
	vec2 offset = board + vec2(0.075, 0.13);
	float light = 1.15 - 0.37 * smoothstep(0.01, 0.43, dot(offset, offset));
	float grain = fract(52.982 * fract(dot(floor(board * 440.0), vec2(0.0671, 0.00584))));
	if (lit) { COLOR.rgb *= light + 0.047 * (grain - 0.5); }
}
