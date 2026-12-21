extends Control

signal look_dragged(relative: Vector2)
signal jump_pressed
signal throw_pressed

@export var max_joystick_radius: float = 60.0
@export var max_look_step_px: float = 75.0

var move_vector: Vector2 = Vector2.ZERO

var _joy_touch_idx: int = -1
var _look_touch_idx: int = -1
var _last_look_pos: Vector2 = Vector2.ZERO

@onready var joy_base: Control = $JoystickBase
@onready var joy_knob: Control = $JoystickBase/JoystickKnob
@onready var jump_btn: Button = $JumpButton
@onready var throw_btn: Button = $ThrowButton

func _ready() -> void:
	jump_btn.button_down.connect(func(): jump_pressed.emit())
	throw_btn.button_down.connect(func(): throw_pressed.emit())
	_reset_knob()


func reset_inputs() -> void:
	_joy_touch_idx = -1
	_look_touch_idx = -1
	_last_look_pos = Vector2.ZERO
	move_vector = Vector2.ZERO
	_reset_knob()


func _reset_knob() -> void:
	if joy_base and joy_knob:
		joy_knob.position = (joy_base.size - joy_knob.size) * 0.5


func _to_canvas_pos(screen_pos: Vector2) -> Vector2:
	return get_global_transform_with_canvas().affine_inverse() * screen_pos


func _input(event: InputEvent) -> void:
	if not visible:
		return

	if event is InputEventScreenTouch:
		var pos := _to_canvas_pos(event.position)
		if event.pressed:
			# Ignore touches on or right around Jump / Throw buttons
			if jump_btn.get_global_rect().grow(12.0).has_point(pos) or throw_btn.get_global_rect().grow(12.0).has_point(pos):
				return

			var vp_size := get_viewport_rect().size
			if pos.x < vp_size.x * 0.42 and pos.y > vp_size.y * 0.35 and _joy_touch_idx == -1:
				_joy_touch_idx = event.index
				_update_joystick(pos)
			elif pos.x >= vp_size.x * 0.42 and _look_touch_idx == -1:
				_look_touch_idx = event.index
				_last_look_pos = pos
		else:
			if event.index == _joy_touch_idx:
				_joy_touch_idx = -1
				move_vector = Vector2.ZERO
				_reset_knob()
			elif event.index == _look_touch_idx:
				_look_touch_idx = -1

	elif event is InputEventScreenDrag:
		var pos := _to_canvas_pos(event.position)
		if event.index == _joy_touch_idx:
			_update_joystick(pos)
		elif event.index == _look_touch_idx:
			var delta := pos - _last_look_pos
			_last_look_pos = pos
			# Guard against multi-touch finger-index jumps or OS drag spikes
			if delta.length() > max_look_step_px:
				delta = delta.normalized() * max_look_step_px
			look_dragged.emit(delta)


func _update_joystick(touch_pos: Vector2) -> void:
	var base_center := joy_base.global_position + joy_base.size * 0.5
	var delta := touch_pos - base_center
	if delta.length() > max_joystick_radius:
		delta = delta.normalized() * max_joystick_radius
	move_vector = delta / max_joystick_radius
	joy_knob.position = (joy_base.size - joy_knob.size) * 0.5 + delta
