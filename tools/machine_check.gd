extends Node
## 仅在独立名称的验证项目中运行，会写入槽位 2。要求 --fixed-fps 60。
const Plan := preload("res://scripts/machine_plan.gd")
var world: Node3D
var rig: Node3D
var w: CanvasLayer
var checks := 0
var fails := 0
var footsteps := 0


func _ok(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		fails += 1
		print("FAIL ", message)


func _wait(n: int) -> void:
	for i in n: await get_tree().physics_frame
	await get_tree().process_frame


func _key(key: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = down
		get_viewport().push_input(event, true)


func _click(button: Button) -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = button.get_global_rect().get_center()
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		get_viewport().push_input(event, true)


func _layout(size: Vector2i) -> void:
	get_window().size = size
	get_viewport().size = size
	for i in 5: await get_tree().process_frame
	var rects := []
	for control in w.panel.get_children():
		if control.is_queued_for_deletion(): continue
		var bounds: Rect2 = control.get_global_rect()
		_ok(w.panel.get_global_rect().grow(1).encloses(bounds), "控件越出工坊 %s %s" % [size, bounds])
		for other in rects: _ok(not bounds.intersects(other), "控件重叠 %s %s / %s" % [size, bounds, other])
		rects.append(bounds)
		if control is Label or control is Button:
			var f: Font = control.get_theme_font("font")
			var fs: int = control.get_theme_font_size("font_size")
			var width := f.get_string_size(control.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			_ok(f is SystemFont and f.font_weight == 700, "工坊没有使用粗体")
			_ok(width <= bounds.size.x + 1 and f.get_height(fs) <= bounds.size.y + 1,
				"文字裁切 %s %s %s" % [size, control.text, bounds])
	_ok(Rect2(Vector2.ZERO, size).encloses(w.panel.get_global_rect()), "面板越屏")
	print("WORKSHOP ", size, " cell=", w.cells[0].size, " title=", w.title.get_theme_font_size("font_size"))


func _ready() -> void:
	if ProjectSettings.get_setting("application/config/name") == "Dinkum Town 3D":
		push_error("机械自检需要独立验证副本")
		get_tree().quit(1)
		return
	world = load("res://scripts/main.gd").new()
	world.forced_map_seed = 20260921
	add_child(world)
	rig = world.machine
	w = world.workshop
	await _wait(45)
	var inventory: Dictionary = world.inv.duplicate()
	_key(KEY_B)
	_key(KEY_V)
	_ok(w.visible and get_tree().paused and GameBus.ui_blocking and not world.build_mode, "键盘进入工坊并清理建造预览")
	if not w.visible:
		get_tree().quit(1)
		return
	for size in [Vector2i(1440,810),Vector2i(720,1280),Vector2i(1080,1920),Vector2i(1920,1080),
			Vector2i(1440,2560),Vector2i(810,1440),Vector2i(2560,1440),Vector2i(1280,720)]:
		await _layout(size)
	_click(w.presets[3])
	_ok(rig.draft.count("") == 25 and w.place.disabled, "空图纸不能放置")
	_click(w.cells[12])
	_click(w.tools[2])
	_click(w.cells[7])
	_click(w.cells[7])
	_ok(rig.draft[12] == "deck" and rig.draft[7] == "fan1" and not w.place.disabled, "点击装配并旋转")
	_click(w.tools[4])
	_click(w.cells[12])
	_ok(rig.draft[12] == "", "拆除单件")
	_click(w.presets[0])
	_click(w.place)
	_ok(not w.visible and rig.body != null and rig.wheels.size() == 4, "出生点避开小屋，生成车架和四根轮轴")
	if rig.body == null:
		get_tree().quit(1)
		return
	_ok(not GameBus.ui_blocking and not get_tree().paused, "返回世界并释放输入")
	await _wait(45)
	_key(KEY_X)
	_ok(rig.powered, "快捷键启动")
	var first: RigidBody3D = rig.body
	_key(KEY_V)
	var stopped_at := first.position
	await _layout(Vector2i(720,1280))
	_ok(first.position.is_equal_approx(stopped_at), "工坊暂停期间物理不漂移")
	_click(w.presets[3])
	_click(w.tools[0])
	_click(w.cells[0])
	_click(w.cells[6])
	_ok(w.place.disabled and rig.deploy() != "" and rig.body == first and rig.powered, "断开图纸不替换场上的车")
	_key(KEY_ESCAPE)
	_ok(not w.visible and not get_tree().paused and not GameBus.ui_blocking, "Esc 退出工坊")
	var invalid := Plan.sample(0)
	invalid[0] = "wheel0"
	_ok(Plan.check(invalid) != "", "悬空轮轴")
	invalid = Plan.sample(0)
	for j in [0,1,2]: invalid[j] = "wheel0"
	_ok(Plan.check(invalid).contains("最多"), "轮轴预算")
	rig.recall()
	await _drive()
	await _water()
	_ok(world.inv == inventory and world.coins == 0, "试验零件不能改变背包和金币")
	_ok(world.physics_props.size() == 5, "普通可推道具与装置分离")
	print("==== MACHINE CHECK DONE checks=%d fails=%d ====" % [checks, fails])
	get_tree().quit(1 if fails > 0 else 0)


func _drive() -> void:
	var gy: float = world.terrain.height_at(-27, 13)
	world.player.restore_motion(Vector3(-27, gy + 0.07, 13))
	await _wait(25)
	rig.draft = Plan.sample(0)
	_ok(rig.deploy() == "", "平地装车")
	await _wait(90)
	var start: Vector3 = rig.body.position
	_ok(absf(start.y - gy - 0.53) < 0.03, "轮胎在地面上接触")
	rig.toggle()
	await _wait(240)
	var distance: float = start.z - rig.body.position.z
	var speed: Vector3 = rig.body.linear_velocity
	print("CART 4s distance=%.3f m speed=%.3f m/s" % [distance, speed.length()])
	_ok(distance > 10 and absf(start.x - rig.body.position.x) < 0.25, "四轮车朝前行驶")
	for wheel in rig.wheels:
		_ok(wheel.body.angular_velocity.x < -5, "四根轮轴实际转动")
		_ok(wheel.body.position.distance_to(rig.body.transform * wheel.local.origin) < 0.04, "轮轴仍在连接点")
	# 本次只改草稿，不替换场上的车，检查两者保存后不会串在一起。
	rig.draft = Plan.sample(1)
	var saved: Vector3 = rig.body.position
	_ok(world.save_sys.save(2), "运动中写盘")
	rig.recall()
	_ok(world.save_sys.load(2), "从槽位 2 读取")
	_ok(rig.draft == Plan.sample(1) and rig.installed == Plan.sample(0) and rig.powered, "恢复草稿、装置与开关")
	_ok(rig.body.position.distance_to(saved) < 0.02 and rig.body.linear_velocity.distance_to(speed) < 0.05, "恢复位置和速度")
	await _wait(30)
	_ok(saved.z - rig.body.position.z > 1.35 and absf(saved.y - rig.body.position.y) < 0.04, "读档后继续前行且无弹跳")
	# 在车前插入一面实体墙，不能依靠更新坐标穿墙前进。
	var wall := StaticBody3D.new()
	var hit := CollisionShape3D.new()
	hit.shape = BoxShape3D.new()
	hit.shape.size = Vector3(8, 4, 0.4)
	wall.add_child(hit)
	wall.position = rig.body.position + Vector3(0, 1, -3)
	world.add_child(wall)
	await _wait(80)
	_ok(rig.body.position.z > wall.position.z + 1.2 and absf(rig.body.linear_velocity.z) < 0.3, "实体墙阻挡整车")
	wall.queue_free()
	_key(KEY_X)
	_ok(not rig.powered, "停机")
	# 模拟整车在坡顶绕轮轴俯仰。轮毂相位和自转应相对于车架保存，
	# 读档时不能再把车架角速度加到已经包含它的世界角速度上。
	var sample: RigidBody3D = rig.wheels[0].body
	var axle: Vector3 = rig.body.basis * rig.wheels[0].local.basis.x
	rig.body.angular_velocity = axle * 1.25
	sample.angular_velocity = axle * -3.0
	sample.basis = rig.body.basis * rig.wheels[0].local.basis * Basis(Vector3.RIGHT, 0.83)
	var mark := sample.basis.y
	rig.restore(JSON.parse_string(JSON.stringify(rig.serialize())))
	var recovered: RigidBody3D = rig.wheels[0].body
	print("SPIN recovered=", recovered.angular_velocity.dot(axle), " phase_error=", mark.angle_to(recovered.basis.y))
	_ok(absf(recovered.angular_velocity.dot(axle) + 3.0) < 0.001, "读档不重复叠加车架角速度")
	_ok(mark.angle_to(recovered.basis.y) < 0.001, "轮毂标记朝向连续")
	var legacy: Dictionary = world.serialize()
	legacy.erase("machine")
	world.deserialize(legacy)
	_ok(rig.body == null and rig.get_child_count() == 0 and rig.draft == Plan.sample(0), "旧槽位无装置，不能留下孤儿刚体和关节")


func _water() -> void:
	var dock: Vector3 = world.get_node("Dock").position
	world.player.restore_motion(dock + Vector3(0, 1.06, -12.7))
	world.player.yaw = 0
	await _wait(40)
	for sample in [1, 2]:
		rig.draft = Plan.sample(sample)
		_ok(rig.deploy() == "", "从码头放入湖中")
		await _wait(90)
		var start: Vector3 = rig.body.position
		_ok(world.terrain.water_depth_at(start.x, start.z) > 2, "深水实测，不可靠湖底托住")
		world._on_touch_action("workshop")
		_click(w.power)
		_ok(rig.powered and not w.visible, "工坊启动并关窗")
		await _wait(240)
		var pos: Vector3 = rig.body.position
		var y: float = pos.y - world.terrain.water_level()
		print("RAFT ", sample, " 4s delta=", pos - start, " yaw=", rad_to_deg(rig.body.rotation.y), " height=", y)
		_ok(y > 0.05 and y < 0.5 and rig.body.basis.y.y > 0.98, "有动力时仍稳定漂浮")
		if sample == 1:
			_ok(start.z - pos.z > 2.5 and absf(pos.x - start.x) < 0.2, "船尾居中单风扇前进")
		else:
			_ok(absf(rig.body.rotation.y) > 2.5 and pos.distance_to(start) < 0.3, "反向偏心风扇构成力偶")
	# 把回旋筏改成同向双风扇，动力必须由零件的位置、方向决定。
	rig.draft[13] = "fan0"
	_ok(rig.deploy() == "" and rig.get_child_count() == 1, "改装同向双风扇并替换旧装置")
	await _wait(90)
	var before: Vector3 = rig.body.position
	rig.toggle()
	await _wait(240)
	print("PARALLEL 4s delta=", rig.body.position - before)
	_ok(before.z - rig.body.position.z > 4.5 and absf(rig.body.rotation.y) < 0.1, "自定义同向双风扇改为加速前进")
	await _board(dock)
	world.player.restore_motion(dock + Vector3(-8, -1, -12))
	await _wait(50)
	var last = rig.body
	_ok(world.player.swimming and rig.deploy() != "" and rig.body == last, "下水后禁止放置且原装置保留")
	world._on_touch_action("workshop")
	_click(w.tools[2])
	_click(w.cells[13])
	var final_draft: Array = rig.draft.duplicate()
	_click(w.pack)
	_ok(rig.body == null and rig.draft == final_draft and rig.draft[13] == "fan0" and not rig.powered, "收回保留图纸")
	world._back_requested()
	_ok(not get_tree().paused and not w.visible, "手机返回退出工坊")


func _board(dock: Vector3) -> void:
	rig.draft = Plan.sample(1)
	_ok(rig.deploy() == "", "停靠码头边")
	await _wait(90)
	var player: CharacterBody3D = world.player
	# 从码头边沿起跳。不能把人直接摆到船上，否则检测不出人在空中突然变成游泳。
	player.restore_motion(dock + Vector3(0, 1.06, -13.6))
	await _wait(30)
	GameBus.touch_run = true
	GameBus.touch_move = Vector2(0, -1)
	GameBus.touch_jump_edge = true
	await _wait(20)
	_ok(not player.swimming and player.position.y > world.terrain.water_level() + 2, "起跳后没有隔空游泳")
	await _wait(23)
	GameBus.touch_run = false
	GameBus.touch_move = Vector2.ZERO
	await _wait(48)
	var at: Vector3 = player.position - rig.body.position
	_ok(player.is_on_floor() and not player.swimming and at.length() < 0.55, "从码头实际跑跳落在甲板上")
	GameBus.player_step.connect(func(_speed, _pos): footsteps += 1)
	rig.toggle()
	await _wait(240)
	var drift := at.distance_to(player.position - rig.body.position)
	print("RIDER 4s drift=%.3f m" % drift)
	_ok(player.is_on_floor() and not player.swimming and drift < 0.10, "移动甲板带着角色前进")
	_ok(player.rig.current == player.rig.idle_name and footsteps == 0, "随船移动不触发走路动画或脚步声")
	player.restore_motion(dock + Vector3(0, 1.06, -12.7))
	await _wait(30)
	_ok(rig.deploy() == "", "重新放置一条空船")
	await _wait(100)
	var empty_y: float = rig.body.position.y
	var cargo: RigidBody3D = world._spawn_prop("crate", rig.body.position + Vector3.UP)
	await _wait(120)
	var start: Vector3 = rig.body.position
	rig.toggle()
	await _wait(240)
	var travel: float = start.z - rig.body.position.z
	print("CARGO 4s distance=%.3f m draft_delta=%.3f m" % [travel, empty_y - start.y])
	_ok(travel > 1.8 and travel < 3.1 and empty_y - start.y > 0.07, "真实木箱增加吃水，载货改变航程")
	_ok((cargo.position - rig.body.position).length() < 0.7, "未绑定的箱子随船运动")
	world.physics_props.erase(cargo)
	cargo.queue_free()
