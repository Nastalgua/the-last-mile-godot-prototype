extends Node2D

enum GameState {
	DRIVING,
	CRAFTING
}

const CAR_CONTROL_ACTIONS: Array[StringName] = [
	&"ui_up",
	&"ui_down",
	&"ui_left",
	&"ui_right"
]

@export_group("Inventory Animation")
@export var inventory_show_duration: float = 0.28
@export var inventory_hide_duration: float = 0.22
@export var inventory_side_offset_ratio: float = 0.24
@export var inventory_hidden_offset_ratio: float = 0.72

@export_group("Starting Inventory")
@export var pistol_data: ItemData
@export var shotgun_data: ItemData
@export var herb_data: ItemData
@export var tetris_l_data: ItemData
@export var t_shape_data: ItemData

@onready var _car: RigidBody2D = $CarController
@onready var _camera: Camera2D = $DrivingCamera
@onready var _ground: TileMapLayer = $Ground
@onready var _inventory_ui: Control = $GameUI/Inventory
@onready var _inventory_center_container: Control = $GameUI/Inventory/CenterContainer
@onready var _item_grid: ItemGrid = $GameUI/Inventory/CenterContainer/Inventory/MarginContainer/ItemGrid
@onready var _store_item_bar: Control = $GameUI/Inventory/CenterContainer/StoreItemBar
@onready var _craft_button: Button = $GameUI/CraftButton
@onready var _car_controller: Node = $CarController

var _state: int = GameState.DRIVING
var _inventory_tween: Tween
var _inventory_side: int = 1 # 1 => right side, -1 => left side

var _saved_car_linear_velocity: Vector2 = Vector2.ZERO
var _saved_car_angular_velocity: float = 0.0
var _maintain_car_state: bool = false
var _is_inventory_closing: bool = false
var _overlapping_grocery_stores: Array[Node] = []

func _ready() -> void:
	_apply_camera_limits_to_ground()
	_inventory_ui.visible = false
	_inventory_center_container.position = Vector2.ZERO
	if _store_item_bar != null and _store_item_bar.has_method("set_bar_visible"):
		_store_item_bar.call("set_bar_visible", false, false)
	_craft_button.pressed.connect(_on_craft_button_pressed)
	_car.contact_monitor = true
	_car.max_contacts_reported = max(_car.max_contacts_reported, 4)
	_car.body_entered.connect(_on_car_body_entered)
	_connect_grocery_store_signals()
	#_seed_starting_inventory()

func _seed_starting_inventory() -> void:
	if _item_grid == null:
		return
	
	if pistol_data:
		_item_grid.add_item(pistol_data, Vector2i(1, 1))
	
	if shotgun_data:
		_item_grid.add_item(shotgun_data, Vector2i(4, 1))
	
	if herb_data:
		_item_grid.add_item(herb_data, Vector2i(7, 1))
		_item_grid.add_item(herb_data.duplicate(), Vector2i(7, 2))
	
	if tetris_l_data:
		_item_grid.add_item(tetris_l_data, Vector2i(1, 4))
	
	if t_shape_data:
		_item_grid.add_item(t_shape_data, Vector2i(5, 5))

func _process(_delta: float) -> void:
	if _state != GameState.CRAFTING:
		return
	if _is_inventory_closing:
		return

	for action in CAR_CONTROL_ACTIONS:
		if Input.is_action_just_pressed(action):
			_close_inventory_and_resume_driving()
			return

func _physics_process(_delta: float) -> void:
	if _state != GameState.CRAFTING:
		return
	if not _maintain_car_state:
		return

	# Keep the exact movement state while crafting is open.
	_car.linear_velocity = _saved_car_linear_velocity
	_car.angular_velocity = _saved_car_angular_velocity

func _unhandled_input(event: InputEvent) -> void:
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
	if _state != GameState.CRAFTING:
		return
	_close_inventory_and_resume_driving()

func _connect_grocery_store_signals() -> void:
	for store_node in get_tree().get_nodes_in_group("grocery_store"):
		if store_node != null and store_node.has_signal("player_presence_changed"):
			if not store_node.player_presence_changed.is_connected(_on_grocery_store_player_presence_changed):
				store_node.player_presence_changed.connect(_on_grocery_store_player_presence_changed)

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
