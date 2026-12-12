extends RefCounted
## 工作台和实物共用工件。使用原始网格，避免道具工厂的整件外观替换盖住木纹和轮毂。
const Plan := preload("res://scripts/machine_plan.gd")
const M := preload("res://scripts/materials.gd")
const P := preload("res://scripts/props.gd")
const RADIUS := 0.41
const AXLE_Y := -0.12
const FAN_Y := 0.59
const PLANK := Color("bb8050")
const DARK := Color("293938")
const BRASS := Color("e4a241")
const PAINT := Color("287678")
const RUBBER := Color("24272b")


static func _piece(parent: Node3D, mesh: Mesh, material: Material, pos: Vector3, rot := Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)


static func _box(parent: Node3D, size: Vector3, mat: Material, at: Vector3, rot := Vector3.ZERO) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_piece(parent, mesh, M.for_box(mat, size), at, rot)


static func _cylinder(parent: Node3D, radius: float, depth: float, mat: Material, at: Vector3, rot: Vector3) -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 24
	mesh.rings = 1
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = depth
	_piece(parent, mesh, mat, at, rot)


static func _ring(parent: Node3D, inner: float, outer: float, mat: Material, at: Vector3, rot: Vector3) -> void:
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner
	mesh.outer_radius = outer
	mesh.rings = 28
	mesh.ring_segments = 10
	_piece(parent, mesh, mat, at, rot)


static func make(code: String) -> Node3D:
	var root := Node3D.new()
	root.rotation.y = Plan.angle(code)
	var metal := P.mat(DARK, 0.40, 0.54)
	var brass := P.mat(BRASS, 0.36, 0.54)
	var paint := M.surface("iron", PAINT, 0.55, 0.12)
	var across := Vector3(0, 0, PI * 0.5)
	var along := Vector3(PI * 0.5, 0, 0)
	match Plan.kind(code):
		"wheel":
			# 偏心轮标能看出物理轮是否空转，不能只凭车身平移判断电机生效。
			_cylinder(root, RADIUS, 0.32, P.mat(RUBBER, 0.88), Vector3.ZERO, across)
			_cylinder(root, 0.29, 0.34, metal, Vector3.ZERO, across)
			_cylinder(root, 0.225, 0.36, brass, Vector3.ZERO, across)
			_cylinder(root, 0.118, 0.38, paint, Vector3.ZERO, across)
			_cylinder(root, 0.057, 0.42, metal, Vector3.ZERO, across)
			for s in [-1, 1]:
				_ring(root, 0.31, 0.40, P.mat(Color("33363a")), Vector3(s * 0.135, 0, 0), across)
				_box(root, Vector3(0.018, 0.09, 0.042), metal, Vector3(s * 0.18, 0.165, 0))
			return root
		"float":
			_cylinder(root, 0.32, 0.86, paint, Vector3(0, -0.27, 0), along)
			for s in [-1, 1]:
				_cylinder(root, 0.335, 0.078, metal, Vector3(0, -0.27, s * 0.28), along)
				_cylinder(root, 0.25, 0.018, brass, Vector3(0, -0.27, s * 0.429), along)
				_cylinder(root, 0.212, 0.020, paint, Vector3(0, -0.27, s * 0.43), along)
		"fan":
			var center := Vector3(0, FAN_Y, 0)
			_box(root, Vector3(0.50, 0.14, 0.34), paint, Vector3(0, 0.18, 0))
			for s in [-1, 1]:
				_ring(root, 0.37, 0.428, metal, center + Vector3(0, 0, 0.092 * s), along)
				_box(root, Vector3(0.06, 0.53, 0.08), brass, Vector3(0.39 * s, 0.365, 0))
				# 甲板上的黄箭头和图纸同向，标出对船身施力的方向。
				_box(root, Vector3(0.055, 0.018, 0.22), brass, Vector3(0.068 * s, 0.125, -0.33),
					Vector3(0, s * 0.75, 0))
			var rotor := Node3D.new()
			root.add_child(rotor)
			rotor.name = "Rotor"
			rotor.position = center
			_cylinder(rotor, 0.11, 0.26, brass, Vector3.ZERO, along)
			for j in 6:
				var a := TAU * j / 6.0
				_box(rotor, Vector3(0.115, 0.265, 0.033), paint,
					Vector3(-sin(a), cos(a), 0) * 0.22, Vector3(0, 0.45, a))
	# 深色横梁连续到相邻单元，缝隙只留在上层木板之间。
	_box(root, Vector3(Plan.STEP, 0.12, Plan.STEP), metal, Vector3(0, -0.048, 0))
	for i in 3:
		_box(root, Vector3(0.286, 0.10, 0.878), M.surface("wood", PLANK.lightened(0.045 * i), 0.71),
			Vector3(0.296 * (i - 1), 0.062, 0))
	for s in [-1, 1]:
		_box(root, Vector3(0.056, 0.028, 0.87), brass if code == "float" else metal, Vector3(s * 0.354, 0.112, 0))
	return root


static func axles(root: Node3D, offsets: Dictionary, cells: Array) -> void:
	# 轴梁固定在车身，不能跟着轮子转动。只向确实有固定件的一侧伸出。
	for i in offsets:
		if Plan.kind(cells[i]) != "wheel": continue
		var basis := Basis(Vector3.UP, Plan.angle(cells[i]))
		for sign_x in [-1, 1]:
			var step: Vector3 = basis.x * sign_x
			var neighbor := Plan.grid(i) + Vector2i(roundi(step.x), roundi(step.z))
			var j := neighbor.y * Plan.SIDE + neighbor.x
			if not offsets.has(j) or Plan.grid(j) != neighbor or Plan.kind(cells[j]) == "wheel": continue
			var at: Vector3 = offsets[i] + step * 0.37 + Vector3.UP * AXLE_Y
			_cylinder(root, 0.088, 0.52, P.mat(DARK, 0.4, 0.54), at, Vector3(0, 0, PI * 0.5) if absf(step.x) > 0.5 else Vector3(PI * 0.5, 0, 0))
