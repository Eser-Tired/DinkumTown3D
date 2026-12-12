extends CanvasLayer
## 装配期间冻结世界，草稿与场上的实物分开。只有成功放置才替换正在运动的装置。
const Plan := preload("res://scripts/machine_plan.gd")
const Stage := preload("res://scripts/machine_preview.gd")
const U := preload("res://scripts/ui_layout.gd")
const INK := Color("12272e")
const GOLD := Color("ffc778")
const TEXT := Color("f2f4e9")
const MUTED := Color("a5c6c4")
const TILE := Color("203d43")
const PART_COLORS := [Color("ae7343"), Color("288782"), Color("3269a1"), Color("475567"), Color("9c5741")]
var machine: Node3D
var stage: SubViewportContainer
var panel: Panel
var tools: Array[Button] = []
var cells: Array[Button] = []
var presets: Array[Button] = []
var title: Label
var caption: Label
var heading: Label
var materials: Label
var stats: Label
var hint: Label
var status: Label
var back: Button
var place: Button
var pack: Button
var power: Button
var selected := 0
var scale_ui := 1.0


func _ready() -> void:
	layer = 38
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	var shade := ColorRect.new()
	shade.color = Color(0.015, 0.033, 0.04, 0.82)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	panel = Panel.new()
	panel.add_theme_stylebox_override("panel", _style(INK, Color("406368"), 18))
	add_child(panel)
	title = _label("机械工坊", GOLD)
	caption = _label("零件可反复使用   /   同时放置一台   /   不消耗背包物资", MUTED)
	back = _button("返回", close)
	heading = _label("拼装图纸    ↑  前方", TEXT)
	materials = _label("零件", MUTED)
	stats = _label("", MUTED)
	hint = _label("", GOLD)
	status = _label("", MUTED)
	for i in Plan.COUNT:
		var cell := _button("", _edit.bind(i))
		cell.draw.connect(_draw_cell.bind(i))
		cell.gui_input.connect(_cell_input.bind(i))
		cells.append(cell)
	for i in Plan.PARTS.size():
		var tool := _button(Plan.NAMES[i], _select.bind(i))
		tools.append(tool)
	for i in 4:
		presets.append(_button(Plan.SAMPLES[i] if i < 3 else "清空", _preset.bind(i)))
	place = _button("放置装置", _place)
	_skin(place, GOLD, INK)
	pack = _button("收回", _recall)
	power = _button("启动", _toggle)
	U.bind(self, _layout)


func _style(color: Color, border: Color, radius := 8) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.border_color = border
	style.set_border_width_all(1)
	style.set_content_margin_all(0)
	return style


func _skin(button: Button, color: Color, ink := TEXT, selected_tool := false) -> void:
	button.add_theme_color_override("font_color", ink)
	button.add_theme_color_override("font_hover_color", ink)
	button.add_theme_color_override("font_pressed_color", ink)
	button.add_theme_color_override("font_disabled_color", Color("80a09f"))
	button.add_theme_stylebox_override("normal", _style(color, GOLD if selected_tool else color.lightened(0.12)))
	button.add_theme_stylebox_override("pressed", _style(color.darkened(0.22), GOLD))
	button.add_theme_stylebox_override("hover", _style(color.lightened(0.12), GOLD))
	button.add_theme_stylebox_override("disabled", _style(Color("1a3339"), Color("2b484e")))


func _button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.pressed.connect(callback)
	_skin(button, TILE)
	panel.add_child(button)
	return button


func _label(text: String, ink: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_color", ink)
	panel.add_child(label)
	return label


func _draw_cell(i: int) -> void:
	if not visible: return
	var cell := cells[i]
	var code: String = machine.draft[i]
	var unit := cell.size.x
	if code.is_empty():
		cell.draw_circle(cell.size * 0.5, unit * 0.032, Color("547175"))
		return
	var kind := Plan.kind(code)
	var rotated := kind in ["wheel", "fan"]
	cell.draw_set_transform(cell.size * 0.5, -Plan.angle(code), Vector2.ONE * unit)
	var ink := Color("f9edcf")
	var edge := Color("14292e")
	if rotated:
		# 朝前箭头标的是驱动力，不是轮轴方向。轮子和风扇共用同一读法。
		cell.draw_colored_polygon(PackedVector2Array([Vector2(0,-0.42), Vector2(0.14,-0.25), Vector2(-0.14,-0.25)]), GOLD)
	match kind:
		"deck":
			for x in [-0.24, 0.0, 0.24]:
				cell.draw_rect(Rect2(x-0.104,-0.3,0.208,0.6), ink)
				for y in [-0.22, 0.22]: cell.draw_circle(Vector2(x,y), 0.022, edge)
		"float":
			cell.draw_rect(Rect2(-0.2,-0.2,0.4,0.4), ink)
			for y in [-0.2, 0.2]:
				cell.draw_circle(Vector2(0,y), 0.2, ink)
				cell.draw_line(Vector2(-0.21,y), Vector2(0.21,y), edge, 0.055)
		"wheel":
			cell.draw_rect(Rect2(-0.33,0.053,0.66,0.09), ink)
			cell.draw_rect(Rect2(-0.17,-0.17,0.34,0.55), edge)
			for j in 4:
				var y := -0.11 + float(j) * 0.13
				cell.draw_line(Vector2(-0.12,y), Vector2(0.12,y+0.05), ink, 0.05)
		"fan":
			var c := Vector2(0,0.09)
			cell.draw_arc(c, 0.27, 0, TAU, 32, ink, 0.03, true)
			for j in 5:
				var ray := Vector2.UP.rotated(j * TAU / 5.0)
				cell.draw_line(c + ray * 0.025, c + ray.rotated(0.35) * 0.21, ink, 0.08, true)
			cell.draw_circle(c, 0.065, GOLD)
	cell.draw_set_transform(Vector2.ZERO)


func _cell_input(event: InputEvent, i: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		machine.draft[i] = ""
		_refresh()


func _select(i: int) -> void:
	selected = i
	_refresh(false)


func _edit(i: int) -> void:
	var kind: String = Plan.PARTS[selected]
	var old: String = machine.draft[i]
	var code := kind
	if kind in ["fan", "wheel"]:
		var turns := (int(old.right(1)) + 1) % 4 if Plan.kind(old) == kind else 0
		code += str(turns)
	machine.draft[i] = code
	_refresh()


func _preset(i: int) -> void:
	machine.draft = Plan.sample(i)
	_refresh()


func _place() -> void:
	var reason: String = machine.deploy()
	if reason != "":
		hint.text = reason
		hint.add_theme_color_override("font_color", Color("ffac8f"))
		_layout()
		return
	close()
	machine.world.hud.toast("装置已就位 · " + ("点「机械」启动" if GameBus.touch_enabled else "按 X 启动或停机"))


func _recall() -> void:
	machine.recall()
	_refresh(false)


func _toggle() -> void:
	close()
	machine.toggle()


func _refresh(changed := true) -> void:
	if changed:
		for i in presets.size():
			_skin(presets[i], Color("2e6765") if Plan.sample(i) == machine.draft else TILE)
		for i in cells.size():
			var kind := Plan.kind(machine.draft[i])
			_skin(cells[i], TILE if kind == "" else PART_COLORS[Plan.PARTS.find(kind)])
			cells[i].queue_redraw()
		stage.refresh(machine.draft)
	for i in tools.size():
		_skin(tools[i], GOLD if selected == i else TILE, INK if selected == i else TEXT, i == selected)
	var reason := Plan.check(machine.draft)
	var live: bool = machine.body != null
	power.disabled = not live or (machine.wheels.is_empty() and machine.fans.is_empty())
	power.text = "停机" if machine.powered else "启动"
	pack.disabled = not live
	place.disabled = reason != ""
	place.text = "替换并放置" if live else "放置装置"
	status.text = ("场上装置正在运行" if machine.powered else "场上装置已停机") if live else "场上暂无装置"
	stats.text = "%d 件    /    %.1f kg     ·     拖动模型旋转视角" % [Plan.COUNT - machine.draft.count(""), Plan.weight(machine.draft)]
	hint.text = reason if reason != "" else "选零件后点格子安装。重复放置同种轮子或风扇可改变方向。"
	hint.add_theme_color_override("font_color", GOLD if reason == "" else Color("ffac8f"))
	_layout()


func open() -> void:
	if visible or GameBus.ui_blocking or get_tree().paused: return
	machine.world._release_touch()
	GameBus.ui_blocking = true
	get_tree().paused = true
	visible = true
	stage = Stage.new()
	panel.add_child(stage)
	_refresh()


func close() -> void:
	if not visible: return
	visible = false
	panel.remove_child(stage)
	stage.queue_free()
	stage = null
	GameBus.ui_blocking = false
	get_tree().paused = false
	machine.world._release_touch()


func _unhandled_input(event: InputEvent) -> void:
	if not visible: return
	if event.is_action_pressed("ui_cancel") or (event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V):
		get_viewport().set_input_as_handled()
		close()


func _fit(control: Control, rect: Rect2, fs := 0.0) -> void:
	var size := (rect.size * scale_ui).round()
	if fs > 0:
		var font_size := U.fit_text(control.get("text"), fs, U.text_scale(get_viewport().get_visible_rect().size), size, 8)
		control.add_theme_font_size_override("font_size", font_size)
	control.position = (rect.position * scale_ui).round()
	control.size = size


func _layout(refit := false) -> void:
	if not visible or stage == null: return
	var size := get_viewport().get_visible_rect().size
	if size.x < 8 or size.y < 8: return
	var portrait := size.y > size.x
	var footprint := Vector2(700, 1190) if portrait else Vector2(1160, 704)
	scale_ui = minf((size.x - 24) / footprint.x, (size.y - 24) / footprint.y) * 0.96
	panel.size = (footprint * scale_ui).round()
	panel.position = ((size - panel.size) * 0.5).round()
	_fit(title, Rect2(32,16,220,58), 34)
	_fit(back, Rect2(footprint.x-144,20,112,50), 18)
	_fit(caption, Rect2(32,76,635,38) if portrait else Rect2(252,22,730,46), 17)
	var top := 177.0 if portrait else 145.0
	var step := 94.0 if portrait else 80.0
	var tool_x := 32 + 5 * step + 12
	_fit(heading, Rect2(32,top-55,360,44), 20)
	_fit(materials, Rect2(tool_x,top-55,128,44), 18)
	for i in cells.size():
		var p := Plan.grid(i)
		_fit(cells[i], Rect2(32 + step * p.x, top + step * p.y, step - 7, step - 7))
	for i in tools.size():
		_fit(tools[i], Rect2(tool_x, top + i * step, 154 if portrait else 126, step - 7), 20)
	var sx := 32.0 if portrait else 602.0
	var sy := 658.0 if portrait else 90.0
	var width := footprint.x - sx - 32
	for i in presets.size():
		var w := (width + 10) / 4.0
		_fit(presets[i], Rect2(sx+i*w,sy,w-10,55 if portrait else 48), 18)
	_fit(stage, Rect2(sx,sy + (66 if portrait else 63),width,234 if portrait else 330))
	_fit(stats, Rect2(sx,sy + (307 if portrait else 402),width,42), 17)
	var bottom := footprint.y - 90
	_fit(hint, Rect2(32,bottom-60,footprint.x-64,44), 18)
	_fit(status, Rect2(32,bottom,192 if portrait else 440,60), 17)
	var bw := 102.0 if portrait else 166.0
	var px := footprint.x - (240 if portrait else 290)
	_fit(pack, Rect2(px-2*(bw+12),bottom,bw,60), 19)
	_fit(power, Rect2(px-bw-12,bottom,bw,60), 19)
	_fit(place, Rect2(px,bottom,footprint.x-px-32,60), 21)
	# 从大屏切到小屏时，Label 的最小宽高要到主题更新后才缩小。第一次刚换完字号
	# 立刻设尺寸会被上一个分辨率的最小值撑开，等这一批更新结束后按同一套几何收回。
	if not refit: _layout.call_deferred(true)
