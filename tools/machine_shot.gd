extends Node
## 窗口模式运行。固定种子、光照和物理帧，工坊与实物都走玩家实际入口。
var world: Node3D
var output: String


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var i := args.find("--dir")
	output = args[i + 1] if i >= 0 and i + 1 < args.size() else "res://docs/shots/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	get_window().size = Vector2i(1440, 810)
	get_viewport().size = get_window().size
	world = load("res://scripts/main.gd").new()
	world.forced_map_seed = 20260921
	add_child(world)
	world.dn.time = 0.43
	world.dn.speed_scale = 0
	await _frames(50)
	world._do_action("workshop")
	var w = world.workshop
	w.presets[1].pressed.emit()
	await _shot("machine_workshop")
	w.presets[0].pressed.emit()
	await _shot("machine_grid")
	w.place.pressed.emit()
	await _frames(45)
	await _shot("machine_spawn")
	if world.machine.body == null:
		push_error("装置放置失败")
		get_tree().quit(1)
		return
	for layer in world.get_children():
		if layer is CanvasLayer: layer.visible = false
	var camera := Camera3D.new()
	camera.fov = 48.0
	world.add_child(camera)
	camera.make_current()
	world._do_action("motor")
	await _frames(60)
	_aim(camera, Vector3(-3.1, 2.25, 3.95))
	await _shot("machine_cart")
	var dock: Vector3 = world.get_node("Dock").position
	world.player.restore_motion(dock + Vector3(0, 1.06, -12.7))
	world.player.yaw = 0
	await _frames(45)
	world._do_action("workshop")
	w.presets[1].pressed.emit()
	w.place.pressed.emit()
	await _frames(90)
	world.player.restore_motion(dock + Vector3(0, 1.06, -13.6))
	await _frames(30)
	GameBus.touch_run = true
	GameBus.touch_move = Vector2(0, -1)
	GameBus.touch_jump_edge = true
	await _frames(43)
	GameBus.touch_run = false
	GameBus.touch_move = Vector2.ZERO
	await _frames(48)
	world._do_action("motor")
	await _frames(120)
	_aim(camera, Vector3(-4.2, 2.65, -3.3))
	camera.look_at(world.machine.body.global_position + Vector3(0, 0.52, -0.22))
	await _shot("machine_boat")
	print("==== MACHINE SCREENSHOTS DONE ====")
	get_tree().quit()


func _aim(camera: Camera3D, offset: Vector3) -> void:
	var target: Vector3 = world.machine.body.global_position
	camera.global_position = target + offset
	camera.look_at(target - world.machine.body.global_basis.z * 0.32)


func _frames(n: int) -> void:
	for i in n: await get_tree().physics_frame


func _shot(label: String) -> void:
	for i in 6: await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var path := output.path_join(label + ".png")
	if get_viewport().get_texture().get_image().save_png(path) != OK:
		push_error("无法保存 " + path)
		get_tree().quit(1)
	print("SHOT ", path)
