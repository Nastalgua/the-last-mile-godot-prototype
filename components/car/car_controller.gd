extends RigidBody2D

@export_group("Wheel Nodes")
@export var front_left_wheel: Marker2D
@export var front_right_wheel: Marker2D
@export var rear_left_wheel: Marker2D
@export var rear_right_wheel: Marker2D

@export_group("Acceleration (Per Wheel)")
@export var acceleration_curve: Curve # Force vs throttle input
@export var max_acceleration_force: float = 6000.0 # Force per wheel
@export var brake_force: float = 2000.0 # Force per wheel
@export var reverse_force: float = 3000.0 # Force per wheel

@export_group("Steering")
@export var steering_angle: float = 36.0 # Max steering angle in degrees
@export var steering_speed: float = 24.0 # How fast the wheels turn

@export_group("Traction (Per Wheel)")
@export var front_traction_curve: Curve
@export var rear_traction_curve: Curve
@export var tire_mass: float = 5.0 # Mass per tire for force calculation
@export var max_lateral_force: float = 1000.0 # Max lateral force per wheel (prevents instability)
@export var rear_lateral_force_multiplier: float = 0.62 # Rear gets less side grip than front

@export_group("Damping (Friction)")
@export var linear_damping: float = 1.6 # How quickly car slows down when coasting
@export var angular_damping: float = 2.2 # How quickly rotation slows down

@export_group("Wheel Trails")
@export var enable_wheel_trails: bool = true
@export var trail_texture: Texture2D = preload("res://assets/skidmark_short_2.png")
@export var spawn_front_axle_trails: bool = false
@export var spawn_rear_axle_trails: bool = true
@export var trail_min_speed: float = 5.0
@export var skid_lateral_velocity_threshold: float = 25.0
@export var skid_slip_ratio_threshold: float = 0.18
@export var trail_spacing: float = 3.0
@export var trail_spacing_texture_factor: float = 0.35
@export var trail_lifetime: float = 3.0
@export var trail_opacity: float = 1.0
@export var trail_scale: float = 1.0
@export var trail_rotation_offset_degrees: float = 0.0
@export var trail_z_index: int = 0

@export_group("Debug Visualization")
@export var show_debug_vectors: bool = false
@export var vector_length: float = 50.0
@export var show_velocity: bool = false

var current_steering: float = 0.0 # Current steering angle (-1 to 1)
var controls_enabled: bool = true
var touch_left_pressed: bool = false
var touch_right_pressed: bool = false
var reverse_drive_active: bool = false
var wheel_markers: Array[Marker2D] = []
var debug_wheel_data: Array[Dictionary] = []
var trail_layer: Node2D
var wheel_last_trail_positions: Array[Vector2] = []
var wheel_has_trail_positions: Array[bool] = []
var wheel_is_skidding: Array[bool] = []
var trail_layer_attach_queued: bool = false

func _ready() -> void:
	add_to_group("player_vehicle")
	linear_damp = linear_damping
	angular_damp = angular_damping
	
	if not front_left_wheel:
		front_left_wheel = get_node_or_null("TopLeftWheel")
	if not front_right_wheel:
		front_right_wheel = get_node_or_null("TopRightWheel")
	if not rear_left_wheel:
		rear_left_wheel = get_node_or_null("BottomLeftWheel")
	if not rear_right_wheel:
		rear_right_wheel = get_node_or_null("BottomRightWheel")
	
	wheel_markers = [
		front_left_wheel,
		front_right_wheel,
		rear_left_wheel,
		rear_right_wheel
	]
	
	if not acceleration_curve:
		acceleration_curve = Curve.new()
		acceleration_curve.add_point(Vector2(0.0, 0.0))
		acceleration_curve.add_point(Vector2(0.5, 0.6))
		acceleration_curve.add_point(Vector2(1.0, 1.0))
	
	if not front_traction_curve:
		front_traction_curve = _create_front_traction_curve()
	if not rear_traction_curve:
		rear_traction_curve = _create_rear_traction_curve()
	
	debug_wheel_data.resize(wheel_markers.size())
	for i in debug_wheel_data.size():
		debug_wheel_data[i] = {}
	
	wheel_last_trail_positions.resize(wheel_markers.size())
	wheel_has_trail_positions.resize(wheel_markers.size())
	wheel_is_skidding.resize(wheel_markers.size())
	for i in wheel_markers.size():
		wheel_has_trail_positions[i] = false
		wheel_is_skidding[i] = false
	
	_ensure_trail_layer()

func _physics_process(delta: float) -> void:
	var throttle := 0.0
	var steer_input := 0.0
	if controls_enabled:
		var drive_input := _get_drive_input()
		throttle = drive_input["throttle"]
		steer_input = drive_input["steer"]
	
	if controls_enabled:
		var steering_lerp_speed = steering_speed if abs(steer_input) > 0.01 else steering_speed * 3.0
		current_steering = lerp(current_steering, steer_input, steering_lerp_speed * delta)
		
		if abs(current_steering) < 0.01:
			current_steering = 0.0
	
	for i in wheel_markers.size():
		var wheel = wheel_markers[i]
		if wheel:
			var is_front_wheel = (i < 2)
			apply_tire_forces(wheel, throttle, is_front_wheel, delta, i)
	
	_update_wheel_trails()
	
	if show_debug_vectors:
		queue_redraw()

func set_controls_enabled(enabled: bool) -> void:
	controls_enabled = enabled
	if not enabled:
		reverse_drive_active = false

func set_touch_controls(left_pressed: bool, right_pressed: bool) -> void:
	touch_left_pressed = left_pressed
	touch_right_pressed = right_pressed

func clear_touch_controls() -> void:
	touch_left_pressed = false
	touch_right_pressed = false
	reverse_drive_active = false

func _get_drive_input() -> Dictionary:
	# Optional desktop/manual throttle override for editor testing.
	var manual_throttle := Input.get_axis("ui_down", "ui_up")
	if absf(manual_throttle) > 0.0:
		return {
			"throttle": manual_throttle,
			"steer": _get_steer_input()
		}

	var left_pressed := touch_left_pressed or Input.is_action_pressed("ui_left") or Input.is_physical_key_pressed(Key.KEY_A)
	var right_pressed := touch_right_pressed or Input.is_action_pressed("ui_right") or Input.is_physical_key_pressed(Key.KEY_D)
	var steer_value := 0.0
	if left_pressed != right_pressed:
		steer_value = -1.0 if left_pressed else 1.0

	if not left_pressed and not right_pressed:
		reverse_drive_active = false
		return {
			"throttle": 1.0,
			"steer": 0.0
		}

	if left_pressed and right_pressed:
		var forward_speed := linear_velocity.dot(transform.y)
		if forward_speed <= 2.0:
			reverse_drive_active = true
		return {
			"throttle": -1.0,
			"steer": 0.0
		}

	if reverse_drive_active:
		return {
			"throttle": -1.0,
			"steer": steer_value
		}

	return {
		"throttle": 1.0,
		"steer": steer_value
	}

func _get_throttle_input() -> float:
	var action_axis := Input.get_axis("ui_down", "ui_up")
	if absf(action_axis) > 0.0:
		return action_axis

	var forward := Input.is_physical_key_pressed(Key.KEY_W)
	var backward := Input.is_physical_key_pressed(Key.KEY_S)
	return float(forward) - float(backward)

func _get_steer_input() -> float:
	var action_axis := Input.get_axis("ui_left", "ui_right")
	if absf(action_axis) > 0.0:
		return action_axis

	var left := Input.is_physical_key_pressed(Key.KEY_A)
	var right := Input.is_physical_key_pressed(Key.KEY_D)
	return float(right) - float(left)

func _exit_tree() -> void:
	if is_instance_valid(trail_layer):
		trail_layer.queue_free()

func apply_tire_forces(wheel_marker: Marker2D, throttle: float, is_front: bool, _delta: float, wheel_index: int) -> void:
	var local_wheel_pos = wheel_marker.position
	var local_wheel_rotation = wheel_marker.rotation
	var local_wheel_scale = wheel_marker.scale
	var world_wheel_pos = global_position + local_wheel_pos.rotated(rotation)
	
	var wheel_angle = rotation + local_wheel_rotation
	
	if is_front:
		wheel_angle += deg_to_rad(current_steering * steering_angle)
	
	var tire_forward = Vector2(0, 1).rotated(wheel_angle)
	var tire_lateral = Vector2(1, 0).rotated(wheel_angle)
	
	tire_lateral *= local_wheel_scale.x
	
	# Convert world-space vectors to local space for drawing
	var local_forward = tire_forward.rotated(-rotation)
	var local_lateral = tire_lateral.rotated(-rotation)
	
	debug_wheel_data[wheel_index] = {
		"position": local_wheel_pos,
		"forward": local_forward,
		"lateral": local_lateral
	}
	
	var tire_velocity = get_velocity_at_position(world_wheel_pos)
	
	var speed = tire_velocity.length()
	var forward_velocity = tire_velocity.dot(tire_forward)
	var lateral_velocity = tire_velocity.dot(tire_lateral)
	var slip_ratio = 0.0
	if speed > 0.1:
		slip_ratio = abs(lateral_velocity) / speed
		slip_ratio = clamp(slip_ratio, 0.0, 1.0)
	
	wheel_is_skidding[wheel_index] = _is_wheel_skidding(speed, lateral_velocity, slip_ratio)
  
	# === Y-AXIS: ACCELERATION/BRAKING FORCE ===
	# Forces are per-wheel, applied directly
	var acceleration_force = Vector2.ZERO
	if throttle > 0:
		var force_magnitude = acceleration_curve.sample(throttle) * max_acceleration_force
		acceleration_force = tire_forward * force_magnitude
	elif throttle < 0:
		if forward_velocity > 1.0:
			acceleration_force = - tire_forward * brake_force
		else:
			var force_magnitude = acceleration_curve.sample(-throttle) * reverse_force
			acceleration_force = - tire_forward * force_magnitude
	
  
	# === X-AXIS: TRACTION/STEERING FORCE ===
	var steering_vel = lateral_velocity
	
	# Add deadzone to prevent tiny asymmetries from causing drift
	var traction_force = Vector2.ZERO
	if abs(steering_vel) > 0.5: # Only apply traction if lateral velocity is significant
		# Calculate slip ratio (how much the tire is sliding laterally)
		var traction_curve = front_traction_curve if is_front else rear_traction_curve
		var grip_factor = traction_curve.sample(slip_ratio) if traction_curve else 1.0

		var desired_vel_change = - steering_vel * grip_factor
		
		var desired_accel = desired_vel_change / get_physics_process_delta_time()
		
		# Calculate traction force and clamp it to prevent instability
		var traction_force_magnitude = desired_accel * tire_mass
		var lateral_force_limit = max_lateral_force if is_front else max_lateral_force * rear_lateral_force_multiplier
		traction_force_magnitude = clamp(traction_force_magnitude, -lateral_force_limit, lateral_force_limit)
		traction_force = tire_lateral * traction_force_magnitude
	
	var total_force = acceleration_force + traction_force
	apply_force(total_force, world_wheel_pos - global_position)

func _update_wheel_trails() -> void:
	if not enable_wheel_trails or not trail_texture:
		return
	
	_ensure_trail_layer()
	if not is_instance_valid(trail_layer):
		return
	
	trail_layer.z_index = trail_z_index
	var effective_spacing = _get_effective_trail_spacing()
	for i in wheel_markers.size():
		var wheel = wheel_markers[i]
		if not wheel or not _is_trail_enabled_for_wheel(i):
			wheel_has_trail_positions[i] = false
			continue
		_update_wheel_trail(i, wheel, effective_spacing)

func _update_wheel_trail(wheel_index: int, wheel: Marker2D, effective_spacing: float) -> void:
	var wheel_pos = global_position + wheel.position.rotated(rotation)
	var wheel_angle = rotation + wheel.rotation
	if wheel_index < 2:
		wheel_angle += deg_to_rad(current_steering * steering_angle)
	
	var wheel_velocity = get_velocity_at_position(wheel_pos)
	if wheel_velocity.length() < trail_min_speed or not wheel_is_skidding[wheel_index]:
		wheel_has_trail_positions[wheel_index] = false
		return
	
	if not wheel_has_trail_positions[wheel_index]:
		wheel_last_trail_positions[wheel_index] = wheel_pos
		wheel_has_trail_positions[wheel_index] = true
		return
	
	var from_pos = wheel_last_trail_positions[wheel_index]
	var segment = wheel_pos - from_pos
	var segment_length = segment.length()
	if segment_length < effective_spacing:
		return
	
	var direction = segment / segment_length
	var spawn_pos = from_pos
	while segment_length >= effective_spacing:
		spawn_pos += direction * effective_spacing
		_spawn_wheel_trail(spawn_pos, wheel_angle, wheel.scale.x < 0.0)
		segment_length -= effective_spacing
	
	wheel_last_trail_positions[wheel_index] = spawn_pos

func _is_trail_enabled_for_wheel(wheel_index: int) -> bool:
	return spawn_front_axle_trails if wheel_index < 2 else spawn_rear_axle_trails

func _get_effective_trail_spacing() -> float:
	var texture_spacing = 0.0
	if trail_texture:
		texture_spacing = float(trail_texture.get_height()) * trail_scale * max(trail_spacing_texture_factor, 0.0)
	return max(trail_spacing, texture_spacing, 0.5)

func _is_wheel_skidding(speed: float, lateral_velocity: float, slip_ratio: float) -> bool:
	if speed < trail_min_speed:
		return false
	return abs(lateral_velocity) >= skid_lateral_velocity_threshold and slip_ratio >= skid_slip_ratio_threshold

func _spawn_wheel_trail(world_pos: Vector2, wheel_angle: float, flip_horizontally: bool) -> void:
	var sprite = Sprite2D.new()
	sprite.texture = trail_texture
	sprite.global_position = world_pos
	sprite.global_rotation = wheel_angle + deg_to_rad(trail_rotation_offset_degrees)
	sprite.scale = Vector2.ONE * trail_scale
	sprite.flip_h = flip_horizontally
	sprite.z_index = trail_z_index
	sprite.z_as_relative = true
	sprite.modulate = Color(1.0, 1.0, 1.0, clamp(trail_opacity, 0.0, 1.0))
	trail_layer.add_child(sprite)
	
	var tween = sprite.create_tween()
	tween.tween_property(sprite, "modulate:a", 0.0, max(trail_lifetime, 0.01))
	tween.tween_callback(sprite.queue_free)

func _ensure_trail_layer() -> void:
	if is_instance_valid(trail_layer):
		return
	if trail_layer_attach_queued:
		return
	
	var parent_node = get_parent()
	if not parent_node:
		return
	
	trail_layer_attach_queued = true
	call_deferred("_attach_trail_layer_deferred")

func _attach_trail_layer_deferred() -> void:
	trail_layer_attach_queued = false
	if is_instance_valid(trail_layer):
		return
	
	var parent_node = get_parent()
	if not parent_node:
		return
	
	trail_layer = Node2D.new()
	trail_layer.name = "WheelTrailLayer_%s" % str(get_instance_id())
	var current_scene = get_tree().current_scene
	if current_scene:
		current_scene.add_child(trail_layer)
	else:
		parent_node.add_child(trail_layer)
	trail_layer.top_level = false
	trail_layer.position = Vector2.ZERO
	trail_layer.z_index = trail_z_index
	trail_layer.z_as_relative = false

func get_velocity_at_position(world_pos: Vector2) -> Vector2:
	var offset = world_pos - global_position
	var tangential_velocity = Vector2(-offset.y, offset.x) * angular_velocity
	return linear_velocity + tangential_velocity

func _create_front_traction_curve() -> Curve:
	var curve = Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(0.15, 0.95))
	curve.add_point(Vector2(0.3, 0.7))
	curve.add_point(Vector2(0.5, 0.4))
	curve.add_point(Vector2(1.0, 0.2))
	return curve

func _create_rear_traction_curve() -> Curve:
	var curve = Curve.new()
	curve.add_point(Vector2(0.0, 0.82))
	curve.add_point(Vector2(0.15, 0.60))
	curve.add_point(Vector2(0.3, 0.38))
	curve.add_point(Vector2(0.5, 0.18))
	curve.add_point(Vector2(1.0, 0.08))
	return curve

func _draw() -> void:
	if not show_debug_vectors:
		return
	
	if show_debug_vectors:
		# Draw speed text (stays horizontal, doesn't rotate with car)
		if show_velocity:
			var speed = linear_velocity.length()
			var speed_text = "Speed: %.1f" % speed
			draw_set_transform_matrix(Transform2D(rotation, Vector2(-50, -100)))
			draw_string(ThemeDB.fallback_font, Vector2.ZERO, speed_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.CYAN)
			draw_set_transform_matrix(Transform2D.IDENTITY)
		
		# Draw current steering value
		var steering_text = "Steering: %.2f" % current_steering
		draw_set_transform_matrix(Transform2D(rotation, Vector2(-50, -80)))
		draw_string(ThemeDB.fallback_font, Vector2.ZERO, steering_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
		draw_set_transform_matrix(Transform2D.IDENTITY)
		 
		for i in debug_wheel_data.size():
			var wheel_data = debug_wheel_data[i]
			if wheel_data.is_empty():
				continue
			
			var pos = wheel_data["position"]
			var forward = wheel_data["forward"]
			var lateral = wheel_data["lateral"]
			var is_front = (i < 2)
			
			# Choose color based on whether this is a front wheel and if steering is active
			var line_color = Color.GREEN
			if is_front and abs(current_steering) > 0.01:
				line_color = Color.CYAN # Cyan when front wheels are steered
			
			# Draw Y vector (forward)
			draw_line(
				pos,
				pos + forward * vector_length,
				line_color,
				2.0
			)
			
			# Draw X vector (lateral) in RED
			draw_line(
				pos,
				pos + lateral * vector_length,
				Color.RED,
				2.0
			)
			
			# Draw small circle at wheel position
			draw_circle(pos, 3.0, Color.YELLOW)
