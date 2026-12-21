extends Area3D

@export var amount: int = 2
var _time: float = 0.0
var _base_y: float = 0.0

func _ready() -> void:
	_base_y = position.y
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	_time += delta
	rotate_y(delta * 1.8)
	position.y = _base_y + sin(_time * 2.8) * 0.12


func _on_body_entered(body: Node3D) -> void:
	if body.is_in_group("player") and body.has_method("add_pebbles"):
		body.add_pebbles(amount)
		queue_free()
