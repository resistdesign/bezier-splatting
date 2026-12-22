extends RefCounted

static func make() -> Theme:
	var theme := Theme.new()
	theme.default_font_size = 14
	theme.set_color("font_color","Label",Color("#dae1ea"))
	theme.set_color("font_color","Button",Color("#dce2eb"))
	theme.set_color("font_hover_color","Button",Color.WHITE)
	theme.set_color("font_pressed_color","Button",Color.WHITE)
	theme.set_stylebox("normal","Button",_box(Color("#303a47"),Color("#465363"),7,5))
	theme.set_stylebox("hover","Button",_box(Color("#405064"),Color("#6e879f"),7,5))
	theme.set_stylebox("pressed","Button",_box(Color("#315f70"),Color("#76c5ca"),7,5))
	theme.set_stylebox("focus","Button",_box(Color.TRANSPARENT,Color("#e5bc83"),7,5))
	theme.set_stylebox("disabled","Button",_box(Color("#242c36"),Color("#35414e"),7,5))
	theme.set_stylebox("panel","PanelContainer",_box(Color("#212a35"),Color("#3c4857"),10,8))
	theme.set_type_variation("Heading","Label")
	theme.set_font_size("font_size","Heading",17)
	theme.set_color("font_color","Heading",Color("#f3f6fa"))
	theme.set_type_variation("Muted","Label")
	theme.set_color("font_color","Muted",Color("#9eafc1"))
	theme.set_type_variation("Accent","Label")
	theme.set_color("font_color","Accent",Color("#8bd3d3"))
	theme.set_constant("separation","VBoxContainer",7)
	theme.set_constant("separation","HBoxContainer",6)
	theme.set_constant("h_separation","HFlowContainer",5)
	theme.set_constant("v_separation","HFlowContainer",4)
	return theme

static func _box(fill: Color, edge: Color, x: float, y: float) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill
	box.border_color = edge
	box.set_border_width_all(1)
	box.content_margin_left = x
	box.content_margin_right = x
	box.content_margin_top = y
	box.content_margin_bottom = y
	return box
