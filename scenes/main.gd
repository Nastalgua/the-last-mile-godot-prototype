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

@export_group("Inventory Animation")
@export var inventory_show_duration: float = 0.28
@export var inventory_hide_duration: float = 0.22
@export var inventory_side_offset_ratio: float = 0.24
@export var inventory_hidden_offset_ratio: float = 0.72

@export_group("Level Timer")
@export var enable_level_timer: bool = true
@export_range(1.0, 3600.0, 1.0) var level_duration_seconds: float = 180.0

@onready var _car: RigidBody2D = $CarController
@onready var _camera: Camera2D = $DrivingCamera
@onready var _ground: TileMapLayer = $Ground
@onready var _inventory_ui: Control = $GameUI/Inventory
@onready var _inventory_center_container: Control = $GameUI/Inventory/CenterContainer
@onready var _store_item_bar: Control = $GameUI/Inventory/CenterContainer/StoreItemBar
@onready var _craft_button: Button = $GameUI/CraftButton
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
	_craft_button.pressed.connect(_on_craft_button_pressed)
	_replay_button.pressed.connect(_on_replay_button_pressed)
	_main_menu_button.pressed.connect(_on_main_menu_button_pressed)
	_car.contact_monitor = true
	_car.max_contacts_reported = max(_car.max_contacts_reported, 4)
	_car.body_entered.connect(_on_car_body_entered)
	_connect_grocery_store_signals()
	_connect_customer_delivery_point_signals()
	_update_score_label()
	_update_time_up_score_and_stars()

func _process(delta: float) -> void:
	if enable_level_timer and not _is_level_over:
		_tick_level_timer(delta)
	if _is_level_over:
		return

	if _state != GameState.CRAFTING:
		return
	if _is_inventory_closing:
		return

	for action in CAR_CONTROL_ACTIONS:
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

func _unhandled_input(event: InputEvent) -> void:
	if _is_level_over:
		return
	if _state != GameState.CRAFTING:
		return
	if _is_inventory_closing:
		return

	if event is InputEventKey:
		var key_event := event as InputEventKey
		if key_event.pressed and not key_event.echo and _is_wasd_key(key_event.keycode):
			_close_inventory_and_resume_driving()
			get_viewport().set_input_as_handled()

func _on_craft_button_pressed() -> void:
	if _is_level_over:
		return
	if _state != GameState.DRIVING:
		return
	if _is_inventory_closing:
		return
	_enter_crafting_state()

func _enter_crafting_state() -> void:
	_state = GameState.CRAFTING
	_is_inventory_closing = false
	_craft_button.disabled = true

	_saved_car_linear_velocity = _car.linear_velocity
	_saved_car_angular_velocity = _car.angular_velocity
	_maintain_car_state = true
	if _car_controller.has_method("set_controls_enabled"):
		_car_controller.call("set_controls_enabled", false)

	_inventory_side = _get_inventory_side_for_car_position()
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
	if _car_controller.has_method("set_controls_enabled"):
		_car_controller.call("set_controls_enabled", true)
	_state = GameState.DRIVING

	_animate_inventory_to(_get_inventory_hidden_offset(_inventory_side), inventory_hide_duration, Tween.EASE_IN, func() -> void:
		_inventory_ui.visible = false
		_inventory_center_container.position.x = 0.0

		_craft_button.disabled = false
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
	_refresh_store_item_bar()

	_craft_button.disabled = true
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
		_apply_customer_patience_duration(patience_duration)
		_set_star_thresholds(
			config.min_score_one_star,
			config.min_score_two_star,
			config.min_score_three_star
		)
	_initialize_order_pool(_current_difficulty)
	_assign_orders_to_delivery_points()

func _get_selected_difficulty() -> int:
	if not get_tree().has_meta("difficulty"):
		return Difficulty.EASY
	return int(get_tree().get_meta("difficulty", Difficulty.NORMAL))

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

	var orders: Array[Order] = []
	dir.list_dir_begin()
	while true:
		var file_name := dir.get_next()
		if file_name == "":
			break
		if dir.current_is_dir():
			continue
		if not file_name.ends_with(".tres"):
			continue

		var resource_path := "%s/%s" % [orders_dir, file_name]
		var loaded := load(resource_path)
		if loaded is Order:
			var order := loaded as Order
			if _is_valid_order(order):
				orders.append(order)
	dir.list_dir_end()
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

func _is_wasd_key(keycode: Key) -> bool:
	return keycode == Key.KEY_W or keycode == Key.KEY_A or keycode == Key.KEY_S or keycode == Key.KEY_D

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
