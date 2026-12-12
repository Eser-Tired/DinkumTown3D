extends RefCounted
## 存档只记每格零件和方向。前方为局部 -Z，数字按俯视图顺时针转 90 度。
## 固定件共用一个刚体，轮轴才需要独立求解。首版把单台预算限制为 25 格、6 根轴。
const SIDE := 5
const COUNT := SIDE * SIDE
const MAX_WHEELS := 6
const STEP := 0.90  # 一格能放下直径 82 厘米的轮胎，两轮之间仍有 8 厘米余量。
const PARTS := ["deck", "float", "fan", "wheel", ""]
const NAMES := ["木板", "浮筒", "风扇", "驱动轮", "拆除"]
const CODES := ["", "deck", "float", "fan0", "fan1", "fan2", "fan3", "wheel0", "wheel1", "wheel2", "wheel3"]
const SAMPLES := ["四轮车", "风扇船", "回旋筏"]
const WEIGHT := {"deck": 2.0, "float": 2.8, "fan": 3.5, "wheel": 1.6}


static func sample(which: int) -> Array:
	var cells := []
	cells.resize(COUNT)
	cells.fill("")
	match which:
		0:
			for i in [7, 11, 12, 13, 17]: cells[i] = "deck"
			for i in [6, 8, 16, 18]: cells[i] = "wheel0"
		1, 2:
			for i in [6, 8, 16, 18]: cells[i] = "float"
			for i in [7, 11, 12, 13, 17]: cells[i] = "deck"
			if which == 1:
				cells[17] = "fan0"
			else:
				cells[11] = "fan0"
				cells[13] = "fan2"
	return cells


static func kind(code: String) -> String:
	return code.left(-1) if code.begins_with("fan") or code.begins_with("wheel") else code


static func angle(code: String) -> float:
	return -int(code.right(1)) * PI * 0.5 if kind(code) in ["fan", "wheel"] else 0.0


static func grid(i: int) -> Vector2i:
	return Vector2i(i % SIDE, floori(float(i) / SIDE))


static func offsets(cells: Array) -> Dictionary:
	# 只按有零件的范围居中，把整张图移到网格角落不该把装置扔到玩家侧后方。
	var lo := Vector2i(SIDE, SIDE)
	var hi := Vector2i.ZERO
	var points := {}
	for i in cells.size():
		if cells[i] == "": continue
		lo = lo.min(grid(i))
		hi = hi.max(grid(i))
		points[i] = grid(i)
	for i in points:
		var p := (Vector2(points[i]) - Vector2(lo + hi) * 0.5) * STEP
		points[i] = Vector3(p.x, 0, p.y)
	return points


static func check(cells: Variant) -> String:
	if not cells is Array or cells.size() != COUNT: return "图纸尺寸无效"
	var fixed := {}
	var wheels := []
	for i in COUNT:
		var code: Variant = cells[i]
		if not code is String or not code in CODES: return "未知零件"
		if code == "": continue
		if kind(code) == "wheel":
			wheels.append(i)
		else:
			fixed[grid(i)] = true
	if fixed.is_empty(): return "先放一块木板、浮筒或风扇"
	if wheels.size() > MAX_WHEELS: return "一台最多装 %d 个驱动轮" % MAX_WHEELS
	# 不能让轮子成了承重梁，否则玩家看到的是断开的两截车架在隔空传力。
	var todo := [fixed.keys()[0]]
	var seen := {}
	while not todo.is_empty():
		var here: Vector2i = todo.pop_back()
		if seen.has(here): continue
		seen[here] = true
		for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			if fixed.has(here + dir): todo.append(here + dir)
	if seen.size() != fixed.size(): return "请用木板把车架连起来，斜角不算连接"
	for i in wheels:
		var axis := Vector2i.RIGHT if int(cells[i].right(1)) % 2 == 0 else Vector2i.DOWN
		if not fixed.has(grid(i) + axis) and not fixed.has(grid(i) - axis):
			return "轮轴两侧至少一侧要接车架，再点轮子可转向"
	return ""


static func weight(cells: Array) -> float:
	var mass := 0.0
	for code in cells:
		mass += WEIGHT.get(kind(code), 0.0)
	return mass
