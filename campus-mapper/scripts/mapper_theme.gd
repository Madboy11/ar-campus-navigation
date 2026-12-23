class_name MapperTheme
extends RefCounted

## Crisp dark-slate + cyan/emerald/amber mobile theme for Campus Mapper.

const BG_DARK := Color(0.055, 0.075, 0.110, 1.0)
const BG_PANEL := Color(0.090, 0.125, 0.180, 0.96)
const BG_CARD := Color(0.115, 0.160, 0.228, 1.0)
const BORDER := Color(0.20, 0.28, 0.39, 1.0)
const ACCENT := Color(0.22, 0.74, 0.97, 1.0) # sky cyan
const GOOD := Color(0.13, 0.77, 0.45, 1.0) # emerald
const WARN := Color(0.96, 0.62, 0.07, 1.0) # amber
const DANGER := Color(0.94, 0.27, 0.27, 1.0) # red
const TEXT := Color(0.94, 0.96, 0.99, 1.0)
const TEXT_DIM := Color(0.58, 0.67, 0.78, 1.0)


static func build_theme() -> Theme:
	var t := Theme.new()
	t.default_font_size = 15

	var btn_normal := make_box(BG_CARD, BORDER, 10, 1, 10)
	var btn_hover := make_box(Color(0.16, 0.22, 0.31), ACCENT, 10, 1, 10)
	var btn_pressed := make_box(Color(0.14, 0.36, 0.49), ACCENT, 10, 1, 10)
	var btn_disabled := make_box(Color(0.08, 0.10, 0.14), Color(0.16, 0.20, 0.26), 10, 1, 10)

	t.set_stylebox("normal", "Button", btn_normal)
	t.set_stylebox("hover", "Button", btn_hover)
	t.set_stylebox("pressed", "Button", btn_pressed)
	t.set_stylebox("focus", "Button", btn_hover)
	t.set_stylebox("disabled", "Button", btn_disabled)
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", Color.WHITE)
	t.set_color("font_disabled_color", "Button", TEXT_DIM)

	var line_normal := make_box(Color(0.06, 0.09, 0.14), BORDER, 8, 1, 8)
	var line_focus := make_box(Color(0.06, 0.09, 0.14), ACCENT, 8, 2, 8)
	t.set_stylebox("normal", "LineEdit", line_normal)
	t.set_stylebox("focus", "LineEdit", line_focus)
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_placeholder_color", "LineEdit", TEXT_DIM)
	t.set_color("caret_color", "LineEdit", ACCENT)

	t.set_stylebox("normal", "OptionButton", btn_normal)
	t.set_stylebox("hover", "OptionButton", btn_hover)
	t.set_stylebox("pressed", "OptionButton", btn_pressed)
	t.set_color("font_color", "OptionButton", TEXT)

	var panel_bg := make_box(BG_PANEL, BORDER, 14, 1, 12)
	t.set_stylebox("panel", "PanelContainer", panel_bg)
	t.set_color("font_color", "Label", TEXT)
	t.set_color("font_color", "CheckButton", TEXT)
	return t


static func make_box(bg: Color, border: Color, radius: int = 10, border_w: int = 1, pad: int = 10) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_corner_radius_all(radius)
	s.set_border_width_all(border_w)
	s.content_margin_left = pad
	s.content_margin_right = pad
	s.content_margin_top = pad * 0.75
	s.content_margin_bottom = pad * 0.75
	return s


static func make_accent_button(btn: Button, color: Color) -> void:
	btn.add_theme_stylebox_override("normal", make_box(color, color.lightened(0.2), 10, 1, 10))
	btn.add_theme_stylebox_override("hover", make_box(color.lightened(0.1), Color.WHITE, 10, 1, 10))
	btn.add_theme_stylebox_override("pressed", make_box(color.darkened(0.15), color.lightened(0.2), 10, 1, 10))
	btn.add_theme_color_override("font_color", Color(0.04, 0.06, 0.09))
	btn.add_theme_color_override("font_hover_color", Color(0.02, 0.04, 0.07))
	btn.add_theme_color_override("font_pressed_color", Color(0.02, 0.04, 0.07))
