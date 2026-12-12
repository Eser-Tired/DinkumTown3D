extends Node3D
## 每个世界只有一套可回收的试验件，不进背包、不卖给商人。单独管理可避免砍树
## 回收旧木段时，把玩家的轮子或整辆车从物理道具队列中挤掉。
const Plan := preload("res://scripts/machine_plan.gd")
const Parts := preload("res://scripts/machine_parts.gd")
const Vec := preload("res://scripts/physics_prop.gd")
const DISTANCE := 4.5 # 与常规建造的初始观察距离一致，最大图纸也不会盖住玩家。
const WHEEL_RATE := 8.0 # 半径 0.41 米，空载目标速度约为 3.3 米/秒，玩家跑步能追上。
const FAN_FORCE := 32.0 # 单风扇让约 25 kg 的筏子在静水中也有明显的起步加速度。
const FLOAT_KG := 11.0 # 模拟排水量。两个半浸的浮筒可承载约 11 kg。
var world: Node3D
var draft := Plan.sample(0)
var installed: Array = []
var body: RigidBody3D
var wheels: Array = []
var fans: Array = []
var floats: Array = []
var powered := false


func _clear() -> void:
	# 先解除轴，再移走刚体，使同帧重新放置和读档不会撞到待删除的上一台。
	for part in get_children():
		if part is HingeJoint3D:
			remove_child(part)
			part.queue_free()
	for part in get_children():
		remove_child(part)
		part.queue_free()
	body = null
	installed.clear()
	wheels.clear()
	fans.clear()
	floats.clear()
	powered = false


func recall() -> void:
	_clear()
	world.hud.toast("已收回装置，图纸保留")


func toggle() -> void:
	if body == null:
		world.hud.toast("先在机械工坊放置一台装置")
		return
	if wheels.is_empty() and fans.is_empty():
		world.hud.toast("这台装置没有风扇或驱动轮")
		return
	_power(not powered)
	world.hud.toast("动力已启动" if powered else "动力已关闭，装置会惯性滑行")


func _power(on: bool) -> void:
	powered = on
	body.sleeping = false
	for unit in wheels:
		unit.joint.set_flag(HingeJoint3D.FLAG_ENABLE_MOTOR, on)
		unit.body.sleeping = false


func _placement() -> Variant:
	# 出生点正对实体房屋，不能只试一个点。先沿视线，再在两边寻找可用空地。
	var player: CharacterBody3D = world.player
	var heading: Vector3 = player.aim_dir()
	var offsets := Plan.offsets(draft)
	var query := PhysicsShapeQueryParameters3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(Plan.STEP, 1.7, Plan.STEP)
	query.shape = shape
	query.collision_mask = 1 | 2 | 4 | 8 | 32
	var ignore: Array[RID] = []
	if body != null: ignore.append(body.get_rid())
	for unit in wheels: ignore.append(unit.body.get_rid())
	query.exclude = ignore
	var space := get_world_3d().direct_space_state
	for deg in [0, 35, -35, 70, -70, 90, -90]:
		var direction := heading.rotated(Vector3.UP, deg_to_rad(deg))
		var basis := Basis.looking_at(direction)
		var origin: Vector3 = player.global_position + direction * DISTANCE
		var high := -INF
		var low := INF
		for point in offsets.values():
			# 船从水面放下。取每格中心和四角，防止只测中心时角落插入斜岸。
			for shift in [Vector3.ZERO, Vector3(1,0,1), Vector3(-1,0,1), Vector3(1,0,-1), Vector3(-1,0,-1)]:
				var p: Vector3 = origin + basis * (point + shift * Plan.STEP * 0.5)
				var h := maxf(world.terrain.height_at(p.x, p.z), world.terrain.water_level())
				high = maxf(high, h)
				low = minf(low, h)
		# 高低差超过一个轮径时换位置，避免生成瞬间沿峭壁翻滚。
		if high - low > Parts.RADIUS * 2: continue
		var blocked := false
		origin.y = high + 0.67 # 浮筒底在框架下 0.605 米，余量给碰撞皮肤和地形插值。
		for point in offsets.values():
			var p: Vector3 = origin + basis * point
			query.transform = Transform3D(basis, p + Vector3.UP * 0.21)
			if not space.intersect_shape(query, 1).is_empty():
				blocked = true
				break
		if not blocked:
			# 空地在侧面时也要朝向开阔处，否则新车一启动就往面前的墙上撞。
			return Transform3D(basis, origin)
	return null


func deploy() -> String:
	var reason := Plan.check(draft)
	if reason != "": return reason
	if world.house_id != "" or world.player.swimming: return "请站在室外空地或码头上放置"
	var pose: Variant = _placement()
	if pose == null: return "附近没有平坦空地，请换个方向或位置"
	# 验证通过后才回收，放置失败必须保留正在运动的旧装置。
	_clear()
	_assemble(draft, pose)
	return ""


func _rigid(label: String, pose: Transform3D, kg: float) -> RigidBody3D:
	var rigid := RigidBody3D.new()
	rigid.name = label
	rigid.transform = pose
	rigid.mass = kg
	rigid.collision_layer = 4
	rigid.collision_mask = 7
	rigid.continuous_cd = true
	var surface := PhysicsMaterial.new()
	surface.friction = 0.92
	rigid.physics_material_override = surface
	add_child(rigid)
	return rigid


func _shape(rigid: RigidBody3D, shape: Shape3D, at: Vector3, rot := Vector3.ZERO) -> void:
	var hit := CollisionShape3D.new()
	hit.shape = shape
	hit.position = at
	hit.rotation = rot
	rigid.add_child(hit)


func _assemble(cells: Array, pose: Transform3D) -> void:
	installed = cells.duplicate()
	var points := Plan.offsets(cells)
	var kg := 0.0
	var moment := Vector3.ZERO
	for i in points:
		var kind := Plan.kind(cells[i])
		if kind == "wheel": continue
		var mass: float = Plan.WEIGHT[kind]
		kg += mass
		var y := 0.23 if kind == "fan" else (-0.16 if kind == "float" else 0.0)
		moment += (points[i] + Vector3.UP * y) * mass
	body = _rigid("Frame", pose, kg)
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = moment / kg
	body.linear_damp = 0.24
	body.angular_damp = 0.55
	for i in points:
		var code: String = cells[i]
		var kind := Plan.kind(code)
		if kind == "wheel": continue
		var point: Vector3 = points[i]
		var part := Parts.make(code)
		part.position = point
		body.add_child(part)
		var deck := BoxShape3D.new()
		deck.size = Vector3(Plan.STEP, 0.22, Plan.STEP)
		_shape(body, deck, point)
		if kind == "fan":
			var center := point + Vector3.UP * Parts.FAN_Y
			var shield := CylinderShape3D.new()
			shield.radius = 0.43
			shield.height = 0.26
			_shape(body, shield, center, Vector3(PI * 0.5, Plan.angle(code), 0))
			fans.append({"point": center, "dir": -part.basis.z, "rotor": part.get_node("Rotor")})
		elif kind == "float":
			var tank := CylinderShape3D.new()
			tank.radius = 0.33
			tank.height = 0.87
			_shape(body, tank, point + Vector3.DOWN * 0.27, Vector3(PI * 0.5, 0, 0))
			# 四角分摊排水量，在横倾和俯仰时提供回正力矩。
			for x in [-0.22, 0.22]:
				for z in [-0.32, 0.32]:
					floats.append(point + Vector3(x, -0.27, z))
	Parts.axles(body, points, cells)
	for i in points:
		if Plan.kind(cells[i]) == "wheel":
			_wheel(cells[i], points[i] + Vector3.UP * Parts.AXLE_Y)


func _wheel(code: String, point: Vector3) -> void:
	var local := Transform3D(Basis(Vector3.UP, Plan.angle(code)), point)
	var wheel := _rigid("Wheel%d" % wheels.size(), body.transform * local, Plan.WEIGHT.wheel)
	wheel.add_child(Parts.make("wheel0"))
	var tire := CylinderShape3D.new()
	tire.radius = Parts.RADIUS
	tire.height = 0.32
	_shape(wheel, tire, Vector3.ZERO, Vector3(0, 0, PI * 0.5))
	# 铰链本地 Z 轴对齐轮轴 X，关节和两刚体互为兄弟，避免重复继承车架变换。
	var joint := HingeJoint3D.new()
	joint.transform = wheel.transform * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	add_child(joint)
	joint.node_a = joint.get_path_to(body)
	joint.node_b = joint.get_path_to(wheel)
	joint.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, WHEEL_RATE)
	joint.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, 1.2) # 低速起动，避免瞬间把轻车掀翻。
	wheels.append({"body": wheel, "joint": joint, "local": local})


func _physics_process(dt: float) -> void:
	if body == null: return
	var pos := body.global_position
	if absf(pos.x) > world.terrain.HALF - 4 or absf(pos.z) > world.terrain.HALF - 4 or pos.y < world.terrain.water_level() - 30.0:
		recall()
		return
	var basis := body.global_basis
	if powered:
		for fan in fans:
			var dir: Vector3 = basis * fan.dir
			# 按风扇所在点的速度衰减推力，偏置风扇也能持续转向而不会无限加速。
			var offset: Vector3 = basis * fan.point
			var speed := dir.dot(body.linear_velocity + body.angular_velocity.cross(offset - basis * body.center_of_mass))
			body.apply_force(dir * FAN_FORCE * clampf(1.0 - speed / 7.0, 0.0, 1.0), offset)
			fan.rotor.rotate_z(dt * 22.0)
	if floats.is_empty() or pos.y > world.terrain.water_level() + 4.0: return
	var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
	for point in floats:
		var arm: Vector3 = basis * point
		var p := pos + arm
		if world.terrain.water_depth_at(p.x, p.z) <= 0.02: continue
		var wet := clampf((world.terrain.water_level() - p.y + 0.33) / 0.66, 0, 1)
		if wet <= 0: continue
		var velocity := body.linear_velocity + body.angular_velocity.cross(arm - basis * body.center_of_mass)
		# 垂直阻尼抑制出水弹跳；水平阻力仍作用在浸水点，偏载会改变转向。
		var drag := velocity * Vector3(0.85, 3.5, 0.85)
		body.apply_force((Vector3.UP * gravity - drag) * (FLOAT_KG * wet / 4.0), arm)


func serialize() -> Dictionary:
	var data := {"draft": draft.duplicate()}
	if body == null: return data
	# 车架绕轮轴俯仰时，世界角速度里已经包含这一分量，只存相对自转。
	# 取轮毂的 Y 轴在安装面内的方向，可连续表示一整圈，避免读档时标记跳回原点。
	var spin := []
	for unit in wheels:
		var axle: Basis = body.basis * unit.local.basis
		var tire: RigidBody3D = unit.body
		var mark: Vector3 = axle.inverse() * tire.basis.y
		spin.append({"phase": atan2(mark.z, mark.y), "rate": (tire.angular_velocity - body.angular_velocity).dot(axle.x)})
	data["active"] = {"cells": installed.duplicate(), "power": powered,
		"pos": Vec._vec(body.position), "rot": Vec._vec(body.rotation),
		"linear": Vec._vec(body.linear_velocity), "angular": Vec._vec(body.angular_velocity),
		"spin": spin}
	return data


func restore(raw: Variant) -> void:
	_clear()
	draft = Plan.sample(0)
	if not raw is Dictionary: return
	var saved: Variant = raw.get("draft")
	# 未完成的图纸可以断开，但不能让未知零件或错误长度进入工作台。
	if saved is Array and saved.size() == Plan.COUNT and saved.all(func(code): return code is String and code in Plan.CODES):
		draft = saved.duplicate()
	var active: Variant = raw.get("active")
	if not active is Dictionary or Plan.check(active.get("cells")) != "": return
	var pose := Transform3D(Basis.from_euler(Vec._read_vec(active.get("rot"))), Vec._read_vec(active.get("pos")))
	_assemble(active.cells, pose)
	body.linear_velocity = Vec._read_vec(active.get("linear"))
	body.angular_velocity = Vec._read_vec(active.get("angular"))
	# 轮心由刚性安装点还原，不能把车上一帧的约束误差带回关节，造成读档爆跳。
	var spins: Variant = active.get("spin")
	for i in wheels.size():
		var wheel: RigidBody3D = wheels[i].body
		var arm := wheel.position - (pose * body.center_of_mass)
		wheel.linear_velocity = body.linear_velocity + body.angular_velocity.cross(arm)
		wheel.angular_velocity = body.angular_velocity
		if spins is Array and i < spins.size() and spins[i] is Dictionary:
			wheel.basis *= Basis(Vector3.RIGHT, float(spins[i].get("phase", 0.0)))
			wheel.angular_velocity += wheel.basis.x * float(spins[i].get("rate", 0.0))
	_power(bool(active.get("power", false)))
