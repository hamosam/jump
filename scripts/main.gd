extends Node3D

enum GameState { READY, PLAYING, GAME_OVER, VICTORY }

const MAX_STAGE: int = 10
const SPLASH_PARTICLES = preload("res://scenes/splash_particles.tscn")
const PEBBLE_SCENE = preload("res://scenes/pebble.tscn")

var current_stage: int = 1
var state: GameState = GameState.READY
var time_limit: float = 120.0
var time_left: float = 120.0
var _chasing_monsters: Dictionary = {}
var _vignette_pulse: float = 0.0
var _monsters: Array = []
var _catching_monster: CharacterBody3D = null
var _audio_prewarmed: bool = false

@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var nav_region: NavigationRegion3D = $NavigationRegion3D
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
@onready var end_panel: PanelContainer = $CanvasLayer/EndPanel
@onready var end_title: Label = $CanvasLayer/EndPanel/VBox/EndTitle
@onready var end_desc: Label = $CanvasLayer/EndPanel/VBox/EndDesc
@onready var start_button: Button = $CanvasLayer/StartPanel/VBox/StartButton
@onready var next_button: Button = $CanvasLayer/EndPanel/VBox/NextButton
@onready var retry_button: Button = $CanvasLayer/EndPanel/VBox/RetryButton

func _ready() -> void:
	Engine.time_scale = 1.0
	player.pebbles_changed.connect(_on_pebbles_changed)
	water_area.body_entered.connect(_on_water_area_body_entered)
	exit_area.body_entered.connect(_on_exit_area_body_entered)
	start_button.pressed.connect(_start_game)
	next_button.pressed.connect(_on_next_stage_pressed)
	retry_button.pressed.connect(_on_retry_pressed)
	touch_controls.look_dragged.connect(player.apply_touch_look)
	touch_controls.jump_pressed.connect(player.trigger_jump)
	touch_controls.throw_pressed.connect(player.trigger_throw)

	await _load_stage(1, false)
	await _prewarm_shaders()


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
	var cfg := StageGenerator.build_stage(
		current_stage,
		platforms_root,
		pickups_root,
		pillars_root,
		monsters_root,
		exit_area,
		world_env
	)

	time_limit = cfg.time_limit
	time_left = time_limit
	if current_stage <= MAX_STAGE:
		stage_label.text = "STAGE %d / %d" % [current_stage, MAX_STAGE]
	else:
		stage_label.text = "무한모드 STAGE %d" % current_stage
	_update_timer_display()

	player.reset_for_stage(cfg.starting_pebbles)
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
		nav_region.navigation_mesh.source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_GROUPS_WITH_CHILDREN
		nav_region.navigation_mesh.source_geometry_group_name = &"nav_geo"
		nav_region.bake_navigation_mesh(false)

	if auto_start:
		_start_game()
	else:
		state = GameState.READY
		hud_root.visible = false
		start_panel.visible = true


func _unhandled_input(event: InputEvent) -> void:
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
	end_panel.visible = false
	hud_root.visible = true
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
