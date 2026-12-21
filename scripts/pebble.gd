extends RigidBody3D

const SPLASH_PARTICLES = preload("res://scenes/splash_particles.tscn")

@export var water_level: float = 0.05

var _has_splashed: bool = false
var _life: float = 0.0

@onready var mesh: MeshInstance3D = $MeshInstance3D
@onready var col: CollisionShape3D = $CollisionShape3D
@onready var splash_audio: AudioStreamPlayer3D = $SplashAudio

func _physics_process(delta: float) -> void:
	_life += delta
	if _life > 8.0 and not _has_splashed:
		queue_free()
		return

	if not _has_splashed and global_position.y <= water_level:
		_trigger_splash(Vector3(global_position.x, water_level, global_position.z))


func trigger_water_hit(hit_pos: Vector3) -> void:
	if not _has_splashed:
		_trigger_splash(hit_pos)


func _trigger_splash(pos: Vector3) -> void:
	_has_splashed = true
	freeze = true
	mesh.visible = false
	col.set_deferred("disabled", true)

	var particles = SPLASH_PARTICLES.instantiate()
	get_tree().current_scene.add_child(particles)
	particles.global_position = pos

	splash_audio.play()
	get_tree().call_group("sound_listeners", "on_sound_emitted", pos, 1.2, false)

	await splash_audio.finished
	queue_free()
