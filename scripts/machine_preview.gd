extends SubViewportContainer
## 暂停时也可以转动预览。预览没有碰撞体，独立的灯光和相机不影响昼夜或世界。
const Plan := preload("res://scripts/machine_plan.gd")
const Parts := preload("res://scripts/machine_parts.gd")
var view: SubViewport
var camera: Camera3D
var model: Node3D
var azimuth := 0.67
var span := 3.0


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	view = SubViewport.new()
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.msaa_3d = Viewport.MSAA_2X
	add_child(view)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("28474e")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("deefff")
	env.ambient_light_energy = 0.60
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.environment = env
	view.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -36, 0)
	sun.light_color = Color("fff0ca")
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	view.add_child(sun)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-25, 160, 0)
	rim.light_color = Color("d0f5ff")
	rim.light_energy = 0.95
	view.add_child(rim)
	# 工作垫的格距与实际装配网格相同，旋转时有尺度参考。
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = """
shader_type spatial;
varying vec2 at;
void vertex(){ at = VERTEX.xz; }
void fragment(){
	vec2 coord = at / 0.9 + 0.5;
	vec2 line = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), vec2(0.001));
	float ink = 1.0 - smoothstep(0.0, 1.15, min(line.x,line.y));
	ALBEDO = mix(vec3(0.024,0.085,0.088), vec3(0.060,0.18,0.17), ink)
		* (1.0 - 0.5 * smoothstep(1.0, 6.0, length(at)));
	ROUGHNESS = 1.0;
}
"""
	var pad := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40, 40)
	pad.mesh = plane
	pad.material_override = mat
	pad.position.y = -0.62
	view.add_child(pad)
	resized.connect(_orbit)


func refresh(cells: Array) -> void:
	if model != null:
		view.remove_child(model)
		model.queue_free()
	model = Node3D.new()
	view.add_child(model)
	var offsets := Plan.offsets(cells)
	var radius := 0.0
	for i in offsets:
		var part := Parts.make(cells[i])
		part.position = offsets[i]
		if Plan.kind(cells[i]) == "wheel": part.position.y = Parts.AXLE_Y
		model.add_child(part)
		radius = maxf(radius, part.position.length())
	Parts.axles(model, offsets, cells)
	span = maxf(2.55, 1.55 + 1.65 * radius)
	_orbit()


func _orbit() -> void:
	if camera == null: return
	camera.size = span * maxf(1.0, size.y / maxf(1.0, size.x))
	camera.position = Vector3(sin(azimuth) * 6, 4.4, cos(azimuth) * 6)
	camera.look_at(Vector3.ZERO)
	# 静止时不重复绘制第二个 3D 世界，只有装配、拖动和改变窗口大小才更新。
	view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _gui_input(event: InputEvent) -> void:
	# 触屏的主手指已经模拟鼠标，不能再对 ScreenDrag 重复转一遍。
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		azimuth -= event.relative.x * TAU / maxf(size.x, 1.0)
		_orbit()
