extends Node3D

enum GameState { READY, PLAYING, GAME_OVER, VICTORY }

const MAX_STAGE: int = 10
const FOLLOWER_PASSWORD: String = "6472"
const PW_DEBOUNCE_MS: int = 250
const SPLASH_PARTICLES = preload("res://scenes/splash_particles.tscn")
const PEBBLE_SCENE = preload("res://scenes/pebble.tscn")

var current_stage: int = 1
var current_map_mode: int = StageGenerator.MapMode.POOLROOMS
var state: GameState = GameState.READY
var time_limit: float = 120.0
var time_left: float = 120.0
var _chasing_monsters: Dictionary = {}
var _vignette_pulse: float = 0.0
var _monsters: Array = []
var _catching_monster: CharacterBody3D = null
var _audio_prewarmed: bool = false
var _follower_unlocked: bool = false
var _pending_map_mode: int = StageGenerator.MapMode.POOLROOMS
var _pw_buffer: String = ""
var _pw_last_key: String = ""
var _pw_last_time_ms: int = 0

@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var dir_light: DirectionalLight3D = $DirectionalLight3D
@onready var nav_region: NavigationRegion3D = $NavigationRegion3D
@onready var room_floor_mesh: MeshInstance3D = $NavigationRegion3D/PoolFloor/MeshInstance3D
@onready var water_surface: MeshInstance3D = $WaterSurface
@onready var pillars_root: Node3D = $Pillars
@onready var platforms_root: Node3D = $Platforms
@onready var pickups_root: Node3D = $Pickups
@onready var monsters_root: Node3D = $Monsters
@onready var player: CharacterBody3D = $Player
@onready var water_area: Area3D = $WaterArea
@onready var exit_area: Area3D = $ExitArea
@onready var ambient_audio: AudioStreamPlayer = $AmbientAudio
@onready var jumpscare_audio: AudioStreamPlayer = $JumpscareAudio
@onready var win_audio: AudioStreamPlayer = $WinAudio

# HUD
@onready var stage_label: Label = $CanvasLayer/HUD/StageLabel
@onready var timer_label: Label = $CanvasLayer/HUD/TimerLabel
@onready var battery_label: Label = $CanvasLayer/HUD/BatteryLabel
@onready var pebble_count_label: Label = $CanvasLayer/HUD/Hotbar/PebbleCountLabel
@onready var chase_label: Label = $CanvasLayer/HUD/ChaseLabel
@onready var danger_vignette: ColorRect = $CanvasLayer/HUD/DangerVignette
@onready var hud_root: Control = $CanvasLayer/HUD
@onready var touch_controls: Control = $CanvasLayer/HUD/TouchControls
@onready var impact_flash: ColorRect = $CanvasLayer/ImpactFlash
@onready var top_bar: ColorRect = $CanvasLayer/TopBar
@onready var bottom_bar: ColorRect = $CanvasLayer/BottomBar

# Overlays
@onready var start_panel: PanelContainer = $CanvasLayer/StartPanel
@onready var map_pool_btn: Button = $CanvasLayer/StartPanel/VBox/MapSelector/MapPoolBtn
@onready var map_ice_btn: Button = $CanvasLayer/StartPanel/VBox/MapSelector/MapIceBtn
@onready var map_dark_btn: Button = $CanvasLayer/StartPanel/VBox/MapSelector/MapDarkBtn
@onready var map_desc_label: Label = $CanvasLayer/StartPanel/VBox/MapDescLabel
@onready var pw_panel: PanelContainer = $CanvasLayer/PasswordPanel
@onready var pw_display: Label = $CanvasLayer/PasswordPanel/VBox/PwDisplayBox/PwDisplay
@onready var pw_keypad: GridContainer = $CanvasLayer/PasswordPanel/VBox/PwKeypad
@onready var pw_error: Label = $CanvasLayer/PasswordPanel/VBox/PwError
@onready var pw_confirm_btn: Button = $CanvasLayer/PasswordPanel/VBox/PwButtons/PwConfirmBtn
@onready var pw_cancel_btn: Button = $CanvasLayer/PasswordPanel/VBox/PwButtons/PwCancelBtn
@onready var end_panel: PanelContainer = $CanvasLayer/EndPanel
@onready var end_title: Label = $CanvasLayer/EndPanel/VBox/EndTitle
@onready var end_desc: Label = $CanvasLayer/EndPanel/VBox/EndDesc
@onready var start_button: Button = $CanvasLayer/StartPanel/VBox/StartButton
@onready var next_button: Button = $CanvasLayer/EndPanel/VBox/NextButton
@onready var retry_button: Button = $CanvasLayer/EndPanel/VBox/RetryButton
@onready var menu_button: Button = $CanvasLayer/EndPanel/VBox/MenuButton

func _ready() -> void:
	Engine.time_scale = 1.0
	player.pebbles_changed.connect(_on_pebbles_changed)
	player.battery_changed.connect(_on_battery_changed)
	water_area.body_entered.connect(_on_water_area_body_entered)
	exit_area.body_entered.connect(_on_exit_area_body_entered)
	start_button.pressed.connect(_start_game)
	next_button.pressed.connect(_on_next_stage_pressed)
	retry_button.pressed.connect(_on_retry_pressed)
	menu_button.pressed.connect(_on_menu_pressed)
	map_pool_btn.pressed.connect(_on_map_selected.bind(StageGenerator.MapMode.POOLROOMS))
	map_ice_btn.pressed.connect(_on_map_selected.bind(StageGenerator.MapMode.ICE_SLIDE))
	map_dark_btn.pressed.connect(_on_map_selected.bind(StageGenerator.MapMode.DARK_FLASHLIGHT))
	pw_confirm_btn.pressed.connect(_on_pw_confirm)
	pw_cancel_btn.pressed.connect(_on_pw_cancel)
	pw_confirm_btn.focus_mode = Control.FOCUS_NONE
	pw_cancel_btn.focus_mode = Control.FOCUS_NONE
	for child in pw_keypad.get_children():
		if child is Button:
			child.focus_mode = Control.FOCUS_NONE
	for digit in range(10):
		var key_btn: Button = pw_keypad.get_node("Key%d" % digit) as Button
		if key_btn:
			key_btn.pressed.connect(_pw_append_digit.bind(str(digit)))
	var clear_btn: Button = pw_keypad.get_node("KeyClear") as Button
	if clear_btn:
		clear_btn.pressed.connect(_pw_clear)
	var back_btn: Button = pw_keypad.get_node("KeyBack") as Button
	if back_btn:
		back_btn.pressed.connect(_pw_backspace)
	touch_controls.look_dragged.connect(player.apply_touch_look)
	touch_controls.jump_pressed.connect(player.trigger_jump)
	touch_controls.throw_pressed.connect(player.trigger_throw)

	_load_unlock_state()
	_update_map_selector_ui()
	await _load_stage(1, false)
	await _prewarm_shaders()


func _load_unlock_state() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://unlock.cfg") == OK:
		_follower_unlocked = bool(cfg.get_value("follower", "unlocked", false))


func _save_unlock_state() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("follower", "unlocked", true)
	cfg.save("user://unlock.cfg")


func _on_map_selected(mode: int) -> void:
	if mode != StageGenerator.MapMode.POOLROOMS and not _follower_unlocked:
		_pending_map_mode = mode
		_pw_buffer = ""
		_pw_last_key = ""
		_pw_last_time_ms = 0
		_update_pw_display()
		pw_error.visible = false
		pw_panel.visible = true
		return
	if current_map_mode == mode:
		return
	current_map_mode = mode
	_update_map_selector_ui()
	await _load_stage(1, false)


func _is_pw_duplicate(key_id: String) -> bool:
	var now: int = Time.get_ticks_msec()
	if key_id == _pw_last_key and (now - _pw_last_time_ms) < PW_DEBOUNCE_MS:
		return true
	_pw_last_key = key_id
	_pw_last_time_ms = now
	return false


func _pw_append_digit(digit: String) -> void:
	if _is_pw_duplicate(digit):
		return
	if _pw_buffer.length() >= FOLLOWER_PASSWORD.length():
		return
	_pw_buffer += digit
	pw_error.visible = false
	_update_pw_display()


func _pw_backspace() -> void:
	if _is_pw_duplicate("BACK"):
		return
	if _pw_buffer.is_empty():
		return
	_pw_buffer = _pw_buffer.substr(0, _pw_buffer.length() - 1)
	pw_error.visible = false
	_update_pw_display()


func _pw_clear() -> void:
	if _is_pw_duplicate("CLEAR"):
		return
	_pw_buffer = ""
	pw_error.visible = false
	_update_pw_display()


func _update_pw_display() -> void:
	var slots: Array[String] = []
	for i in range(FOLLOWER_PASSWORD.length()):
		if i < _pw_buffer.length():
			slots.append(_pw_buffer.substr(i, 1))
		else:
			slots.append("_")
	pw_display.text = "  ".join(slots)


func _on_pw_confirm() -> void:
	if _pw_buffer == FOLLOWER_PASSWORD:
		_follower_unlocked = true
		_save_unlock_state()
		pw_panel.visible = false
		pw_error.visible = false
		current_map_mode = _pending_map_mode
		_update_map_selector_ui()
		await _load_stage(1, false)
	else:
		pw_error.visible = true
		_pw_buffer = ""
		_update_pw_display()


func _on_pw_cancel() -> void:
	pw_panel.visible = false
	pw_error.visible = false


func _update_map_selector_ui() -> void:
	map_pool_btn.text = "  기본 풀룸"
	map_ice_btn.text = "  얼음 맵 (해금됨)" if _follower_unlocked else "  [잠김] 얼음 맵 (팔로워 전용)"
	map_dark_btn.text = "  정전 손전등 (해금됨)" if _follower_unlocked else "  [잠김] 정전 손전등 (팔로워 전용)"

	map_pool_btn.modulate = Color(0.85, 1.0, 0.92, 1.0) if current_map_mode == StageGenerator.MapMode.POOLROOMS else Color(0.62, 0.68, 0.66, 0.85)
	map_ice_btn.modulate = Color(0.78, 0.95, 1.0, 1.0) if current_map_mode == StageGenerator.MapMode.ICE_SLIDE else Color(0.62, 0.68, 0.66, 0.85)
	map_dark_btn.modulate = Color(1.0, 0.85, 0.65, 1.0) if current_map_mode == StageGenerator.MapMode.DARK_FLASHLIGHT else Color(0.62, 0.68, 0.66, 0.85)

	if current_map_mode == StageGenerator.MapMode.ICE_SLIDE:
		map_desc_label.text = "[얼음 맵] 발판 위에서 미끄러집니다! 브레이크와 점프 타이밍을 잘 맞추세요!"
		start_button.text = "게임 시작 (얼음 맵)"
	elif current_map_mode == StageGenerator.MapMode.DARK_FLASHLIGHT:
		map_desc_label.text = "[정전 손전등] 배터리가 닳기 전에 돌멩이(배터리+35%)를 챙기며 탈출하세요!"
		start_button.text = "게임 시작 (정전 손전등)"
	else:
		map_desc_label.text = "[기본 풀룸] 물에 빠지지 말고 돌멩이로 수달을 유인해 탈출하세요!"
		start_button.text = "게임 시작 (기본 풀룸)"


func _on_menu_pressed() -> void:
	await _load_stage(1, false)


func _prewarm_shaders() -> void:
	# Render tiny particle & pebble in front of camera while StartPanel is open
	# so WebGL/GL Compatibility compiles shaders before gameplay starts.
	var cam: Camera3D = player.get_node("Head/Camera3D") as Camera3D
	if not cam:
		return
	var front_pos: Vector3 = cam.global_position - cam.global_basis.z * 2.5

	var particles := SPLASH_PARTICLES.instantiate() as CPUParticles3D
	add_child(particles)
	particles.global_position = front_pos
	particles.scale = Vector3(0.01, 0.01, 0.01)

	var pebble := PEBBLE_SCENE.instantiate() as RigidBody3D
	pebble.freeze = true
	add_child(pebble)
	pebble.global_position = front_pos
	pebble.scale = Vector3(0.01, 0.01, 0.01)

	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(pebble):
		pebble.queue_free()


func _load_stage(stage_num: int, auto_start: bool) -> void:
	Engine.time_scale = 1.0
	current_stage = maxi(stage_num, 1)
	_chasing_monsters.clear()
	_catching_monster = null

	# Reset UI & letterbox
	top_bar.offset_bottom = 0.0
	bottom_bar.offset_top = 0.0
	impact_flash.color.a = 0.0
	danger_vignette.color.a = 0.0
	chase_label.visible = false
	hud_root.get_node("Crosshair").visible = true
	hud_root.get_node("Hotbar").visible = true
	timer_label.visible = true
	stage_label.visible = true
	end_panel.visible = false

	# Build stage geometry & monsters
	var cfg: Dictionary = StageGenerator.build_stage(
		current_stage,
		current_map_mode,
		platforms_root,
		pickups_root,
		pillars_root,
		monsters_root,
		exit_area,
		world_env,
		water_surface,
		dir_light,
		room_floor_mesh
	)

	time_limit = cfg.time_limit
	time_left = time_limit
	var mode_tag: String = ""
	if current_map_mode == StageGenerator.MapMode.ICE_SLIDE:
		mode_tag = "[얼음] "
	elif current_map_mode == StageGenerator.MapMode.DARK_FLASHLIGHT:
		mode_tag = "[정전] "

	if current_stage <= MAX_STAGE:
		stage_label.text = "%sSTAGE %d / %d" % [mode_tag, current_stage, MAX_STAGE]
	else:
		stage_label.text = "%s무한모드 STAGE %d" % [mode_tag, current_stage]
	_update_timer_display()

	player.reset_for_stage(cfg.starting_pebbles)
	player.ice_mode = (current_map_mode == StageGenerator.MapMode.ICE_SLIDE)
	player.battery_drain_per_sec = cfg.battery_drain
	player.set_flashlight_enabled(current_map_mode == StageGenerator.MapMode.DARK_FLASHLIGHT)
	player.set_controls_enabled(false)

	_monsters = cfg.monsters
	for m in _monsters:
		m.set_active(false)
		m.chase_state_changed.connect(_on_chase_state_changed.bind(m))
		m.catch_started.connect(_on_catch_started.bind(m))
		m.kick_impacted.connect(_on_kick_impacted.bind(m))
		m.player_caught.connect(_on_player_caught)

	# Bake navigation mesh including floor, walls, pillars, and static platforms
	await get_tree().physics_frame
	if nav_region and nav_region.navigation_mesh:
		for child in nav_region.get_children():
			child.add_to_group("nav_geo")
		nav_region.navigation_mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
		nav_region.navigation_mesh.geometry_source_group_name = &"nav_geo"
		nav_region.bake_navigation_mesh(false)

	if auto_start:
		_start_game()
	else:
		state = GameState.READY
		hud_root.visible = false
		start_panel.visible = true


func _unhandled_input(event: InputEvent) -> void:
	if pw_panel.visible and event is InputEventKey and event.pressed and not event.echo:
		var kc: int = event.keycode
		if kc >= KEY_0 and kc <= KEY_9:
			_pw_append_digit(str(kc - KEY_0))
			get_viewport().set_input_as_handled()
			return
		elif kc >= KEY_KP_0 and kc <= KEY_KP_9:
			_pw_append_digit(str(kc - KEY_KP_0))
			get_viewport().set_input_as_handled()
			return
		elif kc == KEY_BACKSPACE:
			_pw_backspace()
			get_viewport().set_input_as_handled()
			return
		elif kc == KEY_DELETE:
			_pw_clear()
			get_viewport().set_input_as_handled()
			return
		elif kc == KEY_ENTER or kc == KEY_KP_ENTER:
			_on_pw_confirm()
			get_viewport().set_input_as_handled()
			return
		elif kc == KEY_ESCAPE:
			_on_pw_cancel()
			get_viewport().set_input_as_handled()
			return

	if state == GameState.PLAYING and event.is_action_pressed("ui_cancel"):
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _process(delta: float) -> void:
	if state != GameState.PLAYING:
		return

	if touch_controls.visible:
		player.touch_move_vector = touch_controls.move_vector

	time_left = max(0.0, time_left - delta)
	_update_timer_display()

	if time_left <= 0.0:
		_end_game(false, "시간 초과!", "STAGE %d 제한 시간 내에 탈출하지 못했습니다." % current_stage)
		return

	if not _chasing_monsters.is_empty():
		_vignette_pulse += delta * 6.0
		danger_vignette.color.a = 0.18 + (sin(_vignette_pulse) * 0.5 + 0.5) * 0.18
	else:
		danger_vignette.color.a = move_toward(danger_vignette.color.a, 0.0, delta * 0.8)


func _start_game() -> void:
	state = GameState.PLAYING
	start_panel.visible = false
	pw_panel.visible = false
	end_panel.visible = false
	hud_root.visible = true
	battery_label.visible = (current_map_mode == StageGenerator.MapMode.DARK_FLASHLIGHT)
	touch_controls.reset_inputs()
	touch_controls.visible = DisplayServer.is_touchscreen_available() or OS.has_feature("mobile")
	player.set_controls_enabled(true)
	for m in _monsters:
		if is_instance_valid(m):
			m.set_active(true)
	if not ambient_audio.playing:
		ambient_audio.play()
	if not _audio_prewarmed:
		_audio_prewarmed = true
		player.prewarm_audio()


func _on_next_stage_pressed() -> void:
	await _load_stage(current_stage + 1, true)


func _on_retry_pressed() -> void:
	await _load_stage(current_stage, true)


func _update_timer_display() -> void:
	var mins := int(time_left) / 60
	var secs := int(time_left) % 60
	var tenths := int((time_left - floor(time_left)) * 10.0)
	timer_label.text = "%d:%02d.%d" % [mins, secs, tenths]


func _on_pebbles_changed(count: int) -> void:
	pebble_count_label.text = str(count)


func _on_battery_changed(percent: float) -> void:
	var pct: int = int(ceil(percent))
	if pct <= 0:
		battery_label.text = "배터리 방전!"
		battery_label.add_theme_color_override("font_color", Color(1.0, 0.2, 0.2, 1.0))
	elif pct <= 25:
		battery_label.text = "배터리 위험! %d%%" % pct
		battery_label.add_theme_color_override("font_color", Color(1.0, 0.32, 0.28, 1.0))
	else:
		battery_label.text = "배터리 %d%%" % pct
		battery_label.add_theme_color_override("font_color", Color(0.95, 0.98, 0.72, 1.0))


func _on_chase_state_changed(chasing: bool, monster_node: CharacterBody3D) -> void:
	if chasing:
		_chasing_monsters[monster_node.get_instance_id()] = true
	else:
		_chasing_monsters.erase(monster_node.get_instance_id())
	chase_label.visible = not _chasing_monsters.is_empty()


func _on_water_area_body_entered(body: Node3D) -> void:
	if body.is_in_group("pebble") and body.has_method("trigger_water_hit"):
		body.trigger_water_hit(Vector3(body.global_position.x, 0.05, body.global_position.z))


func _on_exit_area_body_entered(body: Node3D) -> void:
	if state == GameState.PLAYING and body.is_in_group("player"):
		win_audio.play()
		var elapsed := time_limit - time_left
		if current_stage < MAX_STAGE:
			_end_game(true, "STAGE %d 클리어!" % current_stage, "클리어 시간: %.1f초" % elapsed)
		elif current_stage == MAX_STAGE:
			_end_game(true, "STAGE 10 클리어!", "무한모드가 해금되었습니다! 끝없는 단계에 도전하세요! (%.1f초)" % elapsed)
		else:
			_end_game(true, "무한모드 STAGE %d 클리어!" % current_stage, "클리어 시간: %.1f초" % elapsed)


func _on_catch_started(_exec_type: int, monster_node: CharacterBody3D) -> void:
	if state != GameState.PLAYING:
		return
	_catching_monster = monster_node
	for m in _monsters:
		if is_instance_valid(m) and m != monster_node:
			m.set_active(false)

	hud_root.get_node("Crosshair").visible = false
	hud_root.get_node("Hotbar").visible = false
	touch_controls.visible = false
	touch_controls.reset_inputs()
	timer_label.visible = false
	battery_label.visible = false
	stage_label.visible = false
	chase_label.visible = false
	player.start_execution_camera(monster_node.global_position)

	var bar_tw := create_tween()
	bar_tw.set_parallel(true)
	bar_tw.tween_property(top_bar, "offset_bottom", 82.0, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	bar_tw.tween_property(bottom_bar, "offset_top", -82.0, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _on_kick_impacted(_exec_type: int, monster_node: CharacterBody3D) -> void:
	if state != GameState.PLAYING:
		return
	jumpscare_audio.play()
	danger_vignette.color.a = 0.6
	impact_flash.color.a = 0.72
	var flash_tw := create_tween()
	flash_tw.tween_property(impact_flash, "color:a", 0.0, 0.28).set_trans(Tween.TRANS_QUAD)

	player.play_kick_knockback(monster_node.global_position)
	Engine.time_scale = 0.18
	await get_tree().create_timer(0.14, true, false, true).timeout
	Engine.time_scale = 1.0


func _on_player_caught(exec_type: int) -> void:
	if state != GameState.PLAYING:
		return
	Engine.time_scale = 1.0
	var msg := "수달 괴물의 돌려차기를 맞고 날아갔습니다!" if exec_type == 0 else "수달 괴물의 배구 스파이크를 맞고 날아갔습니다!"
	_end_game(false, "탈락! (STAGE %d)" % current_stage, msg)


func _end_game(victory: bool, title: String, desc: String) -> void:
	state = GameState.VICTORY if victory else GameState.GAME_OVER
	touch_controls.visible = false
	touch_controls.reset_inputs()
	player.set_controls_enabled(false)
	for m in _monsters:
		if is_instance_valid(m):
			m.set_active(false)
	_chasing_monsters.clear()
	chase_label.visible = false
	danger_vignette.color.a = 0.0 if victory else 0.35
	end_title.text = title
	end_desc.text = desc

	if victory:
		next_button.visible = true
		if current_stage == MAX_STAGE:
			next_button.text = "무한모드 도전 (STAGE 11)"
		else:
			next_button.text = "STAGE %d 도전" % (current_stage + 1)
		retry_button.text = "현재 스테이지 다시하기"
	else:
		next_button.visible = false
		retry_button.text = "STAGE %d 다시하기" % current_stage

	end_panel.visible = true
