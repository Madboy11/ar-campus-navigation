class_name NavTheme
extends RefCounted

## Modern translucent dark-glass mobile UI theme for AR Campus Navigation.

const BG_DARK := Color(0.045, 0.065, 0.098, 1.0)
const GLASS := Color(0.070, 0.100, 0.150, 0.90)
const GLASS_STRONG := Color(0.075, 0.108, 0.165, 0.97)
const CARD := Color(0.110, 0.155, 0.225, 0.96)
const BORDER := Color(0.24, 0.34, 0.47, 0.72)
const ACCENT := Color(0.22, 0.74, 0.97, 1.0)
const GOOD := Color(0.13, 0.80, 0.47, 1.0)
const WARN := Color(0.96, 0.62, 0.07, 1.0)
const DANGER := Color(0.94, 0.28, 0.28, 1.0)
const VIOLET := Color(0.66, 0.55, 0.98, 1.0)
const TEXT := Color(0.95, 0.97, 1.0, 1.0)
const TEXT_DIM := Color(0.62, 0.71, 0.82, 1.0)


static func category_color(cat: String) -> Color:
	match cat:
		"Academic": return ACCENT
		"Admin": return VIOLET
		"Food": return WARN
		"Hostel": return Color(0.96, 0.45, 0.71)
		"Entrance": return GOOD
		"Medical": return DANGER
		_: return Color(0.58, 0.68, 0.80)


static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 14

	var b_norm := make_box(CARD, BORDER, 12, 1, 10)
	var b_hov := make_box(Color(0.16, 0.23, 0.33, 0.98), ACCENT, 12, 1, 10)
	var b_prs := make_box(Color(0.12, 0.34, 0.48, 0.98), ACCENT, 12, 1, 10)

	t.set_stylebox("normal", "Button", b_norm)
	t.set_stylebox("hover", "Button", b_hov)
	t.set_stylebox("pressed", "Button", b_prs)
	t.set_stylebox("focus", "Button", b_hov)
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", Color.WHITE)

	t.set_stylebox("normal", "LineEdit", make_box(Color(0.05, 0.08, 0.12, 0.96), BORDER, 12, 1, 10))
	t.set_stylebox("focus", "LineEdit", make_box(Color(0.05, 0.08, 0.12, 0.98), ACCENT, 12, 2, 10))
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_placeholder_color", "LineEdit", TEXT_DIM)

	t.set_stylebox("panel", "PanelContainer", make_box(GLASS, BORDER, 16, 1, 12))
	t.set_color("font_color", "Label", TEXT)
	t.set_color("font_color", "CheckButton", TEXT)
	return t


static func make_box(bg: Color, border: Color, radius: int = 12, border_w: int = 1, pad: int = 10) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_corner_radius_all(radius)
	s.set_border_width_all(border_w)
	s.content_margin_left = pad
	s.content_margin_right = pad
	s.content_margin_top = pad * 0.72
	s.content_margin_bottom = pad * 0.72
	return s


static func style_pill_button(btn: Button, color: Color, active: bool) -> void:
	if active:
		btn.add_theme_stylebox_override("normal", make_box(color, color.lightened(0.25), 14, 1, 8))
		btn.add_theme_stylebox_override("hover", make_box(color.lightened(0.08), Color.WHITE, 14, 1, 8))
		btn.add_theme_stylebox_override("pressed", make_box(color.darkened(0.15), color.lightened(0.2), 14, 1, 8))
		btn.add_theme_color_override("font_color", Color(0.03, 0.05, 0.08))
		btn.add_theme_color_override("font_hover_color", Color(0.02, 0.04, 0.06))
		btn.add_theme_color_override("font_pressed_color", Color(0.02, 0.04, 0.06))
	else:
		btn.remove_theme_stylebox_override("normal")
		btn.remove_theme_stylebox_override("hover")
		btn.remove_theme_stylebox_override("pressed")
		btn.remove_theme_color_override("font_color")
		btn.remove_theme_color_override("font_hover_color")
		btn.remove_theme_color_override("font_pressed_color")
