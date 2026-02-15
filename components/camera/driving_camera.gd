extends Camera2D

@export_group("Target")
@export var target_path: NodePath

@export_group("Follow")
@export var base_offset: Vector2 = Vector2.ZERO
@export var follow_smoothing: float = 6.0

@export_group("Directional Look Ahead")
@export var look_ahead_distance: float = 220.0
@export var speed_for_full_look_ahead: float = 600.0
@export var look_ahead_smoothing: float = 8.0
@export var min_speed_for_look_ahead: float = 10.0

var _target: Node2D
var _smoothed_look_ahead: Vector2 = Vector2.ZERO

func _ready() -> void:
	# Keep camera transform independent from the car transform so we can smooth it.
	top_level = true
	ignore_rotation = true
	position_smoothing_enabled = false
	make_current()

	_target = _resolve_target()
	if _target:
		global_position = _target.global_position + base_offset

func _physics_process(delta: float) -> void:
	if not _target or not is_instance_valid(_target):
		_target = _resolve_target()
		if not _target:
			return

	var target_look_ahead := _compute_target_look_ahead()
	var look_alpha := 1.0 - exp(-look_ahead_smoothing * delta)
	_smoothed_look_ahead = _smoothed_look_ahead.lerp(target_look_ahead, look_alpha)

	var desired_position := _target.global_position + base_offset + _smoothed_look_ahead
	var follow_alpha := 1.0 - exp(-follow_smoothing * delta)
	global_position = global_position.lerp(desired_position, follow_alpha)

func _resolve_target() -> Node2D:
	if target_path != NodePath():
		var explicit_target := get_node_or_null(target_path)
		if explicit_target is Node2D:
			return explicit_target

	if get_parent() is Node2D:
		return get_parent() as Node2D

	return null

func _compute_target_look_ahead() -> Vector2:
	if not _target:
		return Vector2.ZERO

	var target_body := _target as RigidBody2D
	if not target_body:
		return Vector2.ZERO

	var forward := Vector2.UP.rotated(target_body.global_rotation)
	var signed_speed := target_body.linear_velocity.dot(forward)

	if absf(signed_speed) < min_speed_for_look_ahead:
		return Vector2.ZERO

	var speed_ratio := clampf(signed_speed / speed_for_full_look_ahead, -1.0, 1.0)
	return forward * (look_ahead_distance * speed_ratio)
