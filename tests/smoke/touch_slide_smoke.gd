extends SceneTree

## Sliding anywhere on the screen steers the party and moves menu cursors. Runs headless or in a window:
## Godot --headless --path . -s res://tests/smoke/touch_slide_smoke.gd -- --touch-controls
const V := preload("res://tests/smoke/native_smoke_validation.gd")
const OUTPUT := "user://touch-slide/"
var app: GameApplication
var controls: TouchControls
var checks := 0
var failures := 0
var reach := 0.0
var turn := 0.0
var start := Vector2.ZERO


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func frames(count := 4) -> void:
	for i in count:
		await process_frame


func wait(seconds: float) -> void:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < end:
		await process_frame


func touch(id: int, pos: Vector2, down: bool, canceled := false) -> void:
	var event := InputEventScreenTouch.new()
	event.index = id
	event.position = pos
	event.pressed = down
	event.canceled = canceled
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func drag(id: int, pos: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.index = id
	event.position = pos
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func tap(node: Control) -> void:
	touch(7, controls._center(node), true)
	touch(7, controls._center(node), false)
	await frames()


func flick(direction: Vector2) -> void:
	touch(0, start, true)
	touch(0, start + direction * reach * 1.5, false)
	await frames()


## The held directions as a string, so that two at once would be seen.
func held() -> String:
	var names := PackedStringArray()
	for i in TouchControls.A:
		if Input.is_action_pressed(TouchControls.ACTIONS[i]):
			names.append(TouchControls.ACTIONS[i].trim_prefix("move_"))
	return "+".join(names)


func shot(label: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(OUTPUT + label + ".png")


func _run() -> void:
	if not GameDisplay.touch_enabled:
		printerr("Add -- --touch-controls")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(OUTPUT)
	GameplaySettings.settings_path = OUTPUT + "settings.json"
	GameplaySettings.settings = GameplaySettings.SettingsData.new()
	GameplaySettings.settings.skip_random_encounters = true
	# The direction pad is the default.
	GameplaySettings.settings.touch_pad = false
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(1560, 720)
	app = load("res://game/main/main.tscn").instantiate()
	root.add_child(app)
	controls = app.touch_controls
	await frames(8)
	app.begin_new_game()
	app.return_to_world()
	app.start_village_preview()
	await frames(10)
	reach = TouchControls.SLIDE * controls._unit
	turn = TouchControls.TURN * controls._unit
	start = Vector2(root.size) * Vector2(0.3, 0.4)
	check(controls.visible and not controls._pad.visible and controls._keys[TouchControls.A].is_visible_in_tree(),
			"only A and B are drawn")
	check(GameDisplay.touch_pad_right == -GameDisplay.LOGICAL_WIDTH, "menus reserve no room for the pad")
	check(reach > 8.0 and reach < root.size.y * 0.05, "a short slide is enough")
	_check_steering()
	_check_gamepad_handoff()
	_check_ntsc_steering()
	await _check_map()
	await _check_menu()
	await _check_battle()
	print("TOUCH SLIDE checks=%d FAILS=%d" % [checks, failures])
	quit(1 if failures else 0)


## Input events only, between two frames.
func _check_steering() -> void:
	touch(0, start, true)
	check(held() == "", "resting a finger does not move")
	drag(0, start + Vector2(-0.8, 0.5) * reach)
	check(held() == "", "a tremor does not move")
	var point := start + Vector2(-1.1, 0.4) * reach
	drag(0, point)
	check(held() == "left", "a short slide sets the direction")
	for i in 40:
		point += Vector2(-0.4, 0.15) * reach
		drag(0, point)
	check(held() == "left", "a long slanted slide keeps its direction")
	# Measured against the first slide, so this fails if turning becomes as easy as starting.
	for roll in [Vector2(1.6, 0.0), Vector2(0.6, 1.6), Vector2(0.0, -1.6), Vector2(1.2, 1.2)]:
		drag(0, point + roll * reach)
		check(held() == "left", "a thumb rolling while it holds does not turn")
		drag(0, point)
	# Four seconds of slow drift, more than twice the distance of a turn.
	for i in 240:
		point += Vector2(0.006, 0.008) * turn
		drag(0, point)
		controls._process(1.0 / 60.0)
	check(held() == "left", "slow drift never adds up to a turn")
	point += Vector2(1.1, 0.0) * turn
	drag(0, point)
	check(held() == "right", "going back needs only a short slide, not the way to the start")
	point += Vector2(0.4, -1.3) * turn
	drag(0, point)
	check(held() == "up", "turn up without lifting")
	# A slide spread over ten frames, as on a phone.
	for i in 10:
		point += Vector2(0.0, 0.13) * turn
		drag(0, point)
		controls._process(1.0 / 60.0)
	check(held() == "down", "turn down without lifting")
	var confirm := controls._center(controls._keys[TouchControls.A])
	touch(1, confirm, true)
	check(held() == "down" and Input.is_action_pressed("fc_confirm"), "A works while steering")
	touch(2, start + Vector2(0, 150), true)
	drag(2, start + Vector2(200, 150))
	check(held() == "down", "a second sliding finger does not interfere")
	touch(1, confirm, false)
	touch(2, start, false)
	controls._process(0.0)
	# A finger that passes over a button keeps steering.
	drag(0, confirm)
	check(held() != "" and not Input.is_action_pressed("fc_confirm"), "sliding over A does not press it")
	touch(0, confirm, false)
	controls._process(0.0)
	check(held() == "" and not controls._arrow.visible, "lifting stops")
	touch(0, start, true)
	drag(0, start + Vector2.RIGHT * reach * 2)
	check(held() == "right" and controls._arrow.visible, "the arrow shows the direction")
	touch(0, start, false, true)
	check(held() == "", "a touch taken over by the system stops at once")
	touch(3, confirm + Vector2(0, -400), true)
	touch(0, start, true)
	drag(0, start + Vector2.UP * reach * 2)
	check(held() == "up", "a resting finger gives way")
	controls.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	check(held() == "" and controls._slider == TouchControls.NONE, "leaving the app stops")
	drag(0, start)
	check(held() == "", "the old finger is forgotten after leaving the app")


## 手柄接管正在滑动的触点时，不能残留方向输入。断开后应恢复滑动模式。
func _check_gamepad_handoff() -> void:
	touch(0, start, true)
	drag(0, start + Vector2.RIGHT * reach * 2)
	check(held() == "right", "slide started before gamepad input")
	var event := InputEventJoypadButton.new()
	event.device = 42
	event.button_index = JOY_BUTTON_LEFT_SHOULDER
	event.pressed = true
	controls._input(event)
	check(not controls.visible and not controls._arrow.visible and held() == "",
			"gamepad hides controls and clears the slide")
	Input.joy_connection_changed.emit(event.device, false)
	check(controls.visible and not controls._pad.visible, "disconnect restores slide mode")
	drag(0, start + Vector2.LEFT * turn)
	check(held() == "", "old slide stays released after disconnect")
	touch(0, start, false)


func _check_ntsc_steering() -> void:
	GameplaySettings.set_display_aspect(GameplaySettings.DisplayAspect.NTSC_4_3)
	controls.refresh_controls()
	var aspect := controls._aspect_x
	var distance := TouchControls.SLIDE * controls._unit
	var origin := Vector2(250, 180)
	check(aspect > 1.3, "4:3 NTSC uses non-unit horizontal compensation")
	check(is_equal_approx(controls._arrow.scale.x, controls._unit * TouchControls.VISUAL_SCALE / aspect)
			and is_equal_approx(controls._arrow.scale.y, controls._unit * TouchControls.VISUAL_SCALE),
			"4:3 NTSC arrow scale compensates horizontal stretch")
	touch(0, origin, true)
	drag(0, origin + Vector2(0.9 * distance / aspect, 0.9 * distance))
	check(held() == "", "4:3 NTSC equal subthreshold travel does not move")
	var point := origin + Vector2(1.1 * distance / aspect, 0.9 * distance)
	drag(0, point)
	check(held() == "right", "4:3 NTSC selects the physical dominant axis")
	point += Vector2(-0.4 * distance / aspect, 0.3 * distance)
	drag(0, point)
	var anchor := controls._anchor
	controls._process(0.05)
	var drift := controls._anchor - anchor
	var physical_drift := Vector2(drift.x * aspect, drift.y)
	var expected_drift := Vector2(-0.8, 0.6) * TouchControls.DRIFT * controls._unit * 0.05
	check(physical_drift.distance_to(expected_drift) < 0.001, "4:3 NTSC drift is measured in physical space")
	touch(0, point, false, true)
	controls._process(0.0)
	touch(0, origin, true)
	drag(0, origin + Vector2(0.9 * distance / aspect, 1.1 * distance))
	check(held() == "down", "4:3 NTSC selects the vertical physical dominant axis")
	touch(0, origin, false, true)
	controls._process(0.0)
	GameplaySettings.set_display_aspect(GameplaySettings.DisplayAspect.AUTO)
	controls.refresh_controls()


func _check_map() -> void:
	await frames(20)
	var from := Vector2i(app.state.x, app.state.y)
	touch(0, start, true)
	drag(0, start + Vector2.RIGHT * reach * 1.2)
	await wait(0.6)
	await shot("walking")
	check(app.state.x >= from.x + 2 and app.state.y == from.y, "holding walks on across several tiles")
	var far := app.state.x
	drag(0, start + Vector2.LEFT * turn)
	await wait(0.6)
	check(app.state.x < far, "sliding back turns round without lifting")
	touch(0, start, false)
	await frames(15)
	var stop := Vector2i(app.state.x, app.state.y)
	await wait(0.3)
	check(not app.moving and stop == Vector2i(app.state.x, app.state.y), "lifting stops the party")
	# The menu opens while the finger still holds the direction it was walking in.
	touch(0, start, true)
	drag(0, start + Vector2.RIGHT * reach * 1.2)
	await frames(2)
	GameMenus.show_field_command_menu(app, 2)
	await wait(0.8)
	check(app.menu.selection == 2 and held() == "", "a walking slide does not reach the menu")
	app.return_to_world()
	await frames(2)
	check(held() == "right", "the party walks on when the menu closes")
	touch(0, start, false)
	await frames(15)


func _check_menu() -> void:
	GameMenus.show_field_command_menu(app, 0)
	await frames(12)
	await flick(Vector2.DOWN)
	check(app.menu.selection == 1, "one quick flick moves one row")
	touch(0, start, true)
	drag(0, start + Vector2.DOWN * reach * 1.2)
	await wait(0.3)
	check(app.menu.selection == 2 and held() == "", "a slow slide also moves one row")
	await wait(0.6)
	var repeated: int = app.menu.selection
	check(repeated > 2, "holding on repeats")
	await shot("menu")
	touch(0, start + Vector2.DOWN * reach * 1.2, false)
	await wait(0.4)
	check(app.menu.selection == repeated, "lifting stops the cursor")
	await tap(controls._keys[TouchControls.B])
	check(app.mode == ScreenMode.WORLD, "B closes the menu")


## Battle menus have the shortest repeat, 0.15 seconds.
func _check_battle() -> void:
	GameBattle.start_fixed_battle(app, 0)
	var limit := Time.get_ticks_msec() + 20000
	while not (app.mode == ScreenMode.BATTLE and app.battle_controller.is_message) and Time.get_ticks_msec() < limit:
		await process_frame
	# Skip the opening dialogue. Confirming it could also pick the first command.
	app.battle_controller.begin_commands()
	await wait(0.3)
	check(V.validation_battle_phase(app) == BattlePhase.FIRST_COMMAND, "battle commands")
	var controller = app.battle_controller
	var first: int = controller.selection
	touch(0, start, true)
	drag(0, start + Vector2.DOWN * reach * 1.2)
	await frames(3)
	var second: int = controller.selection
	await wait(0.25)
	check(second != first and controller.selection == second, "one slide moves one battle command")
	# The commands wrap round, so look for any movement instead of the final row.
	var repeated := false
	for i in 40:
		await process_frame
		repeated = repeated or controller.selection != second
	check(repeated, "holding on repeats in battle")
	await shot("battle")
	touch(0, start, false)
