extends AnimatableBody3D

@export var shake_duration: float = 0.55
@export var sink_depth: float = 1.8
@export var reset_delay: float = 3.5

var _triggered: bool = false
var _base_pos: Vector3
var _timer: float = 0.0

@onready var trigger_area: Area3D = $TriggerArea
@onready var mesh: MeshInstance3D = $MeshInstance3D

func _ready() -> void:
	_base_pos = position
	trigger_area.body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node3D) -> void:
	if _triggered or not body.is_in_group("player"):
		return
	_triggered = true
	_run_sink_sequence()


func _run_sink_sequence() -> void:
	# Shake warning
	var elapsed := 0.0
	while elapsed < shake_duration:
		var dt := get_process_delta_time()
		elapsed += dt
		mesh.position.x = randf_range(-0.07, 0.07)
		mesh.position.z = randf_range(-0.07, 0.07)
		await get_tree().process_frame
	mesh.position = Vector3.ZERO

	# Sink into the water
	var tween := create_tween()
	tween.tween_property(self, "position:y", _base_pos.y - sink_depth, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await tween.finished

	await get_tree().create_timer(reset_delay).timeout

	# Rise back up
	var reset_tween := create_tween()
	reset_tween.tween_property(self, "position:y", _base_pos.y, 0.7).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	await reset_tween.finished
	_triggered = false
