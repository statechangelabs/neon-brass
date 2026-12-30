class_name MatchPanels
extends RefCounted
## The panels of a running match in the new look (docs/new-look.md, "Panels"): every unit, building and command has its drawing,
## in its owner's color, on iron. Hud calls these where the first look builds its plain boxes; the words stay text.

const ICONS := TitleArt.DIR + "icon/"
const SIGNS := {"attack_move": "attack", "stop": "stop", "rally": "rally", "hijack": "turn", "jam": "smoke", "sweep": "sight", "mech_weapon": "build", "mech_systems": "repair",
	"valve": "valve", "weapons": "clash", "armor": "armor", "logistics": "brass", "mobility": "speed", "swarm": "people", "overclock": "fire", "fortress": "anchor"}

static func there() -> bool:
	return BrassPlate.there() and ResourceLoader.exists(ICONS + "sign_attack.webp")

## The name of the picture for a command of the card, "" where there is none.
static func of_command(c: Dictionary, side: String) -> String:
	var id := str(c.id)
	var what := str(c.get("arg", ""))
	if id in ["build", "train"]:
		return "%s_%s" % [what, side]
	if id == "research":
		var tech := what.get_slice(":", 1)
		return "drone_suits" if tech == "drone_wing" else "sign_" + str(SIGNS.get(tech, "build"))
	return "sign_" + str(SIGNS[id]) if SIGNS.has(id) else ""

static func picture(name: String, team: Color, px: float, on := true) -> TextureRect:
	if name == "" or not ResourceLoader.exists(ICONS + name + ".webp"):
		return null
	var t := TextureRect.new()
	t.texture = load(ICONS + name + ".webp")
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	t.custom_minimum_size = Vector2(px, px)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.material = _paint(team, on)
	return t

static var _paints := {}
## One material for each color, since the panels are built anew several times a second.
static func _paint(team: Color, on: bool) -> ShaderMaterial:
	var key := "%s%s" % [team.to_html(), on]
	if not _paints.has(key):
		var m := ShaderMaterial.new()
		m.shader = preload("res://ui/foundry/icon.gdshader")
		m.set_shader_parameter("team", team)
		m.set_shader_parameter("on", 1.0 if on else 0.0)
		_paints[key] = m
	return _paints[key]

## A flat recess in the iron, rimmed with brass: buttons and frames of pictures.
static func slot(rim: Color, fill := Color(0.030, 0.036, 0.048, 0.96), width := 1) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = rim
	s.set_border_width_all(width)
	s.set_corner_radius_all(3)
	s.set_content_margin_all(3.0)
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 2
	return s

## The bar along the upper edge: iron, with a rail of brass under it.
static func bar() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.014, 0.018, 0.026, 0.94)
	s.border_color = Color(0.42, 0.31, 0.16)
	s.border_width_bottom = 2
	s.content_margin_left = 10.0
	s.content_margin_right = 8.0
	s.content_margin_top = 5.0
	s.content_margin_bottom = 7.0
	s.shadow_color = Color(0, 0, 0, 0.55)
	s.shadow_size = 7
	return s

## One line of news under it.
static func strip() -> StyleBoxFlat:
	var s := slot(Color(0.30, 0.23, 0.13), Color(0.014, 0.018, 0.026, 0.84))
	s.border_width_left = 3
	s.content_margin_left = 9.0
	s.content_margin_right = 10.0
	return s

## The panel in which one reads what an AI thinks, with its side's color along the left.
static func card(side: Color) -> StyleBoxFlat:
	var s := slot(side.lerp(Color(0.30, 0.23, 0.13), 0.55), Color(0.014, 0.018, 0.026, 0.88))
	s.border_width_left = 4
	s.border_color = side.lerp(Color(0.30, 0.23, 0.13), 0.35)
	s.content_margin_left = 12.0
	s.content_margin_right = 10.0
	s.content_margin_top = 7.0
	s.content_margin_bottom = 7.0
	return s

## The clock on its plate, in the middle of the upper edge.
static func clock(l: Label) -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", BrassPlate.plate())
	p.set_anchors_preset(Control.PRESET_CENTER_TOP)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size = Vector2(150, 52)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", Art.font("font.sign"))
	l.add_theme_font_size_override("font_size", 31)
	l.add_theme_color_override("font_color", Color(1.0, 0.86, 0.60))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p

## The signs of brass and people in a line of text become their drawings, which say the word by themselves. Two sides have to fit
## beside the clock: there the most people a side may ever have is left out.
static func signs(bb: String) -> String:
	var t := bb.replace("[/color] brass", "[/color]")
	if t.count("●") > 1:
		t = RegEx.create_from_string(" ?\\[color=#[0-9a-f]+\\]\\(max \\d+\\)\\[/color\\]").sub(t, "", true)
	return t.replace("◆", "[img=25x25]%ssign_brass.webp[/img]" % ICONS).replace("●", "[img=25x25]%ssign_people.webp[/img]" % ICONS)

static func dress(b: Button) -> void:
	b.add_theme_stylebox_override("normal", slot(Color(0.36, 0.27, 0.15)))
	b.add_theme_stylebox_override("hover", slot(Color(0.98, 0.76, 0.42), Color(0.075, 0.075, 0.080, 0.98)))
	b.add_theme_stylebox_override("pressed", slot(Color(1.0, 0.88, 0.62), Color(0.13, 0.10, 0.06, 0.98), 2))
	b.add_theme_stylebox_override("disabled", slot(Color(0.15, 0.14, 0.14), Color(0.018, 0.021, 0.028, 0.92)))

## Fills a button of the command card: the picture on the left, the name and under it what it costs or why it cannot be had.
static func command(b: Button, c: Dictionary, side: String, team: Color, tall: float) -> void:
	dress(b)
	b.text = ""
	b.clip_contents = true
	b.custom_minimum_size = Vector2(141, tall)
	var on := bool(c.get("enabled", true))
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 4)
	b.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 2)
	var pic := picture(of_command(c, side), team, tall - 4.0, on)
	if pic:
		row.add_child(pic)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", -2)
	row.add_child(v)
	var parts := str(c.label).split("\n")
	var room := b.custom_minimum_size.x - (tall if pic else 0.0) - 12.0
	var called := str(parts[0])
	var why := " ".join(parts.slice(1)).strip_edges()
	var ink := Color(0.93, 0.88, 0.78) if on else Art.TEXT_DIM
	var ink2 := Art.AMBER if on else Color(1.0, 0.50, 0.42)
	if tall > 50.0:
		v.add_child(_fitted(called, 14, room, 2, ink))
		if why != "":
			v.add_child(_fitted(why, 12, room, 1 if on else 2, ink2))
	else:                                       # a low button has room for three small lines: the reason gets two if it needs them, else the name
		var two := _wide(why, 10) > room and _wide(called, 10) <= room
		v.add_child(_fitted(called, 12 if _wide(called, 12) > room and not two else 14, room, 1 if two or _wide(called, 12) <= room else 2, ink))
		if why != "":
			v.add_child(_fitted(why, 11 if two else 12, room, 2 if two else 1, ink2))
	var key := str(c.get("hotkey", ""))
	if key != "" and on:
		var k := UiTheme.label(key, 13, Color(1.0, 0.93, 0.78))       # on the picture's corner, where no name runs into it
		k.mouse_filter = Control.MOUSE_FILTER_IGNORE
		k.add_theme_font_override("font", UiTheme.bold_font())
		k.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.95))
		k.add_theme_constant_override("outline_size", 6)
		b.add_child(k)
		k.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 4)

static func _wide(t: String, size: int) -> float:
	return UiTheme.body_font().get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x

## A name in the room it has: on two lines where they are allowed and it has more than one word, else in smaller letters, and cut
## off only when neither helps (the tooltip has the full text).
static func _fitted(text: String, px: int, room: float, lines: int, color: Color) -> Label:
	var f := UiTheme.body_font()
	var words := text
	if lines > 1 and " " in text and _wide(text, px) > room:
		var best := INF
		for i in text.length():                       # broken where the longer half is shortest
			if text[i] == " ":
				var longer := maxf(_wide(text.left(i), px), _wide(text.substr(i + 1), px))
				if longer < best:
					best = longer
					words = text.left(i) + "\n" + text.substr(i + 1)
	var size := px
	while size > 10 and Array(words.split("\n")).any(func(t: String) -> bool: return _wide(t, size) > room):
		size -= 1
	var l := UiTheme.label(words, size, color)
	l.add_theme_font_override("font", f)            # the font it was measured with
	l.add_theme_constant_override("line_spacing", -4)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.custom_minimum_size.y = f.get_height(size) * (words.count("\n") + 1) - 4.0 * words.count("\n")
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

## The picture of what is selected, large, in a frame of its color.
static func portrait(name: String, team: Color, px: float) -> Control:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", slot(team.lerp(Color(0.36, 0.27, 0.15), 0.45), Color(team.r * 0.05 + 0.014, team.g * 0.05 + 0.017, team.b * 0.05 + 0.022, 0.96), 2))
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var pic := picture(name, team, px)
	if pic == null:
		return null
	p.add_child(pic)
	return p

## Health as a row of brass plates that go out one by one.
class Gauge extends Control:
	var part := 1.0
	func _draw() -> void:
		var n := 26
		var w := size.x / n
		var c := Color(0.93, 0.70, 0.30) if part > 0.5 else (Color(1.0, 0.50, 0.12) if part > 0.25 else Color(1.0, 0.16, 0.10))
		draw_rect(Rect2(Vector2(-3, -3), size + Vector2(5, 6)), Color(0.36, 0.27, 0.15))
		draw_rect(Rect2(Vector2(-2, -2), size + Vector2(3, 4)), Color(0.012, 0.014, 0.020))
		for i in n:
			var k := clampf(part * n - i, 0.0, 1.0)
			var r := Rect2(i * w, 0, w - 2.0, size.y)
			draw_rect(r, Color(0.075, 0.066, 0.055))
			if k > 0.0:
				draw_rect(Rect2(r.position, Vector2(r.size.x * k, r.size.y)), c)
				draw_rect(Rect2(r.position, Vector2(r.size.x * k, r.size.y * 0.35)), c.lightened(0.35))

static func gauge(hp: int, most: int, wide: float) -> Gauge:
	var g := Gauge.new()
	g.part = clampf(float(hp) / maxf(1.0, most), 0.0, 1.0)
	g.custom_minimum_size = Vector2(wide, 13)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g
