extends Node2D

enum GameState {
	DRIVING,
	CRAFTING
}

enum Difficulty {
	EASY,
	NORMAL,
	HARD
}

const CAR_CONTROL_ACTIONS: Array[StringName] = [
	&"ui_up",
	&"ui_down",
	&"ui_left",
	&"ui_right"
]

const EASY_CONFIG_PATH := "res://components/config/easy/easy.tres"
const MEDIUM_CONFIG_PATH := "res://components/config/medium/medium.tres"
const HARD_CONFIG_PATH := "res://components/config/hard/hard.tres"

const EASY_ORDERS_DIR := "res://components/config/easy/orders"
const MEDIUM_ORDERS_DIR := "res://components/config/medium/orders"
const HARD_ORDERS_DIR := "res://components/config/hard/orders"
const EASY_ORDER_PATHS: Array[String] = [
	"res://components/config/easy/orders/tomato_and_egg.tres",
	"res://components/config/easy/orders/tomato_and_egg_2.tres"
]
const MEDIUM_ORDER_PATHS: Array[String] = [
	"res://components/config/medium/orders/salad.tres",
	"res://components/config/medium/orders/tomato_and_egg.tres",
	"res://components/config/medium/orders/cheesy_pasta.tres",
	"res://components/config/medium/orders/pizza.tres"
]
const HARD_ORDER_PATHS: Array[String] = [
	"res://components/config/hard/orders/cheesy_pasta_and_salad.tres",
	"res://components/config/hard/orders/salad_and_tomato_and_egg.tres",
	"res://components/config/hard/orders/cheesy_pasta_and_pizza.tres",
	"res://components/config/hard/orders/pizza_tomato_and_egg.tres"
]

@export_group("Inventory Animation")
@export var inventory_show_duration: float = 0.28
@export var inventory_hide_duration: float = 0.22
@export var inventory_side_offset_ratio: float = 0.24
@export var inventory_hidden_offset_ratio: float = 0.72

@export_group("Mobile Input")
@export_range(0.02, 0.5, 0.01) var swipe_min_distance_ratio: float = 0.12
@export_range(0.005, 0.2, 0.005) var swipe_drive_suppress_distance_ratio: float = 0.03
@export_range(0.1, 1.0, 0.01) var swipe_max_duration_seconds: float = 0.38
@export_range(0.8, 3.0, 0.1) var swipe_horizontal_bias: float = 1.3

@export_group("Level Timer")
@export var enable_level_timer: bool = true
@export_range(1.0, 3600.0, 1.0) var level_duration_seconds: float = 180.0

@onready var _car: RigidBody2D = $CarController
@onready var _camera: Camera2D = $DrivingCamera
@onready var _ground: TileMapLayer = $Ground
@onready var _inventory_ui: Control = $GameUI/Inventory
@onready var _inventory_center_container: Control = $GameUI/Inventory/CenterContainer
@onready var _store_item_bar: Control = $GameUI/Inventory/CenterContainer/StoreItemBar
@onready var _car_controller: Node = $CarController
@onready var _level_timer_label: Label = $GameUI/LevelTimerLabel
@onready var _score_label: Label = $GameUI/ScoreLabel
@onready var _time_up_menu: Control = $GameUI/TimeUpMenu
@onready var _time_up_score_label: Label = $GameUI/TimeUpMenu/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ScoreResultLabel
@onready var _time_up_stars_label: Label = $GameUI/TimeUpMenu/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/StarsGuidelineLabel
@onready var _replay_button: Button = $GameUI/TimeUpMenu/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ReplayButton
@onready var _main_menu_button: Button = $GameUI/TimeUpMenu/CenterContainer/PanelContainer/MarginContainer/VBoxContainer/MainMenuButton

var _state: int = GameState.DRIVING
var _inventory_tween: Tween
var _inventory_side: int = 1 # 1 => right side, -1 => left side

var _saved_car_linear_velocity: Vector2 = Vector2.ZERO
var _saved_car_angular_velocity: float = 0.0
var _maintain_car_state: bool = false
var _is_inventory_closing: bool = false
var _has_inventory_entry_velocity_override: bool = false
var _inventory_entry_linear_velocity_override: Vector2 = Vector2.ZERO
var _inventory_entry_angular_velocity_override: float = 0.0
var _has_inventory_entry_rotation_override: bool = false
var _inventory_entry_rotation_override: float = 0.0
var _overlapping_grocery_stores: Array[Node] = []
var _remaining_level_time: float = 0.0
var _is_level_over: bool = false
var _score: int = 0
var _star_threshold_one: int = 1
var _star_threshold_two: int = 2
var _star_threshold_three: int = 3
var _current_difficulty: int = Difficulty.NORMAL
var _order_pool_available: Array[Order] = []
var _order_pool_used: Array[Order] = []
var _order_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _active_drive_touches: Dictionary = {}
var _consumed_swipe_touch_indices: Dictionary = {}

func _ready() -> void:
	_apply_selected_difficulty_config()
	_apply_camera_limits_to_ground()
	_remaining_level_time = max(level_duration_seconds, 0.0)
	_level_timer_label.visible = enable_level_timer
	if enable_level_timer:
		_update_timer_label()
	_inventory_ui.visible = false
	_inventory_center_container.position = Vector2.ZERO
	if _store_item_bar != null and _store_item_bar.has_method("set_bar_visible"):
		_store_item_bar.call("set_bar_visible", false, false)
	_time_up_menu.visible = false
	_replay_button.pressed.connect(_on_replay_button_pressed)
	_main_menu_button.pressed.connect(_on_main_menu_button_pressed)
	_car.contact_monitor = true
	_car.max_contacts_reported = max(_car.max_contacts_reported, 4)
	_car.body_entered.connect(_on_car_body_entered)
	_connect_grocery_store_signals()
	_connect_customer_delivery_point_signals()
	_refresh_orders_for_current_difficulty()
	_update_score_label()
	_update_time_up_score_and_stars()
	_sync_touch_controls_with_car()

func _process(delta: float) -> void:
	if enable_level_timer and not _is_level_over:
		_tick_level_timer(delta)
	if _is_level_over:
		return

	if _state != GameState.CRAFTING:
		return
	if _is_inventory_closing:
		return

	for action in [&"ui_left", &"ui_right"]:
		if Input.is_action_just_pressed(action):
			_close_inventory_and_resume_driving()
			return

func _physics_process(_delta: float) -> void:
	if _is_level_over:
		return
	if _state != GameState.CRAFTING:
		return
	if not _maintain_car_state:
		return

	# Keep the exact movement state while crafting is open.
	_car.linear_velocity = _saved_car_linear_velocity
	_car.angular_velocity = _saved_car_angular_velocity

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch_event := event as InputEventScreenTouch
		if _consumed_swipe_touch_indices.has(touch_event.index):
			if not touch_event.pressed:
				_consume_swipe_touch_until_release(touch_event.index, false)
			get_viewport().set_input_as_handled()
			return
		_handle_screen_touch(touch_event)
		if _consumed_swipe_touch_indices.has(touch_event.index):
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var drag_event := event as InputEventScreenDrag
		if _consumed_swipe_touch_indices.has(drag_event.index):
			get_viewport().set_input_as_handled()
			return
		_handle_screen_drag(drag_event)
		if _consumed_swipe_touch_indices.has(drag_event.index):
			get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		return

	if _is_level_over:
		return
	if _state != GameState.CRAFTING:
		return
	if _is_inventory_closing:
		return

	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo and _is_inventory_close_key(key_event.keycode):
			_close_inventory_and_resume_driving()
			get_viewport().set_input_as_handled()

func _enter_crafting_state(inventory_side_override: int = 0) -> void:
	_state = GameState.CRAFTING
	_is_inventory_closing = false

	_saved_car_linear_velocity = _car.linear_velocity
	_saved_car_angular_velocity = _car.angular_velocity
	if _has_inventory_entry_velocity_override:
		_saved_car_linear_velocity = _inventory_entry_linear_velocity_override
		_saved_car_angular_velocity = _inventory_entry_angular_velocity_override
		_has_inventory_entry_velocity_override = false
	if _has_inventory_entry_rotation_override:
		_car.global_rotation = _inventory_entry_rotation_override
		_has_inventory_entry_rotation_override = false
	_car.linear_velocity = _saved_car_linear_velocity
	_car.angular_velocity = _saved_car_angular_velocity
	_maintain_car_state = true
	_clear_drive_touch_state()
	if _car_controller.has_method("set_controls_enabled"):
		_car_controller.call("set_controls_enabled", false)
	_sync_touch_controls_with_car()

	_inventory_side = inventory_side_override if inventory_side_override == -1 or inventory_side_override == 1 else _get_inventory_side_for_car_position()
	_inventory_ui.visible = true
	_set_inventory_hidden_position(_inventory_side)
	_animate_inventory_to(_get_inventory_visible_offset(_inventory_side), inventory_show_duration, Tween.EASE_OUT)
	_refresh_store_item_bar()

func _close_inventory_and_resume_driving() -> void:
	if _state != GameState.CRAFTING:
		return
	if _is_inventory_closing:
		return
	_is_inventory_closing = true

	# Hand control back immediately; inventory can finish sliding out in parallel.
	_maintain_car_state = false
	_car.linear_velocity = _saved_car_linear_velocity
	_car.angular_velocity = _saved_car_angular_velocity
	_clear_drive_touch_state()
	if _car_controller.has_method("set_controls_enabled"):
		_car_controller.call("set_controls_enabled", true)
	_state = GameState.DRIVING
	_sync_touch_controls_with_car()

	_animate_inventory_to(_get_inventory_hidden_offset(_inventory_side), inventory_hide_duration, Tween.EASE_IN, func() -> void:
		_inventory_ui.visible = false
		_inventory_center_container.position.x = 0.0
		_is_inventory_closing = false
	)
	_refresh_store_item_bar()

func _on_car_body_entered(_body: Node) -> void:
	if _is_level_over:
		return
	if _state != GameState.CRAFTING:
		return
	_close_inventory_and_resume_driving()

func _tick_level_timer(delta: float) -> void:
	if not enable_level_timer:
		return
	if _is_level_over:
		return

	_remaining_level_time = max(_remaining_level_time - delta, 0.0)
	_update_timer_label()
	if _remaining_level_time <= 0.0:
		_on_level_time_expired()

func _update_timer_label() -> void:
	var total_seconds := int(ceil(_remaining_level_time))
	var minutes := int(floor(float(total_seconds) / 60.0))
	var seconds := total_seconds % 60
	_level_timer_label.text = "%d:%02d" % [minutes, seconds]

func _on_level_time_expired() -> void:
	if _is_level_over:
		return
	_is_level_over = true

	if is_instance_valid(_inventory_tween):
		_inventory_tween.kill()
	_inventory_ui.visible = false
	_inventory_center_container.position = Vector2.ZERO
	_is_inventory_closing = false
	_maintain_car_state = false
	_state = GameState.DRIVING
	_clear_drive_touch_state()
	_consumed_swipe_touch_indices.clear()
	_sync_touch_controls_with_car()
	_refresh_store_item_bar()

	if _car_controller.has_method("set_controls_enabled"):
		_car_controller.call("set_controls_enabled", false)
	_car.linear_velocity = Vector2.ZERO
	_car.angular_velocity = 0.0

	_update_time_up_score_and_stars()
	_time_up_menu.visible = true
	_replay_button.grab_focus()

func _on_replay_button_pressed() -> void:
	get_tree().reload_current_scene()

func _on_main_menu_button_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

func _connect_grocery_store_signals() -> void:
	for store_node in get_tree().get_nodes_in_group("grocery_store"):
		if store_node != null and store_node.has_signal("player_presence_changed"):
			if not store_node.player_presence_changed.is_connected(_on_grocery_store_player_presence_changed):
				store_node.player_presence_changed.connect(_on_grocery_store_player_presence_changed)

func _connect_customer_delivery_point_signals() -> void:
	for delivery_point in get_tree().get_nodes_in_group("customer_delivery_point"):
		if delivery_point == null:
			continue
		if not delivery_point.has_signal("order_fulfilled"):
			continue
		var callback := Callable(self, "_on_order_fulfilled")
		if not delivery_point.order_fulfilled.is_connected(callback):
			delivery_point.order_fulfilled.connect(callback)
		if delivery_point.has_signal("next_order_requested"):
			var next_order_callback := Callable(self, "_on_delivery_point_next_order_requested")
			if not delivery_point.next_order_requested.is_connected(next_order_callback):
				delivery_point.next_order_requested.connect(next_order_callback)

func _on_order_fulfilled(points_awarded: int, _base_points: int, _tip_points: int, _patience_left_ratio: float) -> void:
	_score += points_awarded
	_update_score_label()

func _on_delivery_point_next_order_requested(delivery_point: Node) -> void:
	if _is_level_over:
		return
	_assign_next_order_to_delivery_point(delivery_point)

func _update_score_label() -> void:
	if _score_label == null:
		return
	_score_label.text = "Score: %d" % _score

func _update_time_up_score_and_stars() -> void:
	var stars := _compute_star_count(_score)
	if _time_up_score_label != null:
		_time_up_score_label.text = "Final Score: %d  (%d/3 stars)" % [_score, stars]
	if _time_up_stars_label != null:
		_time_up_stars_label.text = "Star goals: 1* >= %d   2* >= %d   3* >= %d" % [
			_star_threshold_one,
			_star_threshold_two,
			_star_threshold_three
		]

func _compute_star_count(score: int) -> int:
	if score >= _star_threshold_three:
		return 3
	if score >= _star_threshold_two:
		return 2
	if score >= _star_threshold_one:
		return 1
	return 0

func _apply_selected_difficulty_config() -> void:
	_current_difficulty = _get_selected_difficulty()
	var config := _load_scoring_config_for_difficulty(_current_difficulty)
	if config != null:
		level_duration_seconds = maxf(float(config.game_time_in_seconds), 1.0)
		var patience_duration := maxf(float(config.customer_patience_duration_in_seconds), 1.0)
		var next_order_delay := maxf(float(config.seconds_before_next_order), 0.1)
		_apply_customer_patience_duration(patience_duration)
		_apply_next_order_delay(next_order_delay)
		_set_star_thresholds(
			config.min_score_one_star,
			config.min_score_two_star,
			config.min_score_three_star
		)
	
func _refresh_orders_for_current_difficulty() -> void:
	_initialize_order_pool(_current_difficulty)
	_assign_orders_to_delivery_points()

func _get_selected_difficulty() -> int:
	if not get_tree().has_meta("difficulty"):
		return Difficulty.NORMAL
	var selected := int(get_tree().get_meta("difficulty", Difficulty.NORMAL))
	if selected < Difficulty.EASY or selected > Difficulty.HARD:
		return Difficulty.NORMAL
	return selected

func _load_scoring_config_for_difficulty(difficulty: int) -> ScoringConfig:
	var config_path := MEDIUM_CONFIG_PATH
	match difficulty:
		Difficulty.EASY:
			config_path = EASY_CONFIG_PATH
		Difficulty.HARD:
			config_path = HARD_CONFIG_PATH
		_:
			config_path = MEDIUM_CONFIG_PATH

	var loaded := load(config_path)
	if loaded is ScoringConfig:
		return loaded as ScoringConfig
	return null

func _set_star_thresholds(one_star: int, two_star: int, three_star: int) -> void:
	# Use exact config cutoffs as authored per difficulty.
	_star_threshold_one = max(one_star, 0)
	_star_threshold_two = max(two_star, 0)
	_star_threshold_three = max(three_star, 0)

func _apply_customer_patience_duration(duration_seconds: float) -> void:
	for delivery_point in get_tree().get_nodes_in_group("customer_delivery_point"):
		if delivery_point == null:
			continue
		if delivery_point.has_method("set_patience_duration"):
			delivery_point.call("set_patience_duration", duration_seconds)
		else:
			delivery_point.set("order_duration_seconds", duration_seconds)

func _apply_next_order_delay(delay_seconds: float) -> void:
	for delivery_point in get_tree().get_nodes_in_group("customer_delivery_point"):
		if delivery_point == null:
			continue
		if delivery_point.has_method("set_seconds_before_next_order"):
			delivery_point.call("set_seconds_before_next_order", delay_seconds)
		else:
			delivery_point.set("seconds_before_next_order", delay_seconds)

func _assign_orders_to_delivery_points() -> void:
	for delivery_point in get_tree().get_nodes_in_group("customer_delivery_point"):
		_assign_next_order_to_delivery_point(delivery_point)

func _initialize_order_pool(difficulty: int) -> void:
	var all_orders := _load_orders_for_difficulty(difficulty)
	_order_pool_available = all_orders.duplicate()
	_order_pool_used.clear()
	_order_rng.randomize()

func _draw_next_order_from_pool() -> Order:
	if _order_pool_available.is_empty():
		if _order_pool_used.is_empty():
			return null
		_order_pool_available = _order_pool_used.duplicate()
		_order_pool_used.clear()

	var random_idx := _order_rng.randi_range(0, _order_pool_available.size() - 1)
	var selected_order := _order_pool_available[random_idx]
	_order_pool_available.remove_at(random_idx)
	_order_pool_used.append(selected_order)
	return selected_order

func _assign_next_order_to_delivery_point(delivery_point: Node) -> void:
	if delivery_point == null:
		return
	if not delivery_point.has_method("configure_order"):
		return

	var next_order := _draw_next_order_from_pool()
	if next_order == null:
		return
	delivery_point.call("configure_order", next_order)

func _load_orders_for_difficulty(difficulty: int) -> Array[Order]:
	var explicit_paths := _get_order_resource_paths_for_difficulty(difficulty)
	var explicit_orders := _load_orders_from_paths(explicit_paths)
	if not explicit_orders.is_empty():
		return explicit_orders

	var orders_dir := MEDIUM_ORDERS_DIR
	match difficulty:
		Difficulty.EASY:
			orders_dir = EASY_ORDERS_DIR
		Difficulty.HARD:
			orders_dir = HARD_ORDERS_DIR
		_:
			orders_dir = MEDIUM_ORDERS_DIR

	var dir := DirAccess.open(orders_dir)
	if dir == null:
		return []

	var discovered_paths: Array[String] = []
	dir.list_dir_begin()
	while true:
		var file_name := dir.get_next()
		if file_name == "":
			break
		if dir.current_is_dir():
			continue
		if not file_name.ends_with(".tres"):
			continue
		discovered_paths.append("%s/%s" % [orders_dir, file_name])
	dir.list_dir_end()

	return _load_orders_from_paths(discovered_paths)

func _get_order_resource_paths_for_difficulty(difficulty: int) -> Array[String]:
	match difficulty:
		Difficulty.EASY:
			return EASY_ORDER_PATHS
		Difficulty.HARD:
			return HARD_ORDER_PATHS
		_:
			return MEDIUM_ORDER_PATHS

func _load_orders_from_paths(resource_paths: Array[String]) -> Array[Order]:
	var orders: Array[Order] = []
	for resource_path in resource_paths:
		var loaded := load(resource_path)
		if loaded is Order:
			var order := loaded as Order
			if _is_valid_order(order):
				orders.append(order)
	return orders

func _is_valid_order(order: Order) -> bool:
	if order == null:
		return false
	if order.desired_items.is_empty():
		return false
	for item_data in order.desired_items:
		if item_data is ItemData:
			return true
	return false

func _on_grocery_store_player_presence_changed(store: Node, is_inside: bool) -> void:
	if store == null:
		return
	if is_inside:
		if not _overlapping_grocery_stores.has(store):
			_overlapping_grocery_stores.append(store)
	else:
		_overlapping_grocery_stores.erase(store)
	_refresh_store_item_bar()

func _get_active_grocery_store() -> Node:
	if _overlapping_grocery_stores.is_empty():
		return null
	return _overlapping_grocery_stores[_overlapping_grocery_stores.size() - 1]

func _refresh_store_item_bar() -> void:
	if _store_item_bar == null:
		return

	var active_store := _get_active_grocery_store()
	var should_show := _state == GameState.CRAFTING and not _is_inventory_closing and active_store != null
	if should_show:
		var bar_items: Array[ItemData] = []
		var raw_items: Variant = active_store.get("bar_items")
		if raw_items is Array:
			for entry in raw_items:
				if entry is ItemData:
					bar_items.append(entry as ItemData)
		_store_item_bar.call("set_items", bar_items)
	else:
		_store_item_bar.call("clear_items")
	_store_item_bar.call("set_bar_visible", should_show, true)

func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	if event.pressed:
		var is_ui_touch := _is_point_over_inventory_interaction_ui(event.position)
		if _state == GameState.CRAFTING:
			if not _is_inventory_closing and not is_ui_touch:
				# Treat this touch as an inventory-dismiss gesture, not drive input.
				_consume_swipe_touch_until_release(event.index, true)
				_close_inventory_and_resume_driving()
				get_viewport().set_input_as_handled()
			return
		_active_drive_touches[event.index] = {
			"start_pos": event.position,
			"current_pos": event.position,
			"start_time": Time.get_ticks_msec() / 1000.0,
			"side": _get_screen_side(event.position.x),
			"swipe_handled": false,
			"suppress_drive": false,
			"is_ui_touch": is_ui_touch,
			"start_linear_velocity": _car.linear_velocity,
			"start_angular_velocity": _car.angular_velocity,
			"start_rotation": _car.global_rotation
		}
	else:
		_active_drive_touches.erase(event.index)
	_sync_touch_controls_with_car()

func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	if not _active_drive_touches.has(event.index):
		return
	var touch_data: Dictionary = _active_drive_touches[event.index]
	touch_data["current_pos"] = event.position
	if _can_open_inventory_from_swipe() and not bool(touch_data.get("swipe_handled", false)):
		if _should_suppress_drive_for_potential_inventory_swipe(touch_data, event.position):
			touch_data["suppress_drive"] = true

	if _can_open_inventory_from_swipe() and not bool(touch_data.get("swipe_handled", false)) and _is_inventory_swipe(touch_data, event.position):
		touch_data["swipe_handled"] = true
		touch_data["suppress_drive"] = true
		_set_inventory_entry_velocity_override(touch_data)
		_consume_swipe_touch_until_release(event.index, true)
		_try_open_inventory_from_swipe(int(touch_data.get("side", 1)))
		get_viewport().set_input_as_handled()
	elif _can_close_inventory_from_swipe() and not bool(touch_data.get("is_ui_touch", false)) and _is_inventory_close_swipe(touch_data, event.position):
		touch_data["swipe_handled"] = true
		_close_inventory_and_resume_driving()
		get_viewport().set_input_as_handled()

	_active_drive_touches[event.index] = touch_data
	_sync_touch_controls_with_car()

func _can_open_inventory_from_swipe() -> bool:
	if _is_level_over:
		return false
	if _state != GameState.DRIVING:
		return false
	if _is_inventory_closing:
		return false
	return true

func _is_inventory_swipe(touch_data: Dictionary, current_pos: Vector2) -> bool:
	var start_pos: Vector2 = touch_data.get("start_pos", current_pos)
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - float(touch_data.get("start_time", 0.0))
	if elapsed > swipe_max_duration_seconds:
		return false

	var delta := current_pos - start_pos
	var min_distance := get_viewport_rect().size.x * swipe_min_distance_ratio
	if absf(delta.x) < min_distance:
		return false
	if absf(delta.x) < absf(delta.y) * swipe_horizontal_bias:
		return false
	return true

func _try_open_inventory_from_swipe(side: int) -> void:
	if not _can_open_inventory_from_swipe():
		return
	_enter_crafting_state(side)

func _can_close_inventory_from_swipe() -> bool:
	if _is_level_over:
		return false
	if _state != GameState.CRAFTING:
		return false
	if _is_inventory_closing:
		return false
	return true

func _is_inventory_close_swipe(touch_data: Dictionary, current_pos: Vector2) -> bool:
	var start_pos: Vector2 = touch_data.get("start_pos", current_pos)
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - float(touch_data.get("start_time", 0.0))
	if elapsed > swipe_max_duration_seconds:
		return false

	var delta := current_pos - start_pos
	var min_distance := get_viewport_rect().size.x * swipe_min_distance_ratio
	if absf(delta.x) < min_distance:
		return false
	if absf(delta.x) < absf(delta.y) * swipe_horizontal_bias:
		return false
	# Swipe toward the side where the panel came from.
	if _inventory_side > 0:
		return delta.x > 0.0
	return delta.x < 0.0

func _sync_touch_controls_with_car() -> void:
	if _car_controller == null or not _car_controller.has_method("set_touch_controls"):
		return
	if _is_level_over or _state != GameState.DRIVING or _is_inventory_closing:
		_car_controller.call("set_touch_controls", false, false)
		return

	var left_pressed := false
	var right_pressed := false
	for touch_data in _active_drive_touches.values():
		if bool(touch_data.get("swipe_handled", false)):
			continue
		if bool(touch_data.get("suppress_drive", false)):
			continue
		var side := int(touch_data.get("side", 1))
		if side < 0:
			left_pressed = true
		else:
			right_pressed = true

	_car_controller.call("set_touch_controls", left_pressed, right_pressed)

func _consume_swipe_touch_until_release(touch_index: int, should_consume: bool) -> void:
	if should_consume:
		_consumed_swipe_touch_indices[touch_index] = true
	else:
		_consumed_swipe_touch_indices.erase(touch_index)

func _clear_drive_touch_state() -> void:
	_active_drive_touches.clear()
	if _car_controller != null and _car_controller.has_method("clear_touch_controls"):
		_car_controller.call("clear_touch_controls")

func _set_inventory_entry_velocity_override(touch_data: Dictionary) -> void:
	var start_linear_velocity: Variant = touch_data.get("start_linear_velocity", null)
	var start_angular_velocity: Variant = touch_data.get("start_angular_velocity", null)
	if start_linear_velocity is Vector2:
		_inventory_entry_linear_velocity_override = start_linear_velocity as Vector2
	else:
		_inventory_entry_linear_velocity_override = _car.linear_velocity
	if start_angular_velocity is float:
		_inventory_entry_angular_velocity_override = float(start_angular_velocity)
	else:
		_inventory_entry_angular_velocity_override = _car.angular_velocity
	_has_inventory_entry_velocity_override = true
	var start_rotation: Variant = touch_data.get("start_rotation", null)
	if start_rotation is float:
		_inventory_entry_rotation_override = float(start_rotation)
	else:
		_inventory_entry_rotation_override = _car.global_rotation
	_has_inventory_entry_rotation_override = true

func _should_suppress_drive_for_potential_inventory_swipe(touch_data: Dictionary, current_pos: Vector2) -> bool:
	var start_pos: Vector2 = touch_data.get("start_pos", current_pos)
	var elapsed: float = Time.get_ticks_msec() / 1000.0 - float(touch_data.get("start_time", 0.0))
	if elapsed > swipe_max_duration_seconds:
		return false

	var delta := current_pos - start_pos
	var min_distance := get_viewport_rect().size.x * swipe_drive_suppress_distance_ratio
	if absf(delta.x) < min_distance:
		return false
	if absf(delta.x) < absf(delta.y) * swipe_horizontal_bias:
		return false
	return true

func _get_screen_side(screen_x: float) -> int:
	var midpoint := get_viewport_rect().size.x * 0.5
	return -1 if screen_x < midpoint else 1

func _is_point_over_inventory_interaction_ui(global_pos: Vector2) -> bool:
	if _inventory_center_container != null:
		var panel_rect := Rect2(_inventory_center_container.global_position, _inventory_center_container.size)
		if panel_rect.has_point(global_pos):
			return true
	if _store_item_bar != null and _store_item_bar.visible:
		var bar_rect := Rect2(_store_item_bar.global_position, _store_item_bar.size)
		if bar_rect.has_point(global_pos):
			return true
	return false

func _get_inventory_side_for_car_position() -> int:
	if _car.global_position.x < _camera.global_position.x:
		# Car is on left side of view => open inventory on right.
		return 1
	# Car is on right side of view => open inventory on left.
	return -1

func _set_inventory_hidden_position(side: int) -> void:
	_inventory_center_container.position.x = _get_inventory_hidden_offset(side)

func _get_inventory_visible_offset(side: int) -> float:
	var viewport_width := get_viewport_rect().size.x
	return viewport_width * inventory_side_offset_ratio * float(side)

func _get_inventory_hidden_offset(side: int) -> float:
	var viewport_width := get_viewport_rect().size.x
	return viewport_width * inventory_hidden_offset_ratio * float(side)

func _animate_inventory_to(target_x: float, duration: float, ease_type: Tween.EaseType, on_finished: Callable = Callable()) -> void:
	if is_instance_valid(_inventory_tween):
		_inventory_tween.kill()

	_inventory_tween = create_tween()
	_inventory_tween.set_trans(Tween.TRANS_CUBIC)
	_inventory_tween.set_ease(ease_type)
	_inventory_tween.tween_property(_inventory_center_container, "position:x", target_x, duration)

	if on_finished.is_valid():
		_inventory_tween.finished.connect(func() -> void:
			if on_finished.is_valid():
				on_finished.call()
		)

func _is_inventory_close_key(keycode: Key) -> bool:
	return keycode == Key.KEY_A or keycode == Key.KEY_D or keycode == Key.KEY_LEFT or keycode == Key.KEY_RIGHT

func _apply_camera_limits_to_ground() -> void:
	if _ground == null or _camera == null:
		return
	if _ground.tile_set == null:
		return

	var used_rect: Rect2i = _ground.get_used_rect()
	if used_rect.size == Vector2i.ZERO:
		return

	var tile_size: Vector2 = Vector2(_ground.tile_set.tile_size)
	var min_world: Vector2 = _ground.to_global(Vector2(used_rect.position) * tile_size)
	var max_world: Vector2 = min_world + Vector2(used_rect.size) * tile_size

	_camera.limit_left = int(floor(min_world.x))
	_camera.limit_top = int(floor(min_world.y))
	_camera.limit_right = int(ceil(max_world.x))
	_camera.limit_bottom = int(ceil(max_world.y))
