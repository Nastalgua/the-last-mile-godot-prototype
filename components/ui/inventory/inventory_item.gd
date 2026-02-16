extends Control
class_name InventoryItem

signal picked_up(item: InventoryItem)
signal dropped(item: InventoryItem)
signal rotation_requested(item: InventoryItem)

const COOKING_BORDER_SHADER_PATH: String = "res://components/ui/inventory/cooking_border.gdshader"

@export var item_data: ItemData
@export var tile_size: int = 16

var grid_position: Vector2i = Vector2i.ZERO
var item_rotation: int = 0  # 0-3 representing 90 degree rotations
var shape_offset: Vector2i = Vector2i.ZERO
var is_being_dragged: bool = false
var drag_offset: Vector2i = Vector2i.ZERO
var previous_position: Vector2i = Vector2i.ZERO
var previous_rotation: int = 0
var is_valid_placement: bool = true
var is_locked: bool = false  # Locked when rotation is invalid

var tile_rects: Array[ColorRect] = []
var cooking_border_overlays: Array[ColorRect] = []
var is_cooking_preview_active: bool = false

func _ready() -> void:
	if item_data:
		_create_visual()
	
	mouse_filter = Control.MOUSE_FILTER_PASS

func _create_visual() -> void:
	# Clear existing tiles
	for rect in tile_rects:
		rect.queue_free()
	tile_rects.clear()
	for overlay in cooking_border_overlays:
		overlay.queue_free()
	cooking_border_overlays.clear()
	
	var shape = get_transformed_shape()
	var bbox = get_transformed_bounding_box()
	var shape_lookup: Dictionary = {}
	for tile_pos in shape:
		var local_tile_pos = tile_pos - Vector2i(bbox.position)
		shape_lookup[local_tile_pos] = true
	
	# Set the control size to match bounding box
	custom_minimum_size = Vector2(bbox.size.x * tile_size, bbox.size.y * tile_size)
	size = custom_minimum_size
	
	# Create visual tiles
	for tile_pos in shape:
		var rect = ColorRect.new()
		rect.color = item_data.item_color
		rect.size = Vector2(tile_size - 2, tile_size - 2)
		
		# Position relative to bounding box
		var local_pos = (tile_pos - Vector2i(bbox.position)) * tile_size + Vector2i(1, 1)
		rect.position = Vector2(local_pos)
		rect.mouse_filter = Control.MOUSE_FILTER_PASS
		
		add_child(rect)
		tile_rects.append(rect)
		
		var local_tile = tile_pos - Vector2i(bbox.position)
		_create_cooking_border_overlay(rect, local_tile, shape_lookup)

func _create_cooking_border_overlay(tile_rect: ColorRect, local_tile: Vector2i, shape_lookup: Dictionary) -> void:
	var overlay = ColorRect.new()
	overlay.color = Color(1.0, 1.0, 1.0, 1.0)
	overlay.position = Vector2.ZERO
	overlay.size = tile_rect.size
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.z_index = 1
	tile_rect.add_child(overlay)
	
	var border_material := ShaderMaterial.new()
	var border_shader := load(COOKING_BORDER_SHADER_PATH) as Shader
	if border_shader == null:
		overlay.visible = false
		cooking_border_overlays.append(overlay)
		return
	border_material.shader = border_shader
	
	var top_open = not shape_lookup.has(local_tile + Vector2i(0, -1))
	var right_open = not shape_lookup.has(local_tile + Vector2i(1, 0))
	var bottom_open = not shape_lookup.has(local_tile + Vector2i(0, 1))
	var left_open = not shape_lookup.has(local_tile + Vector2i(-1, 0))
	
	border_material.set_shader_parameter("show_top", 1.0 if top_open else 0.0)
	border_material.set_shader_parameter("show_right", 1.0 if right_open else 0.0)
	border_material.set_shader_parameter("show_bottom", 1.0 if bottom_open else 0.0)
	border_material.set_shader_parameter("show_left", 1.0 if left_open else 0.0)
	border_material.set_shader_parameter("tile_size", tile_rect.size)
	overlay.material = border_material
	overlay.visible = is_cooking_preview_active
	
	cooking_border_overlays.append(overlay)

func _gui_input(event: InputEvent) -> void:
	# Locked items can still be interacted with - it's OTHER items that are blocked
	if event is InputEventMouseButton:
		var mouse_event = event as InputEventMouseButton
		
		if mouse_event.button_index == MOUSE_BUTTON_LEFT:
			if mouse_event.pressed:
				if mouse_event.double_click:
					# Double click to rotate around clicked tile
					_handle_rotation_click()
				else:
					# Start dragging
					_start_drag()
			else:
				# Stop dragging
				if is_being_dragged:
					_stop_drag()
	
	elif event is InputEventMouseMotion and is_being_dragged:
		# Continue dragging
		get_viewport().set_input_as_handled()

func _handle_rotation_click() -> void:
	# Convert global mouse to this item's local space.
	# This avoids child-control local coordinate issues during bubbling.
	var local_mouse = get_global_mouse_position() - global_position
	var clicked_local_tile = Vector2i(floori(local_mouse.x / tile_size), floori(local_mouse.y / tile_size))
	
	# Get current shape and bounding box
	var current_shape = get_transformed_shape()
	var bbox = get_transformed_bounding_box()
	
	# Convert clicked local tile to shape coordinate
	var clicked_shape_coord = Vector2i(bbox.position) + clicked_local_tile
	
	# Check if this coordinate is actually part of the item's shape
	if clicked_shape_coord in current_shape:
		# Calculate the world position using the same formula as get_occupied_tiles
		var world_tile = grid_position + clicked_shape_coord - Vector2i(bbox.position)
		
		# Store info for the grid to use
		var click_data = {
			"clicked_shape_coord": clicked_shape_coord,
			"world_tile": world_tile
		}
		set_meta("rotation_click", click_data)
		
		# Emit rotation request
		rotation_requested.emit(self)

func _start_drag() -> void:
	# Convert global mouse to this item's local space.
	var local_mouse = get_global_mouse_position() - global_position
	var clicked_tile = Vector2i(floori(local_mouse.x / tile_size), floori(local_mouse.y / tile_size))
	drag_offset = clicked_tile
	
	previous_position = grid_position
	previous_rotation = item_rotation
	is_being_dragged = true
	
	z_index = 100  # Bring to front
	picked_up.emit(self)

func start_external_drag(initial_drag_offset: Vector2i) -> void:
	drag_offset = initial_drag_offset
	previous_position = grid_position
	previous_rotation = item_rotation
	is_being_dragged = true
	z_index = 100
	picked_up.emit(self)

func _stop_drag() -> void:
	is_being_dragged = false
	z_index = 0
	set_cooking_preview(false)
	dropped.emit(self)

func set_grid_position(pos: Vector2i, update_visual: bool = true) -> void:
	grid_position = pos
	if update_visual:
		position = Vector2(pos * tile_size)

func rotate_item() -> void:
	shape_offset = _rotate_clockwise(shape_offset)
	item_rotation = (item_rotation + 1) % 4
	_create_visual()

func rotate_around_shape_coord(pivot_shape_coord: Vector2i) -> void:
	# Keep the clicked tile fixed while rotating around it.
	var rotated_offset = _rotate_clockwise(shape_offset)
	var rotated_pivot = _rotate_clockwise(pivot_shape_coord)
	shape_offset = rotated_offset + pivot_shape_coord - rotated_pivot
	item_rotation = (item_rotation + 1) % 4
	_create_visual()

func revert_rotation() -> void:
	item_rotation = previous_rotation
	_create_visual()

func revert_position() -> void:
	grid_position = previous_position
	position = Vector2(previous_position * tile_size)

func set_valid_state(valid: bool) -> void:
	is_valid_placement = valid
	
	if valid:
		modulate = Color(0.7, 1.0, 0.7)  # Green tint
	else:
		modulate = Color(1.0, 0.5, 0.5)  # Red tint

func clear_tint() -> void:
	modulate = Color.WHITE

func set_cooking_preview(active: bool) -> void:
	is_cooking_preview_active = active
	for overlay in cooking_border_overlays:
		overlay.visible = active

func lock() -> void:
	is_locked = true
	modulate = Color(1.0, 0.5, 0.5)  # Red tint

func unlock() -> void:
	is_locked = false
	clear_tint()

func get_occupied_tiles() -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	var shape = get_transformed_shape()
	var bbox = get_transformed_bounding_box()
	
	for tile_pos in shape:
		var world_tile = grid_position + tile_pos - bbox.position
		tiles.append(world_tile)
	
	return tiles

func get_transformed_shape() -> Array[Vector2i]:
	var rotated = item_data.get_rotated_shape(item_rotation)
	var transformed: Array[Vector2i] = []
	for tile in rotated:
		transformed.append(tile + shape_offset)
	return transformed

func get_transformed_bounding_box() -> Rect2i:
	var shape = get_transformed_shape()
	if shape.is_empty():
		return Rect2i(0, 0, 1, 1)
	
	var min_x = shape[0].x
	var max_x = shape[0].x
	var min_y = shape[0].y
	var max_y = shape[0].y
	
	for tile in shape:
		min_x = min(min_x, tile.x)
		max_x = max(max_x, tile.x)
		min_y = min(min_y, tile.y)
		max_y = max(max_y, tile.y)
	
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)

func _rotate_clockwise(point: Vector2i) -> Vector2i:
	return Vector2i(-point.y, point.x)
