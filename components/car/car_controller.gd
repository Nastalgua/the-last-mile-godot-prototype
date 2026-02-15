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
@export var steering_angle: float = 30.0 # Max steering angle in degrees
@export var steering_speed: float = 5.0 # How fast the wheels turn

@export_group("Traction (Per Wheel)")
@export var front_traction_curve: Curve
@export var rear_traction_curve: Curve
@export var tire_mass: float = 5.0 # Mass per tire for force calculation
@export var max_lateral_force: float = 2000.0 # Max lateral force per wheel (prevents instability)

@export_group("Damping (Friction)")
@export var linear_damping: float = 2 # How quickly car slows down when coasting
@export var angular_damping: float = 2.5 # How quickly rotation slows down

@export_group("Debug Visualization")
@export var show_debug_vectors: bool = false
@export var vector_length: float = 50.0
@export var show_velocity: bool = false

var current_steering: float = 0.0 # Current steering angle (-1 to 1)
var wheel_markers: Array[Marker2D] = []
var debug_wheel_data: Array[Dictionary] = []

func _ready() -> void:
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
		front_traction_curve = _create_default_traction_curve()
	if not rear_traction_curve:
		rear_traction_curve = _create_default_traction_curve()
	
	debug_wheel_data.resize(wheel_markers.size())
	for i in debug_wheel_data.size():
		debug_wheel_data[i] = {}

func _physics_process(delta: float) -> void:
	var throttle = Input.get_axis("ui_down", "ui_up")
	var steer_input = Input.get_axis("ui_left", "ui_right")
	
	var steering_lerp_speed = steering_speed if abs(steer_input) > 0.01 else steering_speed * 3.0
	current_steering = lerp(current_steering, steer_input, steering_lerp_speed * delta)
	
	if abs(current_steering) < 0.01:
		current_steering = 0.0
	
	for i in wheel_markers.size():
		var wheel = wheel_markers[i]
		if wheel:
			var is_front_wheel = (i < 2)
			apply_tire_forces(wheel, throttle, is_front_wheel, delta, i)
	
	if show_debug_vectors:
		queue_redraw()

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
	
	var forward_velocity = tire_velocity.dot(tire_forward)
	var lateral_velocity = tire_velocity.dot(tire_lateral)
  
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
		var speed = tire_velocity.length()
		var slip_ratio = 0.0
		if speed > 0.1:
			slip_ratio = abs(lateral_velocity) / speed
			slip_ratio = clamp(slip_ratio, 0.0, 1.0)
		
		var traction_curve = front_traction_curve if is_front else rear_traction_curve
		var grip_factor = traction_curve.sample(slip_ratio) if traction_curve else 1.0
		var desired_vel_change = - steering_vel * grip_factor
		
		var desired_accel = desired_vel_change / get_physics_process_delta_time()
		
		# Calculate traction force and clamp it to prevent instability
		var traction_force_magnitude = desired_accel * tire_mass
		traction_force_magnitude = clamp(traction_force_magnitude, -max_lateral_force, max_lateral_force)
		traction_force = tire_lateral * traction_force_magnitude
	
	var total_force = acceleration_force + traction_force
	apply_force(total_force, world_wheel_pos - global_position)

func get_velocity_at_position(world_pos: Vector2) -> Vector2:
	var offset = world_pos - global_position
	var tangential_velocity = Vector2(-offset.y, offset.x) * angular_velocity
	return linear_velocity + tangential_velocity

func _create_default_traction_curve() -> Curve:
	var curve = Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(0.15, 0.95))
	curve.add_point(Vector2(0.3, 0.7))
	curve.add_point(Vector2(0.5, 0.4))
	curve.add_point(Vector2(1.0, 0.2))
	return curve

func _draw() -> void:
	if not show_debug_vectors:
		return
	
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
