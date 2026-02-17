extends Node2D

signal order_fulfilled(points_awarded: int, base_points: int, tip_points: int, patience_left_ratio: float)
signal next_order_requested(delivery_point: Node)

const BASE_ORDER_POINTS: int = 30
const DEFAULT_NEXT_ORDER_DELAY_SECONDS: float = 4.0

@export_group("Order")
@export var wanted_item_data: Array[ItemData] = []
@export var wanted_quantities: PackedInt32Array = PackedInt32Array()
@export var one_shot_order: bool = false
@export_group("Order Flow")
@export_range(0.0, 60.0, 0.1) var seconds_before_next_order: float = 4.0
@export_group("Order Timer")
@export_range(1.0, 600.0, 1.0) var order_duration_seconds: float = 45.0

@export_group("References")
@export var player_path: NodePath
@export var inventory_grid_path: NodePath

@export_group("Indicator")
@export var world_indicator_offset: Vector2 = Vector2(0.0, -60.0)
@export var edge_margin: float = 18.0
@export var near_distance_for_world_anchor: float = 340.0
@export var ui_layer: int = 20

@export_group("Icon Fallback")
@export_range(3, 16, 1) var fallback_tile_size: int = 7
@export_range(1, 4, 1) var fallback_tile_padding: int = 1

@onready var _area: Area2D = $Area2D
@onready var _person_sprite: Sprite2D = $PersonSprite

var _player: Node2D
var _inventory_grid: ItemGrid
var _is_player_inside: bool = false
var _fulfilled: bool = false
var _expired: bool = false
var _time_remaining: float = 0.0
var _waiting_for_next_order: bool = false
var _next_order_cooldown_remaining: float = 0.0
var _next_order_ready_time_seconds: float = 0.0

var _hud_layer: CanvasLayer
var _hud_root: Control
var _panel: PanelContainer
var _item_row: HBoxContainer
var _status_label: Label
var _timer_progress: ProgressBar

func _ready() -> void:
	add_to_group("customer_delivery_point")
	_area.body_entered.connect(_on_area_body_entered)
	_area.body_exited.connect(_on_area_body_exited)
	_time_remaining = maxf(order_duration_seconds, 0.0)
	_resolve_references()
	_build_indicator_ui()
	_rebuild_order_ui()
	_update_timer_progress()
	_update_delivery_state_visuals()

func configure_order(order: Order) -> bool:
	if order == null:
		return false

	wanted_item_data.clear()
	wanted_quantities = PackedInt32Array()

	for i in range(order.desired_items.size()):
		var item_data := order.desired_items[i]
		if item_data == null:
			continue
		wanted_item_data.append(item_data)

		var quantity := 1
		if i < order.desired_item_quantity.size():
			quantity = int(order.desired_item_quantity[i])
		quantity = max(quantity, 1)
		wanted_quantities.append(quantity)

	_fulfilled = false
	_expired = false
	_waiting_for_next_order = false
	_next_order_cooldown_remaining = 0.0
	_time_remaining = maxf(order_duration_seconds, 0.0)
	_is_player_inside = false
	_area.set_deferred("monitoring", true)
	if is_instance_valid(_panel):
		_panel.visible = true
	_person_sprite.modulate = Color.WHITE

	_rebuild_order_ui()
	_update_timer_progress()
	_update_delivery_state_visuals()
	return not _get_valid_entries().is_empty()

func set_patience_duration(duration_seconds: float) -> void:
	order_duration_seconds = maxf(duration_seconds, 0.0)
	_time_remaining = order_duration_seconds
	_update_timer_progress()

func set_seconds_before_next_order(delay_seconds: float) -> void:
	if delay_seconds <= 0.0:
		seconds_before_next_order = DEFAULT_NEXT_ORDER_DELAY_SECONDS
		return
	seconds_before_next_order = delay_seconds

func _process(delta: float) -> void:
	_resolve_references_if_missing()
	_update_next_order_cooldown(delta)
	_update_order_timer(delta)
	_update_delivery_state_visuals()
	_update_indicator_position()

func _on_area_body_entered(body: Node) -> void:
	if not _is_player_body(body):
		return
	_is_player_inside = true
	_try_fulfill_order()

func _on_area_body_exited(body: Node) -> void:
	if not _is_player_body(body):
		return
	_is_player_inside = false

func _try_fulfill_order() -> void:
	if _expired:
		return
	if _waiting_for_next_order:
		return
	if _inventory_grid == null:
		return
	
	var entries := _get_valid_entries()
	if entries.is_empty():
		return
	
	if not _inventory_grid.can_fulfill_order(entries):
		return
	
	if not _inventory_grid.fulfill_order(entries):
		return

	var patience_left_ratio := _get_patience_left_ratio()
	var tip_points := int(ceil(float(BASE_ORDER_POINTS) * patience_left_ratio))
	var points_awarded := BASE_ORDER_POINTS + tip_points
	order_fulfilled.emit(points_awarded, BASE_ORDER_POINTS, tip_points, patience_left_ratio)
	
	if one_shot_order:
		_fulfilled = true
		_area.set_deferred("monitoring", false)
		if is_instance_valid(_panel):
			_panel.visible = false
	else:
		_begin_waiting_for_next_order()
	_update_timer_progress()
	_person_sprite.modulate = Color(0.65, 1.0, 0.65, 1.0)

func _get_patience_left_ratio() -> float:
	if order_duration_seconds <= 0.0:
		return 1.0
	return clampf(_time_remaining / order_duration_seconds, 0.0, 1.0)

func _resolve_references_if_missing() -> void:
	if _player == null or not is_instance_valid(_player):
		_resolve_player()
	if _inventory_grid == null or not is_instance_valid(_inventory_grid):
		_resolve_inventory_grid()

func _resolve_references() -> void:
	_resolve_player()
	_resolve_inventory_grid()

func _resolve_player() -> void:
	if player_path != NodePath():
		var explicit_player := get_node_or_null(player_path)
		if explicit_player is Node2D:
			_player = explicit_player as Node2D
			return
	
	var player_from_group := get_tree().get_first_node_in_group("player_vehicle")
	if player_from_group is Node2D:
		_player = player_from_group as Node2D
		return
	
	var current_scene := get_tree().current_scene
	if current_scene != null:
		var fallback_player := current_scene.get_node_or_null("CarController")
		if fallback_player is Node2D:
			_player = fallback_player as Node2D

func _resolve_inventory_grid() -> void:
	if inventory_grid_path != NodePath():
		var explicit_grid := get_node_or_null(inventory_grid_path)
		if explicit_grid is ItemGrid:
			_inventory_grid = explicit_grid as ItemGrid
			return
	
	var grid_from_group := get_tree().get_first_node_in_group("inventory_grid")
	if grid_from_group is ItemGrid:
		_inventory_grid = grid_from_group as ItemGrid
		return
	
	var current_scene := get_tree().current_scene
	if current_scene != null:
		var fallback_grid := current_scene.get_node_or_null("GameUI/Inventory/CenterContainer/Inventory/MarginContainer/ItemGrid")
		if fallback_grid is ItemGrid:
			_inventory_grid = fallback_grid as ItemGrid

func _begin_waiting_for_next_order() -> void:
	_fulfilled = true
	_waiting_for_next_order = true
	_clear_active_order_requirements()
	var cooldown_seconds := seconds_before_next_order
	if cooldown_seconds <= 0.0:
		cooldown_seconds = DEFAULT_NEXT_ORDER_DELAY_SECONDS
	_next_order_cooldown_remaining = cooldown_seconds
	_next_order_ready_time_seconds = Time.get_ticks_msec() / 1000.0 + cooldown_seconds
	_area.set_deferred("monitoring", false)
	if is_instance_valid(_panel):
		_panel.visible = false

func _update_next_order_cooldown(_delta: float) -> void:
	if not _waiting_for_next_order:
		return
	var now_seconds := Time.get_ticks_msec() / 1000.0
	_next_order_cooldown_remaining = maxf(_next_order_ready_time_seconds - now_seconds, 0.0)
	if _next_order_cooldown_remaining > 0.0:
		return
	next_order_requested.emit(self)

func _is_player_body(body: Node) -> bool:
	if _player == null:
		return false
	if body == _player:
		return true
	if body.get_parent() == _player:
		return true
	return false

func _build_indicator_ui() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.layer = ui_layer
	add_child(_hud_layer)
	
	_hud_root = Control.new()
	_hud_root.name = "OrderIndicatorRoot"
	_hud_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(_hud_root)
	
	_panel = PanelContainer.new()
	_panel.name = "OrderIndicatorPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1.0, 1.0, 1.0, 0.88)
	style.corner_radius_top_left = 13
	style.corner_radius_top_right = 13
	style.corner_radius_bottom_right = 13
	style.corner_radius_bottom_left = 13
	style.content_margin_left = 10.0
	style.content_margin_top = 8.0
	style.content_margin_right = 10.0
	style.content_margin_bottom = 8.0
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.16)
	style.shadow_size = 2
	_panel.add_theme_stylebox_override("panel", style)
	
	var root_vbox := VBoxContainer.new()
	root_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	root_vbox.add_theme_constant_override("separation", 6)
	_panel.add_child(root_vbox)

	_timer_progress = ProgressBar.new()
	_timer_progress.name = "OrderTimerProgress"
	_timer_progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_timer_progress.min_value = 0.0
	_timer_progress.max_value = 100.0
	_timer_progress.value = 100.0
	_timer_progress.show_percentage = false
	_timer_progress.custom_minimum_size = Vector2(96.0, 8.0)
	_timer_progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var timer_track_style := StyleBoxFlat.new()
	timer_track_style.bg_color = Color(1.0, 1.0, 1.0, 0.85)
	timer_track_style.corner_radius_top_left = 4
	timer_track_style.corner_radius_top_right = 4
	timer_track_style.corner_radius_bottom_right = 4
	timer_track_style.corner_radius_bottom_left = 4
	var timer_fill_style := StyleBoxFlat.new()
	timer_fill_style.bg_color = Color(0.2, 0.74, 0.34, 0.95)
	timer_fill_style.corner_radius_top_left = 4
	timer_fill_style.corner_radius_top_right = 4
	timer_fill_style.corner_radius_bottom_right = 4
	timer_fill_style.corner_radius_bottom_left = 4
	_timer_progress.add_theme_stylebox_override("background", timer_track_style)
	_timer_progress.add_theme_stylebox_override("fill", timer_fill_style)
	root_vbox.add_child(_timer_progress)
	
	_item_row = HBoxContainer.new()
	_item_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_item_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_item_row.add_theme_constant_override("separation", 8)
	root_vbox.add_child(_item_row)
	
	_status_label = Label.new()
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.add_theme_font_size_override("font_size", 12)
	root_vbox.add_child(_status_label)
	
	_hud_root.add_child(_panel)

func _rebuild_order_ui() -> void:
	if not is_instance_valid(_item_row):
		return
	
	for child in _item_row.get_children():
		child.queue_free()
	
	for entry in _get_valid_entries():
		_item_row.add_child(_build_item_requirement_widget(entry))
	
	_panel.reset_size()
	_panel.size = _panel.get_combined_minimum_size()

func _clear_active_order_requirements() -> void:
	wanted_item_data.clear()
	wanted_quantities = PackedInt32Array()
	_rebuild_order_ui()

func _build_item_requirement_widget(entry: Dictionary) -> Control:
	var entry_box := HBoxContainer.new()
	entry_box.alignment = BoxContainer.ALIGNMENT_CENTER
	entry_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	entry_box.add_theme_constant_override("separation", 4)
	
	var icon_holder := PanelContainer.new()
	icon_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var icon_style := StyleBoxFlat.new()
	icon_style.bg_color = Color(0.94, 0.94, 0.94, 1.0)
	icon_style.corner_radius_top_left = 5
	icon_style.corner_radius_top_right = 5
	icon_style.corner_radius_bottom_right = 5
	icon_style.corner_radius_bottom_left = 5
	icon_style.content_margin_left = 4
	icon_style.content_margin_top = 4
	icon_style.content_margin_right = 4
	icon_style.content_margin_bottom = 4
	icon_holder.add_theme_stylebox_override("panel", icon_style)
	icon_holder.add_child(_build_item_icon(entry["item_data"]))
	entry_box.add_child(icon_holder)
	
	var quantity_label := Label.new()
	quantity_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	quantity_label.add_theme_font_size_override("font_size", 14)
	quantity_label.add_theme_color_override("font_color", Color.BLACK)
	quantity_label.text = "x%d" % int(entry["quantity"])
	entry_box.add_child(quantity_label)
	
	return entry_box

func _build_item_icon(item_data: ItemData) -> Control:
	if item_data != null and item_data.icon_texture != null:
		var texture_rect := TextureRect.new()
		texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_rect.texture = item_data.icon_texture
		texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		texture_rect.custom_minimum_size = Vector2(26.0, 26.0)
		return texture_rect
	
	return _build_fallback_shape_icon(item_data)

func _build_fallback_shape_icon(item_data: ItemData) -> Control:
	var icon_root := Control.new()
	icon_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	
	var shape: Array[Vector2i] = [Vector2i.ZERO]
	var color := Color(0.75, 0.75, 0.75, 1.0)
	if item_data != null:
		if not item_data.shape.is_empty():
			shape = item_data.shape
		color = item_data.item_color
	
	var bbox := _compute_shape_bounding_box(shape)
	var size_x := float(bbox.size.x * fallback_tile_size + fallback_tile_padding * 2)
	var size_y := float(bbox.size.y * fallback_tile_size + fallback_tile_padding * 2)
	icon_root.custom_minimum_size = Vector2(size_x, size_y)
	icon_root.size = icon_root.custom_minimum_size
	
	for tile in shape:
		var tile_rect := ColorRect.new()
		tile_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile_rect.color = color
		tile_rect.custom_minimum_size = Vector2(fallback_tile_size - 1, fallback_tile_size - 1)
		tile_rect.size = tile_rect.custom_minimum_size
		var local_tile := tile - bbox.position
		tile_rect.position = Vector2(
			local_tile.x * fallback_tile_size + fallback_tile_padding,
			local_tile.y * fallback_tile_size + fallback_tile_padding
		)
		icon_root.add_child(tile_rect)
	
	return icon_root

func _compute_shape_bounding_box(shape: Array[Vector2i]) -> Rect2i:
	if shape.is_empty():
		return Rect2i(0, 0, 1, 1)
	
	var min_x := shape[0].x
	var max_x := shape[0].x
	var min_y := shape[0].y
	var max_y := shape[0].y
	for tile in shape:
		min_x = min(min_x, tile.x)
		max_x = max(max_x, tile.x)
		min_y = min(min_y, tile.y)
		max_y = max(max_y, tile.y)
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)

func _update_delivery_state_visuals() -> void:
	if _waiting_for_next_order:
		if is_instance_valid(_status_label):
			_status_label.text = "Preparing next order..."
			_status_label.modulate = Color(0.45, 0.45, 0.45, 1.0)
		_person_sprite.modulate = Color(0.75, 0.75, 0.75, 1.0)
		return

	if _expired:
		if is_instance_valid(_status_label):
			_status_label.text = "Expired"
			_status_label.modulate = Color(0.45, 0.45, 0.45, 1.0)
		_person_sprite.modulate = Color(0.7, 0.7, 0.7, 1.0)
		return
	
	if _fulfilled and one_shot_order:
		if is_instance_valid(_status_label):
			_status_label.text = "Delivered"
			_status_label.modulate = Color(0.15, 0.55, 0.2, 1.0)
		return
	
	var can_deliver := false
	if _inventory_grid != null:
		can_deliver = _inventory_grid.can_fulfill_order(_get_valid_entries())
	
	if is_instance_valid(_status_label):
		_status_label.text = "Ready" if can_deliver else "Need items"
		_status_label.modulate = Color(0.15, 0.55, 0.2, 1.0) if can_deliver else Color(0.75, 0.18, 0.18, 1.0)
	
	if can_deliver:
		_person_sprite.modulate = Color(0.82, 1.0, 0.82, 1.0)
	else:
		_person_sprite.modulate = Color.WHITE
	
	if _is_player_inside:
		_try_fulfill_order()

func _update_indicator_position() -> void:
	if not is_instance_valid(_panel):
		return
	if _get_valid_entries().is_empty():
		_panel.visible = false
		return
	if (_fulfilled and one_shot_order) or _expired or _waiting_for_next_order:
		_panel.visible = false
		return
	
	var viewport_size := get_viewport_rect().size
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return
	
	_panel.visible = true
	_panel.reset_size()
	_panel.size = _panel.get_combined_minimum_size()
	var panel_size := _panel.size
	
	var world_anchor := global_position + world_indicator_offset
	var screen_anchor := _world_to_screen(world_anchor)
	var target_screen := screen_anchor
	var viewport_rect := Rect2(Vector2.ZERO, viewport_size)
	var is_anchor_on_screen := viewport_rect.has_point(screen_anchor)
	
	# Keep the panel fixed to the world anchor whenever that anchor is visible.
	# Clamp to the border only when the anchor is actually off-screen.
	if not is_anchor_on_screen:
		target_screen = _clamp_screen_point_to_border(screen_anchor, viewport_size, 0.0)
	elif not _is_player_close_enough():
		# While far away, keep it anchored when visible, exactly as requested.
		target_screen = screen_anchor
	
	var top_left := target_screen - panel_size * 0.5
	var min_top_left := Vector2.ZERO
	var max_top_left := viewport_size - panel_size
	
	# Keep the entire rectangle inside the camera view.
	if max_top_left.x < min_top_left.x:
		max_top_left.x = min_top_left.x
	if max_top_left.y < min_top_left.y:
		max_top_left.y = min_top_left.y
	
	top_left.x = clampf(top_left.x, min_top_left.x, max_top_left.x)
	top_left.y = clampf(top_left.y, min_top_left.y, max_top_left.y)
	_panel.position = Vector2(round(top_left.x), round(top_left.y))

func _is_player_close_enough() -> bool:
	if _player == null:
		return false
	return _player.global_position.distance_to(global_position) <= near_distance_for_world_anchor

func _world_to_screen(world_pos: Vector2) -> Vector2:
	var viewport := get_viewport()
	if viewport == null:
		return get_viewport_rect().size * 0.5
	var canvas_transform := viewport.get_canvas_transform()
	return canvas_transform * world_pos

func _clamp_screen_point_to_border(point: Vector2, viewport_size: Vector2, margin: float) -> Vector2:
	var center := viewport_size * 0.5
	var direction := point - center
	if direction.length_squared() < 0.0001:
		direction = Vector2.RIGHT
	
	var half_extents := viewport_size * 0.5 - Vector2.ONE * margin
	half_extents.x = max(half_extents.x, 1.0)
	half_extents.y = max(half_extents.y, 1.0)
	
	var tx: float = INF
	var ty: float = INF
	if absf(direction.x) > 0.001:
		tx = half_extents.x / absf(direction.x)
	if absf(direction.y) > 0.001:
		ty = half_extents.y / absf(direction.y)
	
	var t: float = min(tx, ty)
	t = min(t, 1.0)
	return center + direction * t

func _update_order_timer(delta: float) -> void:
	if _expired:
		return
	if _waiting_for_next_order:
		return
	if _fulfilled and one_shot_order:
		return
	if order_duration_seconds <= 0.0:
		return
	
	_time_remaining = maxf(_time_remaining - delta, 0.0)
	_update_timer_progress()
	if _time_remaining <= 0.0:
		_expire_order()

func _expire_order() -> void:
	if _expired:
		return
	_is_player_inside = false
	if one_shot_order:
		_expired = true
		_area.set_deferred("monitoring", false)
	else:
		_begin_waiting_for_next_order()
	_update_timer_progress()

func _update_timer_progress() -> void:
	if not is_instance_valid(_timer_progress):
		return
	if order_duration_seconds <= 0.0:
		_timer_progress.visible = false
		return
	
	var ratio := clampf(_time_remaining / order_duration_seconds, 0.0, 1.0)
	_timer_progress.value = ratio * 100.0
	_timer_progress.visible = not (_fulfilled and one_shot_order) and not _expired and not _waiting_for_next_order

func _get_valid_entries() -> Array:
	var valid_entries: Array = []
	for i in range(wanted_item_data.size()):
		var item_data := wanted_item_data[i]
		if item_data == null:
			continue
		var quantity := 1
		if i < wanted_quantities.size():
			quantity = int(wanted_quantities[i])
		quantity = max(quantity, 1)
		if quantity <= 0:
			continue
		valid_entries.append({
			"item_data": item_data,
			"quantity": quantity
		})
	return valid_entries
