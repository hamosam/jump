extends CharacterBody3D

signal chase_state_changed(is_chasing: bool)
signal catch_started(exec_type: int)
signal kick_impacted(exec_type: int)
signal player_caught(exec_type: int)

enum State { PATROL, INVESTIGATE, CHASE, KICKING }
enum ExecutionType { ROUNDHOUSE_KICK, VOLLEYBALL_SPIKE }

@export var patrol_speed: float = 4.2
@export var investigate_speed: float = 11.0
@export var chase_speed: float = 13.5
@export var catch_distance: float = 1.75
@export var patrol_bounds_min: Vector2 = Vector2(-15.0, -72.0)
@export var patrol_bounds_max: Vector2 = Vector2(15.0, -4.0)

var state: State = State.PATROL
var active: bool = false

var _search_timer: float = 0.0
var _alert_cooldown: float = 0.0
var _anim_time: float = 0.0
var _kick_timer: float = 0.0
var _kick_impact_sent: bool = false
var _kick_base_yaw: float = 0.0
var _exec_type: ExecutionType = ExecutionType.ROUNDHOUSE_KICK
var _volleyball: MeshInstance3D = null
var _target_pos: Vector3 = Vector3.ZERO
var _stuck_timer: float = 0.0
var _last_check_pos: Vector3 = Vector3.ZERO
var _dodge_timer: float = 0.0
var _dodge_dir: Vector3 = Vector3.ZERO
var _player: Node3D = null

var _anim_player: AnimationPlayer = null
var _has_embedded_anims: bool = false
var _skeleton: Skeleton3D = null
var _bones: Dictionary = {}
var _bone_rest_rots: Dictionary = {}
var _arm_down_axes: Dictionary = {}
var _local_right_axes: Dictionary = {}

@onready var nav_agent: NavigationAgent3D = $NavigationAgent3D
@onready var visual_root: Node3D = $VisualRoot
@onready var alert_audio: AudioStreamPlayer3D = $AlertAudio

func _ready() -> void:
	_player = get_tree().get_first_node_in_group("player")
	_setup_model_animation()
	_pick_new_patrol_point()


func _setup_model_animation() -> void:
	_anim_player = _find_node_of_type(visual_root, AnimationPlayer) as AnimationPlayer
	if _anim_player and _anim_player.get_animation_list().size() > 0:
		_has_embedded_anims = true
		var anims := _anim_player.get_animation_list()
		var chosen := anims[0]
		for name in anims:
			var lower := name.to_lower()
			if "run" in lower or "chase" in lower or "walk" in lower:
				chosen = name
				break
		var anim := _anim_player.get_animation(chosen)
		if anim:
			anim.loop_mode = Animation.LOOP_LINEAR
		_anim_player.play(chosen)
		return

	_skeleton = _find_node_of_type(visual_root, Skeleton3D) as Skeleton3D
	if _skeleton:
		var bone_keys := [
			"LeftUpLeg", "RightUpLeg",
			"LeftLeg", "RightLeg",
			"LeftArm", "RightArm",
			"LeftForeArm", "RightForeArm",
			"Spine1", "Head"
		]
		for key in bone_keys:
			var idx := _find_bone_by_suffix(key)
			if idx != -1:
				_bones[key] = idx
				_bone_rest_rots[key] = _skeleton.get_bone_rest(idx).basis.get_rotation_quaternion()
				var inv_basis := _skeleton.get_bone_global_rest(idx).basis.inverse()
				_local_right_axes[key] = (inv_basis * Vector3.FORWARD).normalized()

		_compute_arm_down_axis("LeftArm", "LeftForeArm")
		_compute_arm_down_axis("RightArm", "RightForeArm")
		_apply_idle_pose()


func _find_bone_by_suffix(suffix: String) -> int:
	if not _skeleton:
		return -1
	for i in range(_skeleton.get_bone_count()):
		var bname := _skeleton.get_bone_name(i)
		if bname == suffix or bname.ends_with(":" + suffix) or bname.ends_with("_" + suffix):
			return i
	return -1


func _compute_arm_down_axis(arm_key: String, forearm_key: String) -> void:
	if not _bones.has(arm_key) or not _bones.has(forearm_key):
		return
	var arm_idx: int = _bones[arm_key]
	var fore_idx: int = _bones[forearm_key]
	var arm_pos := _skeleton.get_bone_global_rest(arm_idx).origin
	var fore_pos := _skeleton.get_bone_global_rest(fore_idx).origin
	var arm_dir := (fore_pos - arm_pos).normalized()
	if arm_dir.length() < 0.01:
		return
	var down_axis_skel := arm_dir.cross(Vector3.DOWN).normalized()
	if down_axis_skel.length() < 0.01:
		down_axis_skel = Vector3.FORWARD
	var inv_basis := _skeleton.get_bone_global_rest(arm_idx).basis.inverse()
	_arm_down_axes[arm_key] = (inv_basis * down_axis_skel).normalized()


func _apply_idle_pose() -> void:
	if _has_embedded_anims or not _skeleton or _bones.is_empty():
		return
	_set_arm_pose("LeftArm", 1.15, 0.0)
	_set_arm_pose("RightArm", 1.15, 0.0)


func _find_node_of_type(root: Node, target_type: Variant) -> Node:
	if is_instance_of(root, target_type):
		return root
	for child in root.get_children():
		var found := _find_node_of_type(child, target_type)
		if found:
			return found
	return null


func set_active(is_active: bool) -> void:
	active = is_active
	if not active:
		velocity = Vector3.ZERO
		chase_state_changed.emit(false)


func _set_nav_target(pos: Vector3) -> void:
	var raw := Vector3(pos.x, global_position.y, pos.z)
	var nav_map := nav_agent.get_navigation_map()
	if nav_map.is_valid() and NavigationServer3D.map_get_iteration_id(nav_map) > 0:
		_target_pos = NavigationServer3D.map_get_closest_point(nav_map, raw)
	else:
		_target_pos = raw
	nav_agent.target_position = _target_pos


func on_sound_emitted(pos: Vector3, intensity: float, is_player: bool) -> void:
	if not active:
		return

	_set_nav_target(pos)
	_search_timer = 3.5

	if is_player:
		if state != State.CHASE:
			_play_alert()
			chase_state_changed.emit(true)
		state = State.CHASE
	else:
		if state != State.CHASE or _search_timer < 2.8:
			if state == State.PATROL:
				_play_alert()
			state = State.INVESTIGATE
			chase_state_changed.emit(false)


func _play_alert() -> void:
	if _alert_cooldown <= 0.0:
		_alert_cooldown = 1.6
		alert_audio.pitch_scale = randf_range(0.9, 1.1)
		alert_audio.play()


func _physics_process(delta: float) -> void:
	if state == State.KICKING:
		_kick_timer += delta
		var impact_time := 0.49 if _exec_type == ExecutionType.ROUNDHOUSE_KICK else 0.56
		var end_time := 1.32 if _exec_type == ExecutionType.ROUNDHOUSE_KICK else 1.36
		if _exec_type == ExecutionType.ROUNDHOUSE_KICK:
			_update_roundhouse_kick_animation()
		else:
			_update_volleyball_spike_animation()

		if not _kick_impact_sent and _kick_timer >= impact_time:
			_kick_impact_sent = true
			if _volleyball and is_instance_valid(_volleyball):
				_volleyball.visible = false
			kick_impacted.emit(int(_exec_type))
		if _kick_timer >= end_time:
			if _volleyball and is_instance_valid(_volleyball):
				_volleyball.queue_free()
				_volleyball = null
			state = State.PATROL
			player_caught.emit(int(_exec_type))
		return

	if not active:
		return

	_alert_cooldown = max(0.0, _alert_cooldown - delta)
	_anim_time += delta

	# Check catch -> start roundhouse kick execution (only if clear line of sight!)
	if _player and is_instance_valid(_player):
		var dist_to_player := Vector2(global_position.x - _player.global_position.x, global_position.z - _player.global_position.z).length()
		var height_diff := absf(global_position.y - _player.global_position.y)
		if dist_to_player < catch_distance and height_diff < 2.5 and _has_line_of_sight_to_player():
			active = false
			velocity = Vector3.ZERO
			state = State.KICKING
			_kick_timer = 0.0
			_kick_impact_sent = false
			_exec_type = ExecutionType.ROUNDHOUSE_KICK if (randi() % 2 == 0) else ExecutionType.VOLLEYBALL_SPIKE

			# Keep otter on the side it approached from (or directly in front if overlapping)
			var dir_to_otter := Vector3(global_position.x - _player.global_position.x, 0.0, global_position.z - _player.global_position.z)
			if dir_to_otter.length() < 0.6:
				dir_to_otter = -_player.global_basis.z
				dir_to_otter.y = 0.0
			dir_to_otter = dir_to_otter.normalized()
			var exec_dist := 1.55 if _exec_type == ExecutionType.ROUNDHOUSE_KICK else 1.85
			var exec_pos := Vector3(
				_player.global_position.x + dir_to_otter.x * exec_dist,
				_player.global_position.y - 0.15,
				_player.global_position.z + dir_to_otter.z * exec_dist
			)
			var pos_tw := create_tween()
			pos_tw.tween_property(self, "global_position", exec_pos, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			_kick_base_yaw = atan2(-dir_to_otter.x, -dir_to_otter.z)
			rotation.y = _kick_base_yaw

			if _exec_type == ExecutionType.VOLLEYBALL_SPIKE:
				_spawn_volleyball()

			var eerie_light := visual_root.get_node_or_null("EerieLight") as OmniLight3D
			if eerie_light:
				eerie_light.light_energy = 3.6

			chase_state_changed.emit(false)
			catch_started.emit(int(_exec_type))
			return

	var current_speed := patrol_speed
	match state:
		State.PATROL:
			current_speed = patrol_speed
			if nav_agent.is_navigation_finished() or global_position.distance_to(_target_pos) < 1.8:
				_pick_new_patrol_point()
		State.INVESTIGATE, State.CHASE:
			current_speed = chase_speed if state == State.CHASE else investigate_speed
			_search_timer -= delta
			if _search_timer <= 0.0:
				state = State.PATROL
				chase_state_changed.emit(false)
				_pick_new_patrol_point()

	var next_pos: Vector3
	if nav_agent.is_navigation_finished():
		next_pos = _target_pos
	else:
		next_pos = nav_agent.get_next_path_position()

	var move_vec := next_pos - global_position
	move_vec.y = 0.0

	if move_vec.length() > 0.15:
		var dir := _steer_around_obstacles(move_vec.normalized())
		if _dodge_timer > 0.0:
			_dodge_timer -= delta
			dir = _dodge_dir

		velocity.x = dir.x * current_speed
		velocity.z = dir.z * current_speed

		var target_angle := atan2(dir.x, dir.z)
		rotation.y = lerp_angle(rotation.y, target_angle, 14.0 * delta)
	else:
		velocity.x = 0.0
		velocity.z = 0.0

	velocity.y = 0.0
	move_and_slide()

	# Stuck recovery: if we tried to move but barely moved in 0.4s, sidestep!
	_stuck_timer += delta
	if _stuck_timer >= 0.4:
		_stuck_timer = 0.0
		var moved := Vector2(global_position.x - _last_check_pos.x, global_position.z - _last_check_pos.z).length()
		_last_check_pos = global_position
		if velocity.length() > 0.5 and moved < 0.25:
			if state == State.PATROL:
				_pick_new_patrol_point()
			else:
				var side := Vector3(-velocity.z, 0.0, velocity.x).normalized()
				if randf() < 0.5:
					side = -side
				_dodge_dir = side
				_dodge_timer = 0.55

	_update_animation()


func _has_line_of_sight_to_player() -> bool:
	if not _player:
		return false
	var space := get_world_3d().direct_space_state
	var from_pos := global_position + Vector3(0, 1.0, 0)
	var to_pos := _player.global_position + Vector3(0, 0.9, 0)
	var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos)
	query.exclude = [get_rid(), _player.get_rid()]
	var hit := space.intersect_ray(query)
	return hit.is_empty()


func _steer_around_obstacles(desired_dir: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var origin := global_position + Vector3(0, 0.5, 0)
	var ray_len := 2.0

	var fwd_q := PhysicsRayQueryParameters3D.create(origin, origin + desired_dir * ray_len)
	fwd_q.exclude = [get_rid()]
	if _player:
		fwd_q.exclude.append(_player.get_rid())
	var fwd_hit := space.intersect_ray(fwd_q)
	if fwd_hit.is_empty():
		return desired_dir

	# Center is blocked; test left and right 55-degree feelers and pick the clearer side
	var left_dir := desired_dir.rotated(Vector3.UP, deg_to_rad(55.0))
	var right_dir := desired_dir.rotated(Vector3.UP, deg_to_rad(-55.0))

	var left_q := PhysicsRayQueryParameters3D.create(origin, origin + left_dir * (ray_len + 0.6))
	left_q.exclude = fwd_q.exclude
	var left_hit := space.intersect_ray(left_q)

	var right_q := PhysicsRayQueryParameters3D.create(origin, origin + right_dir * (ray_len + 0.6))
	right_q.exclude = fwd_q.exclude
	var right_hit := space.intersect_ray(right_q)

	if left_hit.is_empty() and not right_hit.is_empty():
		return left_dir
	if right_hit.is_empty() and not left_hit.is_empty():
		return right_dir
	if left_hit.is_empty() and right_hit.is_empty():
		# Slide along the wall normal
		var normal: Vector3 = fwd_hit.normal
		normal.y = 0.0
		var tangent := desired_dir - normal * desired_dir.dot(normal)
		if tangent.length() > 0.1:
			return tangent.normalized()
		return left_dir
	# Both blocked: turn 110 degrees to escape corner
	return desired_dir.rotated(Vector3.UP, deg_to_rad(110.0))


func _update_animation() -> void:
	var is_chasing := state == State.CHASE or state == State.INVESTIGATE
	if _has_embedded_anims and _anim_player:
		_anim_player.speed_scale = 1.45 if is_chasing else 0.75
		return

	var run_freq := 11.5 if is_chasing else 5.2
	var leg_amp := 0.72 if is_chasing else 0.35
	var arm_amp := 0.85 if is_chasing else 0.32
	var phase := _anim_time * run_freq

	if _skeleton and not _bones.is_empty():
		var swing := sin(phase)
		_set_bone_pitch("LeftUpLeg", swing * leg_amp)
		_set_bone_pitch("RightUpLeg", -swing * leg_amp)
		_set_bone_pitch("LeftLeg", max(0.0, -swing) * 0.65)
		_set_bone_pitch("RightLeg", max(0.0, swing) * 0.65)
		_set_arm_pose("LeftArm", 1.15, -swing * arm_amp)
		_set_arm_pose("RightArm", 1.15, swing * arm_amp)
		_set_bone_pitch("Spine1", 0.22 if is_chasing else 0.06)
		_set_bone_pitch("Head", -0.15 if is_chasing else 0.0)

	visual_root.position.y = abs(sin(phase)) * (0.16 if is_chasing else 0.05)


func _update_roundhouse_kick_animation() -> void:
	var spin_angle := 0.0
	var leg_lift := 0.0
	var knee_bend := 0.0
	var lean_side := 0.0
	var hop_y := 0.0

	if _kick_timer < 0.34:
		# Phase 1: Dramatic close-up coil & chamber knee
		var t := _kick_timer / 0.34
		var ease_t := t * t
		spin_angle = lerpf(0.0, -0.85, ease_t)
		leg_lift = lerpf(0.0, 0.95, ease_t)
		knee_bend = lerpf(0.0, 1.35, ease_t)
		lean_side = lerpf(0.0, -0.18, ease_t)
		hop_y = lerpf(0.0, 0.14, ease_t)
	elif _kick_timer < 0.52:
		# Phase 2: Explosive spinning roundhouse whip!
		var t := (_kick_timer - 0.34) / 0.18
		var ease_t := 1.0 - pow(1.0 - t, 3.0)
		spin_angle = lerpf(-0.85, 3.7, ease_t)
		leg_lift = lerpf(0.95, 1.65, ease_t)
		knee_bend = lerpf(1.35, 0.05, ease_t)
		lean_side = lerpf(-0.18, 0.45, ease_t)
		hop_y = sin(t * PI) * 0.38 + 0.16
	else:
		# Phase 3: Follow-through & land
		var t := clampf((_kick_timer - 0.52) / 0.80, 0.0, 1.0)
		spin_angle = lerpf(3.7, TAU, t)
		leg_lift = lerpf(1.65, 0.0, t)
		knee_bend = lerpf(0.05, 0.0, t)
		lean_side = lerpf(0.45, 0.0, t)
		hop_y = lerpf(0.16, 0.0, t)

	rotation.y = _kick_base_yaw + spin_angle
	visual_root.position.y = hop_y
	visual_root.rotation.z = lean_side

	if _skeleton and not _bones.is_empty():
		_set_bone_pitch("RightUpLeg", -leg_lift)
		_set_bone_pitch("RightLeg", knee_bend)
		_set_bone_pitch("LeftUpLeg", 0.25 * (leg_lift / 1.6))
		_set_bone_pitch("Spine1", -0.35 * (leg_lift / 1.6))
		_set_arm_pose("LeftArm", 0.65, -0.65 * (leg_lift / 1.6))
		_set_arm_pose("RightArm", 0.65, 0.55 * (leg_lift / 1.6))
		_set_bone_pitch("Head", 0.15 * (leg_lift / 1.6))


func _spawn_volleyball() -> void:
	if _volleyball and is_instance_valid(_volleyball):
		_volleyball.queue_free()
	_volleyball = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.24
	sphere.height = 0.48
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.98, 0.92, 0.42, 1.0)
	mat.emission_enabled = true
	mat.emission = Color(0.95, 0.85, 0.35, 1.0)
	mat.emission_energy_multiplier = 0.7
	mat.roughness = 0.35
	sphere.material = mat
	_volleyball.mesh = sphere
	get_tree().current_scene.add_child(_volleyball)
	_volleyball.global_position = global_position + Vector3(0, 1.2, 0)


func _update_volleyball_spike_animation() -> void:
	var hop_y := 0.0
	var spine_pitch := 0.0
	var r_arm_swing := 0.0
	var l_arm_swing := 0.0
	var knee_bend := 0.0

	if _kick_timer < 0.16:
		# Phase 1: Deep crouch + toss ball up
		var t := _kick_timer / 0.16
		hop_y = lerpf(0.0, -0.18, t)
		knee_bend = lerpf(0.0, 0.75, t)
		spine_pitch = lerpf(0.0, 0.35, t)
		r_arm_swing = lerpf(0.0, -0.6, t)
		l_arm_swing = lerpf(0.0, -1.2, t)
	elif _kick_timer < 0.44:
		# Phase 2: High leap into the air + cock spiking arm back overhead!
		var t := (_kick_timer - 0.16) / 0.28
		var ease_t := 1.0 - pow(1.0 - t, 2.0)
		hop_y = lerpf(-0.18, 0.92, ease_t)
		knee_bend = lerpf(0.75, 0.35, ease_t)
		spine_pitch = lerpf(0.35, -0.45, ease_t)
		r_arm_swing = lerpf(-0.6, -2.55, ease_t)
		l_arm_swing = lerpf(-1.2, -1.65, ease_t)
	elif _kick_timer < 0.60:
		# Phase 3: Explosive downward spike smash!
		var t := (_kick_timer - 0.44) / 0.16
		var ease_t := t * t
		hop_y = lerpf(0.92, 0.65, ease_t)
		knee_bend = lerpf(0.35, 0.1, ease_t)
		spine_pitch = lerpf(-0.45, 0.55, ease_t)
		r_arm_swing = lerpf(-2.55, 0.65, ease_t)
		l_arm_swing = lerpf(-1.65, 0.2, ease_t)
	else:
		# Phase 4: Land smoothly
		var t := clampf((_kick_timer - 0.60) / 0.76, 0.0, 1.0)
		hop_y = lerpf(0.65, 0.0, t)
		knee_bend = lerpf(0.1, 0.0, t)
		spine_pitch = lerpf(0.55, 0.0, t)
		r_arm_swing = lerpf(0.65, 0.0, t)
		l_arm_swing = lerpf(0.2, 0.0, t)

	rotation.y = _kick_base_yaw
	visual_root.position.y = hop_y
	visual_root.rotation.z = 0.0

	if _skeleton and not _bones.is_empty():
		_set_bone_pitch("LeftUpLeg", -knee_bend * 0.5)
		_set_bone_pitch("RightUpLeg", -knee_bend * 0.5)
		_set_bone_pitch("LeftLeg", knee_bend)
		_set_bone_pitch("RightLeg", knee_bend)
		_set_bone_pitch("Spine1", spine_pitch)
		_set_arm_pose("LeftArm", 1.0, l_arm_swing)
		_set_arm_pose("RightArm", 1.0, r_arm_swing)
		_set_bone_pitch("Head", -spine_pitch * 0.4)

	# Animate the volleyball from toss -> peak -> rocket straight into player's face!
	if _volleyball and is_instance_valid(_volleyball) and _volleyball.visible:
		var fwd := Vector3(sin(_kick_base_yaw), 0.0, cos(_kick_base_yaw)).normalized()
		var peak_pos := global_position + fwd * 0.65 + Vector3(0.0, 2.75, 0.0)
		if _kick_timer < 0.44:
			var t := _kick_timer / 0.44
			var start_pos := global_position + fwd * 0.4 + Vector3(0.0, 1.25, 0.0)
			var arc_y := sin(t * PI) * 0.45
			_volleyball.global_position = start_pos.lerp(peak_pos, t) + Vector3(0.0, arc_y, 0.0)
		elif _player and is_instance_valid(_player):
			var t := clampf((_kick_timer - 0.44) / 0.14, 0.0, 1.0)
			var target_face := _player.global_position + Vector3(0.0, 1.45, 0.0)
			_volleyball.global_position = peak_pos.lerp(target_face, t * t)
			_volleyball.rotate_x(0.45)


func _set_bone_pitch(bone_key: String, angle: float) -> void:
	if not _bones.has(bone_key):
		return
	var idx: int = _bones[bone_key]
	var rest_rot: Quaternion = _bone_rest_rots[bone_key]
	var axis: Vector3 = _local_right_axes.get(bone_key, Vector3.RIGHT)
	_skeleton.set_bone_pose_rotation(idx, rest_rot * Quaternion(axis, angle))


func _set_arm_pose(arm_key: String, drop_angle: float, swing_angle: float) -> void:
	if not _bones.has(arm_key):
		return
	var idx: int = _bones[arm_key]
	var rest_rot: Quaternion = _bone_rest_rots[arm_key]
	var down_axis: Vector3 = _arm_down_axes.get(arm_key, Vector3.FORWARD)
	var swing_axis: Vector3 = _local_right_axes.get(arm_key, Vector3.RIGHT)
	var q_drop := Quaternion(down_axis, drop_angle)
	var q_swing := Quaternion(swing_axis, swing_angle)
	_skeleton.set_bone_pose_rotation(idx, rest_rot * q_swing * q_drop)


func _pick_new_patrol_point() -> void:
	var pt := Vector3(
		randf_range(patrol_bounds_min.x, patrol_bounds_max.x),
		global_position.y,
		randf_range(patrol_bounds_min.y, patrol_bounds_max.y)
	)
	_set_nav_target(pt)
