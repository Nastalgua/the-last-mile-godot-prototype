shader_type canvas_item;

uniform vec4 border_color : source_color = vec4(1.0, 0.55, 0.1, 1.0);
uniform float border_width_px = 2.0;
uniform float show_top = 1.0;
uniform float show_right = 1.0;
uniform float show_bottom = 1.0;
uniform float show_left = 1.0;
uniform vec2 tile_size = vec2(14.0, 14.0);

void fragment() {
	vec2 uv = UV;
	float w_x = border_width_px / max(1.0, tile_size.x);
	float w_y = border_width_px / max(1.0, tile_size.y);
	float top_mask = show_top * (1.0 - step(w_y, uv.y));
	float right_mask = show_right * (1.0 - step(w_x, 1.0 - uv.x));
	float bottom_mask = show_bottom * (1.0 - step(w_y, 1.0 - uv.y));
	float left_mask = show_left * (1.0 - step(w_x, uv.x));
	
	float border_alpha = clamp(top_mask + right_mask + bottom_mask + left_mask, 0.0, 1.0);
	COLOR = vec4(border_color.rgb, border_color.a * border_alpha);
}
