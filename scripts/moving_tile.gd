extends AnimatableBody3D

@export var move_offset: Vector3 = Vector3(5.0, 0.0, 0.0)
@export var speed: float = 1.4
@export var phase_offset: float = 0.0

var _start_pos: Vector3
var _time: float = 0.0

func _ready() -> void:
	_start_pos = position
	_time = phase_offset


func _physics_process(delta: float) -> void:
	_time += delta * speed
	var t := (sin(_time) + 1.0) * 0.5
	position = _start_pos + move_offset * t
