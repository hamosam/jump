class_name StageGenerator
extends RefCounted

enum MapMode { POOLROOMS, ICE_SLIDE, DARK_FLASHLIGHT }

const SINKING_TILE_SCENE = preload("res://scenes/sinking_tile.tscn")
const MOVING_TILE_SCENE = preload("res://scenes/moving_tile.tscn")
const PEBBLE_PICKUP_SCENE = preload("res://scenes/pebble_pickup.tscn")
const MONSTER_SCENE = preload("res://scenes/monster.tscn")

const TILE_ALBEDO = preload("res://assets/textures/tile_beige_albedo.png")
const TILE_ICE_ALBEDO = preload("res://assets/textures/tile_ice_albedo.png")
const TILE_NORMAL = preload("res://assets/textures/tile_beige_normal.png")

static func get_stage_config(stage: int) -> Dictionary:
	var s := maxi(stage, 1)
	if s <= 10:
		return {
			"stage": s,
			"steps": mini(18, 10 + s), # 11 steps in Stage 1 -> capped at 18 so exit stays inside WallFront (-140)
			"tile_size": lerpf(2.5, 1.65, (s - 1) / 9.0),
			"step_z_gap": lerpf(5.0, 5.9, (s - 1) / 9.0),
			"lateral_range": lerpf(2.2, 3.8, (s - 1) / 9.0),
			"sinking_chance": clampf((s - 1) * 0.055, 0.0, 0.42),
			"moving_chance": clampf((s - 2) * 0.045, 0.0, 0.28),
			"moving_speed": lerpf(1.3, 2.5, (s - 1) / 9.0),
			"water_gap_length": lerpf(7.0, 9.0, (s - 1) / 9.0),
			"water_gaps_count": 0 if s == 1 else (1 if s <= 7 else 2),
			"fog_density": lerpf(0.030, 0.056, (s - 1) / 9.0),
			"time_limit": 105.0 + s * 6.0,
			"monster_count": 2 if s >= 8 else 1,
			"patrol_speed": lerpf(3.6, 5.4, (s - 1) / 9.0),
			"investigate_speed": lerpf(10.0, 13.5, (s - 1) / 9.0),
			"chase_speed": lerpf(12.0, 16.5, (s - 1) / 9.0),
			"starting_pebbles": 6 if s <= 3 else (5 if s <= 7 else 4),
			"pillar_count": 4 + int(s * 0.6),
			"battery_drain": lerpf(2.4, 4.6, (s - 1) / 9.0),
		}

	# Endless Mode (Stage 11+)
	var extra := s - 10
	return {
		"stage": s,
		"steps": 18, # Capped at 18 so exit always stays inside WallFront (-140)
		"tile_size": maxf(1.45, 1.65 - extra * 0.025),
		"step_z_gap": minf(6.1, 5.9 + extra * 0.03),
		"lateral_range": minf(4.4, 3.8 + extra * 0.1),
		"sinking_chance": minf(0.56, 0.42 + extra * 0.02),
		"moving_chance": minf(0.35, 0.28 + extra * 0.015),
		"moving_speed": minf(3.4, 2.5 + extra * 0.12),
		"water_gap_length": minf(9.8, 9.0 + extra * 0.12),
		"water_gaps_count": 2,
		"fog_density": minf(0.068, 0.056 + extra * 0.002),
		"time_limit": 165.0 + minf(extra * 3.0, 30.0),
		"monster_count": 3 if s >= 15 else 2,
		"patrol_speed": minf(7.5, 5.4 + extra * 0.2),
		"investigate_speed": minf(16.5, 13.5 + extra * 0.3),
		"chase_speed": minf(20.0, 16.5 + extra * 0.35),
		"starting_pebbles": 3 if s >= 15 else 4,
		"pillar_count": 10,
		"battery_drain": minf(6.2, 4.6 + extra * 0.25),
	}


static func build_stage(
	stage: int,
	map_mode: int,
	platforms_root: Node3D,
	pickups_root: Node3D,
	pillars_root: Node3D,
	monsters_root: Node3D,
	exit_area: Area3D,
	world_env: WorldEnvironment,
	water_surface: MeshInstance3D,
	dir_light: DirectionalLight3D,
	room_floor_mesh: MeshInstance3D
) -> Dictionary:
	var cfg := get_stage_config(stage)
	_clear_children(platforms_root)
	_clear_children(pickups_root)
	_clear_children(pillars_root)
	_clear_children(monsters_root)

	var tile_mat := StandardMaterial3D.new()
	tile_mat.normal_enabled = true
	tile_mat.normal_texture = TILE_NORMAL
	tile_mat.uv1_triplanar = true
	tile_mat.uv1_world_triplanar = true

	_apply_map_theme(map_mode, cfg.fog_density, tile_mat, world_env, water_surface, dir_light, room_floor_mesh)

	var rng := RandomNumberGenerator.new()
	rng.seed = stage * 7919 + map_mode * 313 + 123

	# Start platform
	_create_static_tile(platforms_root, Vector3(0.0, -0.2, 4.0), Vector3(6.5, 1.4, 5.5), tile_mat)

	var cur_x := 0.0
	var cur_z := -2.0
	var tile_size: float = cfg.tile_size
	var steps: int = cfg.steps

	# Choose evenly spaced indices where the player MUST wade through water!
	var water_gap_indices: Array[int] = []
	var gaps_count: int = cfg.water_gaps_count
	for g in range(gaps_count):
		var idx := int(lerpf(3.0, float(steps - 2), float(g + 1) / float(gaps_count + 1)))
		water_gap_indices.append(idx)

	for i in range(steps):
		if i in water_gap_indices:
			# Place a safe dock with pebbles right before the forced water crossing
			_create_static_tile(platforms_root, Vector3(cur_x, -0.2, cur_z), Vector3(3.6, 1.4, 3.6), tile_mat)
			var pickup := PEBBLE_PICKUP_SCENE.instantiate() as Area3D
			pickups_root.add_child(pickup)
			pickup.position = Vector3(cur_x, 1.15, cur_z)
			# Leave a wide open water gap (must wade/sprint through water!)
			cur_z -= cfg.water_gap_length
			cur_x = clampf(cur_x + rng.randf_range(-3.0, 3.0), -5.0, 5.0)
			# Landing dock after water crossing
			_create_static_tile(platforms_root, Vector3(cur_x, -0.2, cur_z), Vector3(3.6, 1.4, 3.6), tile_mat)
			cur_z -= cfg.step_z_gap
			continue

		var roll := rng.randf()
		if roll < cfg.moving_chance:
			var move_tile := MOVING_TILE_SCENE.instantiate() as AnimatableBody3D
			platforms_root.add_child(move_tile)
			var span := rng.randf_range(3.8, 5.8)
			var dir_sign := 1.0 if rng.randf() < 0.5 else -1.0
			move_tile.position = Vector3(clampf(cur_x - dir_sign * span * 0.5, -5.5, 5.5), 0.25, cur_z)
			move_tile.move_offset = Vector3(dir_sign * span, 0.0, 0.0)
			move_tile.speed = cfg.moving_speed
			move_tile.phase_offset = rng.randf_range(0.0, TAU)
		elif roll < cfg.moving_chance + cfg.sinking_chance:
			var sink_tile := SINKING_TILE_SCENE.instantiate() as AnimatableBody3D
			platforms_root.add_child(sink_tile)
			sink_tile.position = Vector3(cur_x, 0.25, cur_z)
			var s_factor := tile_size / 2.4
			sink_tile.scale = Vector3(s_factor, 1.0, s_factor)
			sink_tile.shake_duration = lerpf(0.65, 0.38, (stage - 1) / 9.0)
		else:
			_create_static_tile(platforms_root, Vector3(cur_x, -0.2, cur_z), Vector3(tile_size, 1.4, tile_size), tile_mat)
			if i == 1 or (i % 5 == 0 and rng.randf() < 0.6):
				var p := PEBBLE_PICKUP_SCENE.instantiate() as Area3D
				pickups_root.add_child(p)
				p.position = Vector3(cur_x, 1.15, cur_z)

		var next_dx := rng.randf_range(-cfg.lateral_range, cfg.lateral_range)
		cur_x = clampf(cur_x + next_dx, -5.5, 5.5)
		cur_z -= cfg.step_z_gap

	# Exit platform & portal
	var exit_z := cur_z - 2.0
	_create_static_tile(platforms_root, Vector3(0.0, -0.2, exit_z), Vector3(6.5, 1.4, 5.5), tile_mat)
	exit_area.position = Vector3(0.0, 2.3, exit_z - 1.8)

	# Giant Poolrooms Pillars tucked near the sides of the tighter 22m poolroom
	var pillar_count: int = cfg.pillar_count
	for p_idx in range(pillar_count):
		var pz := lerpf(-8.0, exit_z + 6.0, float(p_idx) / maxf(1.0, float(pillar_count - 1)))
		var side := -1.0 if p_idx % 2 == 0 else 1.0
		var px := side * rng.randf_range(6.8, 8.2)
		_create_pillar(pillars_root, Vector3(px, 6.0, pz), tile_mat)

	# Spawn Monsters
	var m_count: int = cfg.monster_count
	var spawned_monsters: Array = []
	for m_idx in range(m_count):
		var m := MONSTER_SCENE.instantiate() as CharacterBody3D
		monsters_root.add_child(m)
		var mx := -6.5 if (m_idx % 2 == 0) else 6.5
		var t_z := float(m_idx + 1) / float(m_count + 1)
		var mz := lerpf(-12.0, exit_z + 8.0, t_z)
		m.position = Vector3(mx, -0.6, mz)
		m.patrol_speed = cfg.patrol_speed
		m.investigate_speed = cfg.investigate_speed
		m.chase_speed = cfg.chase_speed
		m.patrol_bounds_min = Vector2(-8.8, exit_z + 3.0)
		m.patrol_bounds_max = Vector2(8.8, -3.0)
		if map_mode == MapMode.DARK_FLASHLIGHT:
			var eerie := m.get_node_or_null("VisualRoot/EerieLight") as OmniLight3D
			if eerie:
				eerie.light_energy = 0.0
		spawned_monsters.append(m)

	cfg["monsters"] = spawned_monsters
	return cfg


static func _apply_map_theme(
	map_mode: int,
	fog_density: float,
	tile_mat: StandardMaterial3D,
	world_env: WorldEnvironment,
	water_surface: MeshInstance3D,
	dir_light: DirectionalLight3D,
	room_floor_mesh: MeshInstance3D
) -> void:
	var env: Environment = world_env.environment if world_env else null
	var water_mat: ShaderMaterial = null
	if water_surface and water_surface.mesh:
		water_mat = water_surface.mesh.surface_get_material(0) as ShaderMaterial
	var room_mat: StandardMaterial3D = null
	if room_floor_mesh and room_floor_mesh.mesh:
		room_mat = room_floor_mesh.mesh.surface_get_material(0) as StandardMaterial3D

	if map_mode == MapMode.ICE_SLIDE:
		tile_mat.albedo_texture = TILE_ICE_ALBEDO
		tile_mat.albedo_color = Color(0.92, 0.98, 1.0, 1.0)
		tile_mat.roughness = 0.08
		if room_mat:
			room_mat.albedo_texture = TILE_ICE_ALBEDO
			room_mat.albedo_color = Color(0.92, 0.98, 1.0, 1.0)
			room_mat.roughness = 0.12
		if water_mat:
			water_mat.set_shader_parameter("shallow_color", Color(0.24, 0.68, 0.88, 0.84))
			water_mat.set_shader_parameter("deep_color", Color(0.06, 0.22, 0.44, 0.95))
		if env:
			env.background_color = Color(0.66, 0.82, 0.94, 1.0)
			env.ambient_light_color = Color(0.65, 0.80, 0.95, 1.0)
			env.ambient_light_energy = 0.9
			env.fog_light_color = Color(0.72, 0.86, 0.96, 1.0)
			env.fog_density = fog_density
		if dir_light:
			dir_light.light_color = Color(0.88, 0.95, 1.0, 1.0)
			dir_light.light_energy = 1.2
	elif map_mode == MapMode.DARK_FLASHLIGHT:
		tile_mat.albedo_texture = TILE_ALBEDO
		tile_mat.albedo_color = Color(0.65, 0.70, 0.68, 1.0)
		tile_mat.roughness = 0.42
		if room_mat:
			room_mat.albedo_texture = TILE_ALBEDO
			room_mat.albedo_color = Color(0.65, 0.70, 0.68, 1.0)
			room_mat.roughness = 0.42
		if water_mat:
			water_mat.set_shader_parameter("shallow_color", Color(0.04, 0.14, 0.12, 0.92))
			water_mat.set_shader_parameter("deep_color", Color(0.01, 0.04, 0.04, 0.98))
		if env:
			env.background_color = Color(0.01, 0.02, 0.02, 1.0)
			env.ambient_light_color = Color(0.12, 0.16, 0.15, 1.0)
			env.ambient_light_energy = 0.14
			env.fog_light_color = Color(0.02, 0.04, 0.04, 1.0)
			env.fog_density = minf(fog_density + 0.015, 0.075)
		if dir_light:
			dir_light.light_color = Color(0.4, 0.5, 0.55, 1.0)
			dir_light.light_energy = 0.06
	else:
		tile_mat.albedo_texture = TILE_ALBEDO
		tile_mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		tile_mat.roughness = 0.35
		if room_mat:
			room_mat.albedo_texture = TILE_ALBEDO
			room_mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
			room_mat.roughness = 0.35
		if water_mat:
			water_mat.set_shader_parameter("shallow_color", Color(0.18, 0.56, 0.43, 0.84))
			water_mat.set_shader_parameter("deep_color", Color(0.06, 0.25, 0.20, 0.94))
		if env:
			env.background_color = Color(0.68, 0.72, 0.62, 1.0)
			env.ambient_light_color = Color(0.65, 0.70, 0.60, 1.0)
			env.ambient_light_energy = 0.8
			env.fog_light_color = Color(0.72, 0.76, 0.64, 1.0)
			env.fog_density = fog_density
		if dir_light:
			dir_light.light_color = Color(0.95, 0.96, 0.88, 1.0)
			dir_light.light_energy = 1.1


static func _clear_children(node: Node) -> void:
	for c in node.get_children():
		c.queue_free()


static func _create_static_tile(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.add_to_group("nav_geo")

	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	box.material = mat
	mesh_inst.mesh = box
	body.add_child(mesh_inst)

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)

	parent.add_child(body)


static func _create_pillar(parent: Node3D, pos: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.add_to_group("nav_geo")

	var mesh_inst := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.9
	cyl.bottom_radius = 1.9
	cyl.height = 14.0
	cyl.radial_segments = 20
	cyl.material = mat
	mesh_inst.mesh = cyl
	body.add_child(mesh_inst)

	var col := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 1.9
	shape.height = 14.0
	col.shape = shape
	body.add_child(col)

	parent.add_child(body)
