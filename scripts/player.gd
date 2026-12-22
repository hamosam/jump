extends CharacterBody3D

signal pebbles_changed(count: int)
signal battery_changed(percent: float)

const PEBBLE_SCENE = preload("res://scenes/pebble.tscn")
const SPLASH_PARTICLES = preload("res://scenes/splash_particles.tscn")

@export var walk_speed: float = 6.0
@export var sprint_speed: float = 8.4
@export var water_speed: float = 3.5
@export var jump_velocity: float = 7.0
@export var gravity: float = 19.0
@export var mouse_sensitivity: float = 0.0022
@export var water_level: float = 0.05
@export var battery_drain_per_sec: float = 2.8

var pebble_count: int = 5
var controls_enabled: bool = false
var ice_mode: bool = false
var flashlight_active: bool = false
var battery: float = 100.0
var _flicker_time: float = 0.0
var touch_move_vector: Vector2 = Vector2.ZERO
var _knockback_active: bool = false
var _shake_intensity: float = 0.0
var _touch_jump_queued: bool = false
var _in_water: bool = false
var _water_splash_timer: float = 0.0
var _bob_time: float = 0.0
var _step_cooldown: float = 0.0

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var flashlight: SpotLight3D = $Head/Camera3D/Flashlight
@onready var footstep_audio: AudioStreamPlayer = $FootstepAudio
@onready var splash_audio: AudioStreamPlayer = $SplashAudio

func _ready() -> void:
	pebbles_changed.emit(pebble_count)


func set_flashlight_enabled(enabled: bool) -> void:
	flashlight_active = enabled
	battery = 100.0
	_flicker_time = 0.0
	if flashlight:
		flashlight.visible = enabled
		flashlight.light_energy = 3.2
	battery_changed.emit(battery)


func prewarm_audio() -> void:
	var orig_foot := footstep_audio.volume_db
	var orig_splash := splash_audio.volume_db
	footstep_audio.volume_db = -80.0
	splash_audio.volume_db = -80.0
	footstep_audio.play()
	splash_audio.play()
	await get_tree().process_frame
	footstep_audio.stop()
	splash_audio.stop()
	footstep_audio.volume_db = orig_foot
	splash_audio.volume_db = orig_splash


func set_controls_enabled(enabled: bool) -> void:
	controls_enabled = enabled
	touch_move_vector = Vector2.ZERO
	_touch_jump_queued = false
	if enabled and not DisplayServer.is_touchscreen_available():
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	else:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func apply_touch_look(relative: Vector2) -> void:
	if not controls_enabled:
		return
	rotate_y(-relative.x * mouse_sensitivity * 1.45)
	camera.rotate_x(-relative.y * mouse_sensitivity * 1.45)
	camera.rotation.x = clamp(camera.rotation.x, deg_to_rad(-82.0), deg_to_rad(82.0))


func trigger_jump() -> void:
	if controls_enabled:
		_touch_jump_queued = true


func trigger_throw() -> void:
	if controls_enabled:
		_throw_pebble()


func add_pebbles(amount: int) -> void:
	pebble_count += amount
	pebbles_changed.emit(pebble_count)
	if flashlight_active:
		battery = minf(100.0, battery + 35.0)
		battery_changed.emit(battery)


func reset_for_stage(pebbles: int) -> void:
	_knockback_active = false
	_shake_intensity = 0.0
	_in_water = false
	velocity = Vector3.ZERO
	global_position = Vector3(0.0, 0.7, 4.5)
	rotation = Vector3.ZERO
	camera.position = Vector3.ZERO
	camera.rotation = Vector3.ZERO
	camera.h_offset = 0.0
	camera.v_offset = 0.0
	camera.fov = 78.0
	pebble_count = pebbles
	pebbles_changed.emit(pebble_count)


func _unhandled_input(event: InputEvent) -> void:
	if not controls_enabled:
		return

	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		camera.rotate_x(-event.relative.y * mouse_sensitivity)
		camera.rotation.x = clamp(camera.rotation.x, deg_to_rad(-82.0), deg_to_rad(82.0))

	if event.is_action_pressed("throw_pebble"):
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			_throw_pebble()
		elif not DisplayServer.is_touchscreen_available():
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func start_execution_camera(attacker_pos: Vector3) -> void:
	controls_enabled = false
	velocity = Vector3.ZERO
	_shake_intensity = 0.015
	var look_dir := Vector3(attacker_pos.x - global_position.x, 0.0, attacker_pos.z - global_position.z)
	if look_dir.length() > 0.01:
		var target_yaw := atan2(-look_dir.x, -look_dir.z)
		var shortest_yaw := rotation.y + angle_difference(rotation.y, target_yaw)
		var tw := create_tween()
		tw.set_parallel(true)
		tw.tween_property(self, "rotation:y", shortest_yaw, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(camera, "position:y", -0.22, 0.25).set_trans(Tween.TRANS_QUAD)
		tw.tween_property(camera, "rotation:x", deg_to_rad(8.0), 0.20)
		tw.tween_property(camera, "rotation:y", 0.0, 0.14)
		tw.tween_property(camera, "fov", 52.0, 0.34).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func play_kick_knockback(attacker_pos: Vector3) -> void:
	controls_enabled = false
	_knockback_active = true
	_shake_intensity = 0.14
	var push_dir := (global_position - attacker_pos)
	push_dir.y = 0.0
	if push_dir.length() < 0.01:
		push_dir = Vector3.BACK
	push_dir = push_dir.normalized()
	var side_dir := Vector3(-push_dir.z, 0.0, push_dir.x)
	velocity = (push_dir * 14.5) + (side_dir * 5.2) + Vector3(0.0, 6.2, 0.0)

	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(camera, "rotation:z", deg_to_rad(-62.0), 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(camera, "rotation:x", deg_to_rad(30.0), 0.28).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(camera, "rotation:y", deg_to_rad(-38.0), 0.26).set_trans(Tween.TRANS_QUAD)
	tw.tween_property(camera, "fov", 98.0, 0.18)


func _physics_process(delta: float) -> void:
	if _shake_intensity > 0.001:
		camera.h_offset = randf_range(-_shake_intensity, _shake_intensity)
		camera.v_offset = randf_range(-_shake_intensity, _shake_intensity)
		_shake_intensity = move_toward(_shake_intensity, 0.0, delta * 0.22)
	else:
		camera.h_offset = 0.0
		camera.v_offset = 0.0

	if _knockback_active:
		if not is_on_floor():
			velocity.y -= gravity * delta
		velocity.x = move_toward(velocity.x, 0.0, 6.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 6.0 * delta)
		move_and_slide()
		return

	if not controls_enabled:
		velocity = Vector3.ZERO
		return

	# Flashlight battery drain & low-battery flicker
	if flashlight_active and flashlight:
		battery = maxf(0.0, battery - battery_drain_per_sec * delta)
		battery_changed.emit(battery)
		if battery <= 0.0:
			flashlight.visible = false
		elif battery <= 25.0:
			_flicker_time += delta * 26.0
			var sputter: float = sin(_flicker_time) * sin(_flicker_time * 2.3)
			flashlight.visible = sputter > -0.35
			flashlight.light_energy = lerpf(1.2, 3.0, battery / 25.0)
		else:
			flashlight.visible = true
			flashlight.light_energy = 3.2

	# Gravity
	if not is_on_floor():
		velocity.y -= gravity * delta

	# Jump
	var want_jump := Input.is_action_just_pressed("jump") or _touch_jump_queued
	_touch_jump_queued = false
	if want_jump and is_on_floor():
		velocity.y = jump_velocity * (0.85 if _in_water else 1.0)

	# Movement direction (keyboard or touch joystick)
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_backward")
	if touch_move_vector.length() > 0.08:
		input_dir = touch_move_vector
	var direction := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

	# Check water state (pool floor is at y = -0.6, water surface is at y = 0.05)
	var now_in_water := global_position.y < water_level + 0.15
	if now_in_water and not _in_water:
		_on_entered_water()
	_in_water = now_in_water

	var target_speed := walk_speed
	if _in_water:
		target_speed = water_speed
	elif Input.is_action_pressed("sprint") or touch_move_vector.length() > 0.82:
		target_speed = sprint_speed + (0.6 if ice_mode else 0.0)

	var on_ice := ice_mode and not _in_water
	var accel := 11.5 if on_ice else 45.0
	var decel := 2.8 if on_ice else 35.0

	if direction != Vector3.ZERO:
		velocity.x = move_toward(velocity.x, direction.x * target_speed, accel * delta)
		velocity.z = move_toward(velocity.z, direction.z * target_speed, accel * delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, decel * delta)
		velocity.z = move_toward(velocity.z, 0.0, decel * delta)

	move_and_slide()

	# Head bob & footsteps / water splashes
	_step_cooldown = max(0.0, _step_cooldown - delta)
	_water_splash_timer = max(0.0, _water_splash_timer - delta)

	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	if is_on_floor() and horiz_speed > 1.0:
		_bob_time += delta * horiz_speed * 1.6
		camera.position.y = sin(_bob_time) * 0.045
		if _in_water:
			if _water_splash_timer <= 0.0:
				_water_splash_timer = 0.45
				_emit_water_splash(1.5, -3.0)
		else:
			if _step_cooldown <= 0.0:
				_step_cooldown = 0.38 if not Input.is_action_pressed("sprint") else 0.27
				footstep_audio.pitch_scale = randf_range(0.92, 1.08)
				footstep_audio.play()
	else:
		camera.position.y = move_toward(camera.position.y, 0.0, delta * 0.5)


func _on_entered_water() -> void:
	_water_splash_timer = 0.5
	_emit_water_splash(2.0, 2.0)


func _emit_water_splash(intensity: float, vol_db: float) -> void:
	splash_audio.volume_db = vol_db
	splash_audio.pitch_scale = randf_range(0.9, 1.1)
	splash_audio.play()

	var particles = SPLASH_PARTICLES.instantiate()
	get_tree().current_scene.add_child(particles)
	particles.global_position = Vector3(global_position.x, water_level, global_position.z)

	get_tree().call_group("sound_listeners", "on_sound_emitted", global_position, intensity, true)


func _throw_pebble() -> void:
	if pebble_count <= 0:
		return
	pebble_count -= 1
	pebbles_changed.emit(pebble_count)

	var pebble := PEBBLE_SCENE.instantiate() as RigidBody3D
	get_tree().current_scene.add_child(pebble)
	var forward := -camera.global_basis.z
	pebble.global_position = camera.global_position + forward * 0.8 + Vector3(0, -0.1, 0)
	pebble.apply_central_impulse(forward * 16.5 + Vector3(0, 4.2, 0))
