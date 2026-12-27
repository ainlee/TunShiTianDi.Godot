extends RefCounted
class_name GameLuoGate

const CONFIRM_BUTTON: int = 0x80
const CANCEL_BUTTON: int = 0x40
const START_BUTTON: int = 0x10
const SELECT_BUTTON: int = 0x20
const MENU_BUTTON: int = 0x100
const STICK_ENGAGE: float = 0.72
const STICK_RELEASE: float = 0.48
const SNAPBACK_LOCKOUT_SEC: float = 0.11


static func _read_filtered_directions(app) -> int:
	var prev: int = app.previous_field_buttons
	var r_raw := Input.get_action_raw_strength("move_right")
	var l_raw := Input.get_action_raw_strength("move_left")
	var d_raw := Input.get_action_raw_strength("move_down")
	var u_raw := Input.get_action_raw_strength("move_up")
	var r := r_raw >= (STICK_RELEASE if (prev & FieldInputRules.RIGHT) != 0 else STICK_ENGAGE)
	var l := l_raw >= (STICK_RELEASE if (prev & FieldInputRules.LEFT) != 0 else STICK_ENGAGE)
	var d := d_raw >= (STICK_RELEASE if (prev & FieldInputRules.DOWN) != 0 else STICK_ENGAGE)
	var u := u_raw >= (STICK_RELEASE if (prev & FieldInputRules.UP) != 0 else STICK_ENGAGE)
	# 反向同时触发时仅保留力度更大的一侧。
	if r and l:
		if r_raw > l_raw:
			l = false
		elif l_raw > r_raw:
			r = false
		else:
			r = false
			l = false
	if d and u:
		if d_raw > u_raw:
			u = false
		elif u_raw > d_raw:
			d = false
		else:
			d = false
			u = false
	# 摇杆略带斜推时锁定主轴，避免横向菜单意外切入纵向或走偏。
	if (r or l) and (d or u):
		var h_raw := r_raw if r else l_raw
		var v_raw := d_raw if d else u_raw
		if h_raw < 0.999 or v_raw < 0.999:
			if h_raw >= v_raw:
				d = false
				u = false
			else:
				r = false
				l = false
	var held := (FieldInputRules.RIGHT if r else 0) | (FieldInputRules.LEFT if l else 0) \
		| (FieldInputRules.DOWN if d else 0) | (FieldInputRules.UP if u else 0)
	var analog_active := bool(app.get_meta(&"analog_stick_active", false)) if app is Object else false
	if analog_active:
		var now := Time.get_ticks_msec() / 1000.0
		var lock_mask: int = int(app.get_meta(&"stick_lock_mask", 0))
		var lock_until: float = float(app.get_meta(&"stick_lock_until", 0.0))
		if now >= lock_until:
			lock_mask = 0
		# 松开方向后短暂屏蔽摇杆回弹造成的反向误触（仅作用于模拟轴，不拦截十字键/键盘）。
		var released := prev & ~held
		if released != 0:
			var opp := 0
			if (released & FieldInputRules.RIGHT) != 0: opp |= FieldInputRules.LEFT
			if (released & FieldInputRules.LEFT) != 0: opp |= FieldInputRules.RIGHT
			if (released & FieldInputRules.DOWN) != 0: opp |= FieldInputRules.UP
			if (released & FieldInputRules.UP) != 0: opp |= FieldInputRules.DOWN
			lock_mask |= opp
			lock_until = now + SNAPBACK_LOCKOUT_SEC
			app.set_meta(&"stick_lock_mask", lock_mask)
			app.set_meta(&"stick_lock_until", lock_until)
		if lock_mask != 0 and now < lock_until:
			if (lock_mask & FieldInputRules.RIGHT) != 0 and r_raw < 0.999: held &= ~FieldInputRules.RIGHT
			if (lock_mask & FieldInputRules.LEFT) != 0 and l_raw < 0.999: held &= ~FieldInputRules.LEFT
			if (lock_mask & FieldInputRules.DOWN) != 0 and d_raw < 0.999: held &= ~FieldInputRules.DOWN
			if (lock_mask & FieldInputRules.UP) != 0 and u_raw < 0.999: held &= ~FieldInputRules.UP
	return held


## 读取 Input Map。自动演练可按剧情节拍提供确认输入，游戏本身不加载测试脚本。
static func sample_field_buttons(app, dialogue_filter: Callable = Callable()) -> int:
	var held: int = app.validation_field_buttons if app.validation_field_buttons >= 0 else _read_filtered_directions(app)
	var fresh: int = FieldInputRules.new_buttons(app.previous_field_buttons, held)
	app.previous_field_buttons = held
	app.held_field_buttons = held
	var source_buttons: int = app.validation_dialogue_buttons if app.validation_dialogue_buttons >= 0 else held | (
		CONFIRM_BUTTON if Input.is_action_pressed("fc_confirm") else 0) | (
		CANCEL_BUTTON if Input.is_action_pressed("fc_cancel") else 0) | (
		START_BUTTON if Input.is_action_pressed("fc_start") else 0) | (
		SELECT_BUTTON if Input.is_action_pressed("fc_select") else 0) | (
		MENU_BUTTON if Input.is_action_pressed("fc_menu") else 0)
	var dialogue_held: int = source_buttons
	if dialogue_filter.is_valid():
		dialogue_held = dialogue_filter.call(app, source_buttons)
	app.fresh_dialogue_buttons = (dialogue_held ^ app.previous_dialogue_buttons) & dialogue_held
	app.previous_dialogue_buttons = dialogue_held
	app.held_dialogue_buttons = dialogue_held
	# 普通对话使用过滤后的按键，孔明和周仓的剧情各自按原始按键推进。
	GameFieldTalk.sample_original_field_talk_buttons(app)
	GameKongMing.sample_original_kong_ming_source_buttons(app, source_buttons)
	GameZhouCang.sample_original_zhou_cang_buttons(app, source_buttons)
	# 行军采样前已松开的方向键不能补走一步。
	app.pending_field_buttons = ((app.pending_field_buttons | fresh) & held) if app.mode == ScreenMode.WORLD else 0
	return source_buttons


static func consume_field_new_buttons(app) -> int:
	var fresh: int = app.pending_field_buttons
	app.pending_field_buttons = 0
	return fresh


static func poll_original_luo_gate(app, new_buttons: int) -> void:
	if app.state == null or app.mode != ScreenMode.WORLD or app.moving \
			or not app.campaign.poll_luo_gate(app.state, new_buttons):
		return
	# 此处只刷新地图变体和守卫站位，原作没有开门音效或淡出。
	app.world_actors.enter_scene(app.state, app.campaign)


static func validation_field_buttons(app, held_buttons: int) -> void:
	app.validation_field_buttons = -1 if held_buttons < 0 else held_buttons & 15


static func validation_luo_gate_push_count(app) -> int:
	return 0 if app.campaign == null else app.campaign.luo_gate_push_count


static func validation_dialogue_buttons(app, held_buttons: int) -> void:
	app.validation_dialogue_buttons = -1 if held_buttons < 0 else held_buttons & 255
