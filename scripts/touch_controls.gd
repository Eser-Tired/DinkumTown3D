extends CanvasLayer
class_name TouchControls
const U := preload("res://scripts/ui_layout.gd")
## 移动端触控层 —— 左摇杆（浮动）/ 底部物品栏 / 右侧动作键 / 点击交互
##
## 【布局分区】
##   左半屏  虚拟摇杆 —— **手指落在左半屏任意处，摇杆就在该处生成**，推满自动奔跑。
##           中心一经确定就不再自己移动，直到手指离开屏幕；松手后回到左下静止位。
##   底部    4 格快捷物品栏 + 背包按钮 + 建造按钮
##   右侧    跳跃键 + 使用键（攻击/工具，随当前手持物变化）+ 农事键
##   右半屏  单指拖拽转视角、双指捏合缩放、轻点（位移小于阈值的点按）触发交互
##
## 【为什么改成"按哪出哪"的浮动摇杆】固定圆心要求拇指每次都精确落在同一个圆里，
## 手机上做不到——横屏两手握持时拇指的自然落点在屏幕中间偏下，离左下角很远，
## 于是经常"推了个空"。浮动之后玩家不用找摇杆，把拇指放上去就行。
##
## 【为什么松手就回静止位，而不是留在原地】留在原地会有两个坏处：
## 一是下次落指时摇杆要"跳"一次过去，视觉上像被抢走；二是静止位会漂到按钮区
## 上方（比如紧贴着「建造」键松手），淡淡的一个圆盘压在按钮上很脏。
## 回到固定静止位则永远只有一个"这里可以按下"的提示位置。
##
## 【为什么左半屏按下不再发 touch_tap】左半屏整块就是移动区，落指即推摇杆；
## 轻点交互交给右半屏——本来也是右手大拇指的主战场。
##
## 【为什么把「采集」并入点击】用户要求"人物靠近直接触屏点击采集"。
## 独立按钮会占掉右下最宝贵的大拇指热区，而且采集/攻击在操作语义上是同一件事
## （对最近的可交互目标出手）。所以合并成"点屏幕"一个手势，由 main 侧判断
## 打到的是资源还是动物。
##
## 【为什么不与拖拽转视角冲突】看 _on_touch/_on_drag 的距离阈值判定：
## 按下到抬起位移 < TAP_SLOP 才算"点击"，否则一律当作视角拖拽。
##
## 输出走 GameBus.touch_* 通道，player / main 当作额外输入源消费，
## 所以桌面端（不挂本节点）行为完全不变。
##
## 桌面验证：启动加 --touch-ui，会强制挂载并开启鼠标模拟触摸。

const REF := Vector2(1440.0, 810.0)   # 布局参考分辨率

## 摇杆感应区：只有落在这个横向比例【以左】的按下才算摇杆（0.5 = 左半屏）
const JOY_ZONE := 0.5

## 轻点判定阈值（像素，按 k 缩放）：按下到抬起的位移小于它算点击
const TAP_SLOP := 18.0

var _joy: JoyPad
var _joy_r := 92.0
var _joy_id := -1
var _active := {}              ## index -> Vector2，参与「视角 / 捏合」的手指
var _pinch_prev := 0.0

## 当前这一「摇」的原点 = 落指位置。偏移量始终相对它计算，
## 与摇杆视觉中心解耦——这样即使中心被屏幕边缘裁掉，也不会凭空产生一个方向。
var _joy_origin := Vector2.ZERO

## 轻点检测：记录按下位置
var _tap_id := -1
var _tap_from := Vector2.ZERO

var _btn_rects: Array = []
var _btn_nodes: Array = []      ## 与 _btn_rects 一一对应的按钮引用，隐藏的键要能排除掉
var _hold_btns: Array = []      ## 按住型按钮，release_all 时要复位
## 只在特定模式出现的键：平时隐藏，隐藏时也不能吃掉点击
var _rotate_btn: Button
var _machine_btn: Button
var _dive_btn: Button
var _last_build_mode := false   ## 上一帧的建造模式，用于 diff 出变化再动 UI
var _last_swim := false
var _k := 1.0
var _vs := REF

## HUD 右侧竖列（时钟/季节/武器）的底边，随文字缩放 k_text 变化。
## 【为什么要让 HUD 直接报数】这列的高度 = Σ(面板高) + 间距，而面板高同时受
## 字号（kt）和实测文字宽度影响——在触控层里重算一遍必然对不上，
## 改一次 HUD 就得同步改一次这里，早晚会撞。所以改成 hud 回调告知实际底边，
## 触控层只负责"从它下面开始排"。拿不到时退回一个保守值。
var _hud_col_bottom := 0.0
var _k_text_geo := 1.0

## 快捷物品栏格子状态（由 main 通过 set_hotbar() 同步）
var _hotbar: Array = []
var _hotbar_sel := 0
var _hotbar_btns: Array = []


func _ready() -> void:
	layer = 20
	name = "TouchControls"
	GameBus.touch_enabled = true

	_joy = JoyPad.new()
	_joy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_joy)

	get_viewport().size_changed.connect(_rebuild)
	GameBus.hotbar_changed.connect(_on_hotbar_changed)
	_rebuild()


func _exit_tree() -> void:
	GameBus.touch_enabled = false
	GameBus.touch_move = Vector2.ZERO
	GameBus.touch_look = Vector2.ZERO
	GameBus.touch_zoom = 0.0
	GameBus.touch_run = false


## 由 main 告知 HUD 实际使用的"文字缩放"（可能大于 k），系统小钮据此让位。
## 必须在首次 _rebuild 之前调用，否则第一次布局会按默认值算、瞬间压住 HUD。
func set_text_scale(k_text: float) -> void:
	if is_equal_approx(k_text, _k_text_geo):
		return
	_k_text_geo = k_text
	_rebuild()


## 由 main 在 hud.set_touch_mode() 之后告知右侧竖列的真实底边（像素）。
## 系统小钮从这条线下面 30 像素起排——用实测值而不是常量，HUD 改高度这边自动跟上。
func set_hud_column_bottom(y: float) -> void:
	if is_equal_approx(y, _hud_col_bottom):
		return
	_hud_col_bottom = y
	_rebuild()


# ——————————————— 布局（锚点式） ———————————————
## 规则：尺寸与偏移一律按 k 缩放；位置由「贴哪条边」决定。
## 这样无论宽高比怎么变，元素只会随边缘移动，不会互相漂移。
func _rebuild() -> void:
	_vs = get_viewport().get_visible_rect().size
	if _vs.x < 8.0 or _vs.y < 8.0:
		return
	# 【极扁横屏要放开缩放下限】0.60 这个下限本来是给竖屏设的（按钮不能太小），
	# 但手机横过来只有 ~375 高，系统钮两行 + 旋转/放置 + 使用/跳/潜 全挤在右侧，
	# 按 0.60 算必然互相压住（812x375 上能报 5 处按钮重叠 + 菜单压住 HUD 资源栏）。
	# 高度不足 520 时允许缩到 0.42：按钮小一点，总比重叠到点不着强。
	# 竖屏与平板（高度 ≥ 720）走原来的 0.60，完全不受影响。
	var k_floor := 0.42 if _vs.y < 520.0 else 0.60
	_k = clampf(minf(_vs.x / REF.x, _vs.y / REF.y), k_floor, 2.2)
	_k_text_geo = U.text_scale(_vs)
	var W := _vs.x
	var H := _vs.y
	var k := _k

	_btn_rects.clear()
	_btn_nodes.clear()
	_hotbar_btns.clear()
	_hold_btns.clear()
	for c in get_children():
		if c != _joy:
			c.queue_free()

	# —— 虚拟摇杆：静止位固定左下 ——
	# 【静止位只剩"提示可以按下"这一个作用】摇杆改成浮动定位后不再需要自定义位置：
	# 真正的落点由手指决定，这里恒定贴左下，松手也回到这里。
	_joy_r = 92.0 * k
	_joy.size = Vector2(_joy_r * 2.6, _joy_r * 2.6)
	_move_joy_to(_joy_rest_center())
	_joy.set_center_radius(_joy_r)

	# —— 左侧竖排小钮：菜单 / 背包 / 建造 ——
	# 必须整块避开摇杆命中圆（_joy_r*1.2），否则测试和手感上都会被摇杆吃掉。
	# 摇杆默认中心 y ≈ H - joy_r*1.3 - 40k，命中半径 joy_r*1.2，
	# 所以小钮的底部要落到「摇杆中心 - 摇杆命中半径」以上。
	# 「菜单」放在最上面：它是导航键，和下面的面板类按钮同类但更靠外，
	# 拇指从边缘滑进来第一个碰到它，不会误开背包。
	var sw := 84.0 * k
	var sx := 58.0 * k
	var jc_y := H - _joy_r * 1.3 - 40.0 * k        # 摇杆中心（默认贴边时）
	var col_bottom := jc_y - _joy_r * 1.2 - 14.0 * k
	_btn_at("菜单", "pause", sx, col_bottom - 156.0 * k, sw, 62.0 * k, 18)
	_btn_at("背包", "bag", sx, col_bottom - 78.0 * k, sw, 62.0 * k, 18)
	_btn_at("建造", "build", sx, col_bottom, sw, 62.0 * k, 18)

	# —— 底部快捷物品栏：4 格 + 居中 ——
	var cell := 88.0 * k
	var gap := 8.0 * k
	var total_w := 4.0 * cell + 3.0 * gap
	var hx := (W - total_w) * 0.5
	var hy := H - 106.0 * k
	for i in 4:
		_make_hotbar_cell(i, hx + i * (cell + gap), hy, cell, cell)
	_refresh_hotbar()

	# —— 右上：只剩一个「存」——
	# 【为什么把 读 / 加速 / 静音 全撤掉】三个都是"玩的时候"根本不按的：
	# 读 = 暂停菜单里的「读取存档」；静音 = 设置面板的音量滑块拖到 0；
	# 加速时间挪进暂停菜单。屏幕上每多一个钮，拇指就多记一个位置。
	# 存档不一样——手机版随时可能被电话/切后台打断，必须一键可达，所以单独留下。
	# 【y 为什么不能用常量】HUD 右侧竖列的高度受字号和实测文字宽度双重影响，
	# 在那边算死了这边重算必然对不上。改为读 hud 报来的真实底边，
	# 拿不到时退回 248k（桌面/未挂 HUD 的测试场景）。
	var sys_y1 := maxf(248.0 * k, _hud_col_bottom + 30.0)
	_make_sys_button("存", "save", W - 108.0 * k, sys_y1, 84.0 * k, 52.0 * k)
	# 建造模式专用：旋转。与「存」同一行，不额外占垂直空间。
	_rotate_btn = _btn_at("旋转", "rotate", W - 216.0 * k, sys_y1, 100.0 * k, 52.0 * k, 19)
	# 常规状态同一格打开工坊，建造时仍是原来的旋转，给摇杆与镜头留出空白。
	_machine_btn = _btn_at("机械", "workshop", W - 216.0 * k, sys_y1, 100.0 * k, 52.0 * k, 19)

	# —— 右侧动作区：跳 / 使用 / 农事 ——
	# 「使用」是最大最靠拇指的主键；跳在它上方；农事在它左侧。
	_btn_at("使用", "use", W - 128.0 * k, H - 168.0 * k, 140.0 * k, 140.0 * k, 24)
	_btn_at("跳", "jump", W - 264.0 * k, H - 246.0 * k, 108.0 * k, 108.0 * k, 21)
	_btn_at("农事", "farm", W - 300.0 * k, H - 112.0 * k, 104.0 * k, 104.0 * k, 19)
	# 下潜键：按【住】才往下，所以不能用 pressed（那是抬手才触发的一次性信号）。
	# 放在「跳」正上方——两个都是垂直方向的键，位置一致好形成肌肉记忆。
	# 【为什么默认隐藏】只有水里用得上，陆地上按它没有任何反馈，
	# 常年占着「跳」上方的位置纯属干扰；入水后由 main 同步 player_swimming 显形。
	_dive_btn = _make_hold_button("潜", "dive", W - 264.0 * k, H - 372.0 * k, 108.0 * k, 74.0 * k, 20)
	# 【为什么没有「放置」】main._do_action("use") 在建造模式下本来就是
	# _try_place_at_mouse()，和 "place" 是同一个动作——两个钮纯属重复。
	# 建造态直接按「使用」放置，与采集/攻击同一颗主键，肌肉记忆也统一。

	_sync_mode_buttons()
	GameBus.touch_layout_changed.emit(W, H, k)


## 按当前模式决定「旋转 / 潜」是否出现。
## 【为什么只改 visible 而不是重建布局】游泳状态在岸边会来回抖，重建会把十几个
## 按钮销毁再造一遍；而这两个钮的位置在建布局时已经定好了，切模式只是显隐。
func _sync_mode_buttons() -> void:
	if is_instance_valid(_rotate_btn):
		_rotate_btn.visible = GameBus.build_mode
	if is_instance_valid(_machine_btn):
		_machine_btn.visible = not GameBus.build_mode
	if is_instance_valid(_dive_btn):
		_dive_btn.visible = GameBus.player_swimming


## 中心点 + 尺寸创建按钮（区别于 Godot 的左上角定位）
func _btn_at(text: String, action: String, cx: float, cy: float, w: float, h: float, fs: int) -> Button:
	var b := Button.new()
	b.text = text
	U.bold(b)
	b.add_theme_font_size_override("font_size", U.fit_text(text, fs, _k_text_geo, Vector2(w, h), 12.0 * _k))
	var sz := Vector2(w, h)
	b.focus_mode = Control.FOCUS_NONE
	_style(b, Color(0.10, 0.14, 0.20, 0.52), Color(0.18, 0.27, 0.38, 0.80))
	var act := action
	b.pressed.connect(func(): GameBus.request_touch_action(act))
	add_child(b)
	# 【尺寸必须在 add_child 之后再设】Control.set_size() 会拿"当前缓存的
	# minimum size"把尺寸钳一遍，而字体/样式 override 要等节点进树刷新 theme
	# 才进那个缓存。在进树前设尺寸，就会被默认主题的 (40, 31) 撑大——
	# 大 k 下看不出来，小 k 下所有按 k 算的行距集体失真（812x375 上按钮叠成一片）。
	b.custom_minimum_size = sz
	b.size = sz
	b.position = Vector2(cx - sz.x * 0.5, cy - sz.y * 0.5)
	_btn_rects.append(Rect2(b.position, sz))
	_btn_nodes.append(b)
	return b


## 系统小钮样式（更暗，与动作键区分层级）
func _make_sys_button(text: String, action: String, cx: float, cy: float, w: float, h: float) -> Button:
	var b := _btn_at(text, action, cx, cy, w, h, 17)
	_style(b, Color(0.08, 0.10, 0.14, 0.46), Color(0.14, 0.20, 0.28, 0.72))
	return b


## 「按住」型按钮：按下即生效、松手即结束（下潜用）。
## 【为什么不能复用 _btn_at】那是靠 pressed 信号的一次性动作，
## 而 Button.pressed 是【抬手】时才发的——用按下潜会变成"松手才潜一下"，
## 而且没法持续下潜。这里改用 button_down / button_up 维护一个状态位。
func _make_hold_button(text: String, action: String, cx: float, cy: float,
		w: float, h: float, fs: int) -> Button:
	var b := Button.new()
	b.text = text
	U.bold(b)
	b.add_theme_font_size_override("font_size", U.fit_text(text, fs, _k_text_geo, Vector2(w, h), 12.0 * _k))
	var sz := Vector2(w, h)
	b.focus_mode = Control.FOCUS_NONE
	_style(b, Color(0.12, 0.20, 0.30, 0.54), Color(0.24, 0.44, 0.60, 0.86))
	var act := action
	b.button_down.connect(func(): _set_hold(act, true))
	b.button_up.connect(func(): _set_hold(act, false))
	# 手指按住后滑出按钮范围也会收到 button_up，但为保险再挂一个
	b.mouse_exited.connect(func():
		if not b.button_pressed:
			_set_hold(act, false))
	add_child(b)
	# 与 _btn_at 同理：尺寸必须等进树、theme 缓存刷新之后再设
	b.custom_minimum_size = sz
	b.size = sz
	b.position = Vector2(cx - sz.x * 0.5, cy - sz.y * 0.5)
	_btn_rects.append(Rect2(b.position, sz))
	_btn_nodes.append(b)
	_hold_btns.append(b)
	return b


func _set_hold(action: String, on: bool) -> void:
	if action == "dive":
		GameBus.touch_dive = on


func _style(b: Button, normal: Color, pressed: Color) -> void:
	U.bold(b)
	var n := StyleBoxFlat.new()
	n.bg_color = normal
	n.set_corner_radius_all(int(16 * _k))
	n.border_color = Color(1, 1, 1, 0.22)
	n.set_border_width_all(maxi(1, int(2 * _k)))
	var p := StyleBoxFlat.new()
	p.bg_color = pressed
	p.set_corner_radius_all(int(16 * _k))
	# 【必须显式清掉内边距】StyleBox 默认带着一圈 content margin，按钮的实际高度
	# 会被它撑到 ~31px 的下限，我们设的 52*k 在小 k 下根本落不到实处。
	# 于是所有按 k 算出来的行距全部失真：极扁横屏上系统钮两行、旋转/放置
	# 直接叠在一起（见 tools/touch_layout_check 的 OVERLAP 断言）。
	# 压成 0 之后，"设多大就是多大"，间距按 k 算才自洽。
	for sb in [n, p]:
		sb.content_margin_left = 2.0
		sb.content_margin_right = 2.0
		sb.content_margin_top = 0.0
		sb.content_margin_bottom = 0.0
	b.add_theme_stylebox_override("normal", n)
	b.add_theme_stylebox_override("hover", n)
	b.add_theme_stylebox_override("pressed", p)
	b.add_theme_color_override("font_color", Color(1, 1, 1, 0.96))
	b.add_theme_color_override("font_pressed_color", Color(1, 1, 1, 1.0))


# ——————————————— 快捷物品栏 ———————————————
## main 侧通过 GameBus.sync_hotbar(slots, sel) 同步：
##   slots = [{kind:"weapon"/"empty", id:"axe", name:"斧头", label:"斧"}, ...]
##   sel   = 当前选中格下标
func _on_hotbar_changed(slots: Array, sel: int) -> void:
	_hotbar = slots
	_hotbar_sel = sel
	_refresh_hotbar()


func _make_hotbar_cell(i: int, x: float, y: float, w: float, h: float) -> void:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.size = Vector2(w, h)
	b.position = Vector2(x, y)
	b.add_theme_font_size_override("font_size", U.text_size(16, _k, 10))
	var idx := i
	b.pressed.connect(func(): GameBus.request_touch_action("hot%d" % (idx + 1)))
	add_child(b)
	_hotbar_btns.append(b)
	_btn_rects.append(Rect2(b.position, b.size))
	_btn_nodes.append(b)


func _refresh_hotbar() -> void:
	for i in _hotbar_btns.size():
		var b: Button = _hotbar_btns[i]
		var sel := (i == _hotbar_sel)
		var slot: Dictionary = _hotbar[i] if i < _hotbar.size() else {}

		if slot.is_empty() or str(slot.get("kind", "empty")) == "empty":
			b.text = "%d\n—" % (i + 1)
			_style(b, Color(0.08, 0.10, 0.14, 0.34), Color(0.12, 0.16, 0.22, 0.5))
		else:
			b.text = "%d\n%s" % [i + 1, str(slot.get("label", slot.get("name", "?")))]
			if sel:
				_style(b, Color(0.62, 0.44, 0.16, 0.86), Color(0.78, 0.58, 0.24, 0.95))
			else:
				_style(b, Color(0.10, 0.14, 0.20, 0.58), Color(0.18, 0.27, 0.38, 0.82))
		b.add_theme_font_size_override("font_size", U.fit_text(b.text, 16, _k_text_geo, b.size, 8.0 * _k))


# ——————————————— 输入 ———————————————
func _joy_center() -> Vector2:
	return _joy.position + _joy.size * 0.5


## 摇杆的静止位（左下贴边）。手指按下时中心临时挪到落指处，松手回到这里。
func _joy_rest_center() -> Vector2:
	return Vector2(46.0 * _k + _joy_r * 1.3, _vs.y - _joy_r * 1.3 - 40.0 * _k)


func _in_button(p: Vector2) -> bool:
	for i in _btn_rects.size():
		# 【隐藏的键不能吃掉点击】旋转/潜 在非对应模式下是 visible=false，
		# 但它们的矩形还在数组里。不跳过的话，陆地上点「潜」的位置会既触发不了
		# 下潜、也转不了视角——等于那块屏幕死了。
		var b: Button = _btn_nodes[i]
		if not b.visible:
			continue
		var rr: Rect2 = _btn_rects[i]
		if rr.has_point(p):
			return true
	return false


func _input(event: InputEvent) -> void:
	# 模态 UI（背包）打开时整层停止响应。
	# 【为什么必须显式判断】_input 在 GUI 处理【之前】触发，所以背包的全屏遮罩
	# 挡不住这里——不判断的话，点背包里的武器按钮会同时推摇杆、抬手还发出
	# touch_tap，导致关背包的同一帧又去采集/攻击一次。
	if GameBus.ui_blocking:
		return
	if event is InputEventScreenTouch:
		_on_touch(event.index, event.position, event.pressed)
	elif event is InputEventScreenDrag:
		_on_drag(event.index, event.position, event.relative)


## 外部（背包等）接管输入时调用：清掉所有在途手指状态，
## 否则会出现"按下时没被屏蔽、抬起时被屏蔽"导致摇杆卡住推到底的残留。
func release_all() -> void:
	_joy_id = -1
	_tap_id = -1
	_active.clear()
	_pinch_prev = 0.0
	_joy.set_knob(Vector2.ZERO)
	_joy.set_active(false)
	_move_joy_to(_joy_rest_center())
	GameBus.touch_move = Vector2.ZERO
	GameBus.touch_look = Vector2.ZERO
	GameBus.touch_zoom = 0.0
	GameBus.touch_run = false
	# 「潜」是按住型状态位：不清的话关掉菜单后玩家会一直往下沉
	GameBus.touch_dive = false
	for hb in _hold_btns:
		if is_instance_valid(hb):
			(hb as Button).button_pressed = false


func _on_touch(idx: int, pos: Vector2, pressed: bool) -> void:
	if pressed:
		if _in_button(pos):
			return
		# 摇杆只认左半屏；按钮已在前面判定过，优先级更高。
		# 【为什么不用命中圆】浮动摇杆没有"固定的圆"可命——整个左半屏都是感应区，
		# 落指处就是圆心，所以只判 x 是否在感应区内。
		if pos.x <= _vs.x * JOY_ZONE:
			_joy_id = idx
			_joy_origin = pos
			_move_joy_to(pos, false)
			_joy.set_active(true)
			_update_joy(pos)        # 落指瞬间偏移为 0：不会凭空走一步
			return
		# 其余按下：先记下落点，抬起时再判定是「轻点」还是「拖视角」
		_active[idx] = pos
		if _tap_id < 0:
			_tap_id = idx
			_tap_from = pos
		if _active.size() >= 2:
			_pinch_prev = _pair_distance()
		return

	# —— 抬起 ——
	if idx == _joy_id:
		_joy_id = -1
		_joy.set_active(false)
		_update_joy(_joy_origin)         # 归零：旋钮回中、移动向量清零
		GameBus.touch_move = Vector2.ZERO
		GameBus.touch_run = false
		_move_joy_to(_joy_rest_center()) # 回到左下静止位等下一次落指
		return

	if _active.has(idx):
		_active.erase(idx)
		if _active.size() < 2:
			_pinch_prev = 0.0

	# 轻点判定：主触点、总位移小于阈值、没有发生双指操作
	if idx == _tap_id:
		_tap_id = -1
		if _active.is_empty() and pos.distance_to(_tap_from) < TAP_SLOP * _k:
			GameBus.touch_tap.emit(pos)


func _on_drag(idx: int, pos: Vector2, rel: Vector2) -> void:
	if idx == _joy_id:
		# 中心在落指时就定死了，这里只按"手指相对落指处的位移"算偏移，
		# 不再有死区——死区是为"长按拖动重定位"留的，那个手势已经取消。
		_update_joy(pos)
		return

	if not _active.has(idx):
		return
	_active[idx] = pos

	if _active.size() >= 2:
		# 双指捏合：距离变大 = 拉近（cam_dist 变小）
		var d := _pair_distance()
		if _pinch_prev > 0.0:
			GameBus.touch_zoom += (_pinch_prev - d) * 0.035
		_pinch_prev = d
		return

	# 建造模式：单指拖动改为挪动建造预览，而不是转视角
	# （为什么这样分：建造时玩家最想微调的是落点，转视角的诉求可以靠点空白慢慢转）
	if GameBus.build_mode:
		GameBus.touch_build_drag.emit(rel)
		return

	GameBus.touch_look += rel


func _process(_dt: float) -> void:
	# 模式键（旋转 / 潜）的显隐用轮询 diff，而不是新增两条信号：
	# 建造模式与游泳状态都已经由 main 同步进 GameBus了，加信号要同时改
	# GameBus + main + 这里三处，而每帧比两个 bool 的成本可以忽略。
	if GameBus.build_mode != _last_build_mode or GameBus.player_swimming != _last_swim:
		_last_build_mode = GameBus.build_mode
		_last_swim = GameBus.player_swimming
		_sync_mode_buttons()


## 把摇杆中心挪到指定点。
## clamp_on：静止位要整个留在屏幕内，所以夹一下；**浮动落点不夹**——夹了会让
## 视觉中心偏离手指，而偏移又是相对手指算的，贴着屏幕左边缘按下就会凭空往左推。
## 边缘处摇杆被屏幕裁掉一角是可以接受的（主流手游的浮动摇杆都这样）。
func _move_joy_to(pos: Vector2, clamp_on := true) -> void:
	var c := pos
	if clamp_on:
		var margin := _joy_r * 1.1
		c = Vector2(
			clampf(c.x, margin, _vs.x - margin),
			clampf(c.y, margin, _vs.y - margin)
		)
	_joy.position = c - _joy.size * 0.5
	_joy.queue_redraw()


## 参与捏合的两指间距；不足两指时返回 0
func _pair_distance() -> float:
	if _active.size() < 2:
		return 0.0
	var pts: Array = _active.values()
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	return a.distance_to(b)


func _update_joy(pos: Vector2) -> void:
	# 相对【落指处】而不是视觉中心：这两个点在屏幕边缘会分开，
	# 用中心算会把"摇杆没画全"这件事误报成一个推动方向。
	var d := pos - _joy_origin
	if d.length() > _joy_r:
		d = d.normalized() * _joy_r
	_joy.set_knob(d)
	var v := d / _joy_r
	GameBus.touch_move = v
	GameBus.touch_run = v.length() > 0.82


# ——————————————— 摇杆绘制 ———————————————
class JoyPad extends Control:
	var _knob := Vector2.ZERO
	var _r := 92.0
	var _on := false          ## 有手指按着（摇杆"活"着）

	func set_center_radius(r: float) -> void:
		_r = r
		queue_redraw()

	func set_knob(k: Vector2) -> void:
		_knob = k
		queue_redraw()

	func set_active(on: bool) -> void:
		_on = on
		queue_redraw()

	func is_active() -> bool:
		return _on

	func _draw() -> void:
		var c := size * 0.5
		# 静止时画得很淡（只是"这里能按下"的提示），按住时整体提亮。
		var base_a := 0.13
		var ring_a := 0.26
		if _on:
			base_a = 0.24
			ring_a = 0.62
		draw_circle(c, _r, Color(0.85, 0.92, 1.0, base_a))
		draw_circle(c, _r, Color(0.98, 0.84, 0.52, ring_a), false, 3.0, true)
		draw_circle(c, _r * 0.42, Color(0.85, 0.92, 1.0, base_a * 0.5))
		draw_circle(c + _knob, _r * 0.40, Color(1.0, 1.0, 1.0, 0.34))
		draw_circle(c + _knob, _r * 0.40, Color(1.0, 1.0, 1.0, 0.55), false, 3.0, true)
