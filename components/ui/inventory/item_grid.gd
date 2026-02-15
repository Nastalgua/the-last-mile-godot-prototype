extends Control
class_name ItemGrid

@export var inventory_slot_scene: PackedScene
@export var grid_dimensions: Vector2i = Vector2i(8, 8)
@export var tile_size: int = 16
@export var debug_cooking: bool = false

var slots: Array[ColorRect] = []
var items: Array[InventoryItem] = []
var dragged_item: InventoryItem = null
var locked_item: InventoryItem = null # Item with invalid rotation
var cooking_initiated: bool = false
var current_cooking_items: Array[InventoryItem] = []

func _ready() -> void:
	create_slots()
	custom_minimum_size = Vector2(grid_dimensions.x * tile_size, grid_dimensions.y * tile_size)

func create_slots() -> void:
	# Clear existing slots
	for slot in slots:
		slot.queue_free()
	slots.clear()
	
	# Create background grid
	for y in grid_dimensions.y:
		for x in grid_dimensions.x:
			var slot = ColorRect.new()
			slot.custom_minimum_size = Vector2(tile_size - 2, tile_size - 2)
			slot.size = slot.custom_minimum_size
			slot.position = Vector2(x * tile_size + 1, y * tile_size + 1)
			slot.color = Color(0.2, 0.2, 0.2, 0.5)
			add_child(slot)
			slots.append(slot)

func add_item(item_data: ItemData, grid_pos: Vector2i) -> InventoryItem:
	var item = InventoryItem.new()
	item.item_data = item_data
	item.tile_size = tile_size
	item.grid_position = grid_pos
	
	item.picked_up.connect(_on_item_picked_up)
	item.dropped.connect(_on_item_dropped)
	item.rotation_requested.connect(_on_item_rotation_requested)
	
	add_child(item)
	items.append(item)
	
	item.set_grid_position(grid_pos)
	
	return item

func _on_item_picked_up(item: InventoryItem) -> void:
	if locked_item != null and locked_item != item:
		# Can't pick up other items when one is locked
		item._stop_drag()
		return
	
	dragged_item = item
	cooking_initiated = false
	current_cooking_items.clear()
	_clear_all_cooking_previews()

func _on_item_dropped(item: InventoryItem) -> void:
	if item != dragged_item:
		return
	
	cooking_initiated = false
	current_cooking_items.clear()
	_clear_all_cooking_previews()
	
	var is_valid = _validate_item_placement(item)
	
	if not is_valid:
		# Revert to previous position
		item.revert_position()
		# If item is locked, keep the red tint
		if locked_item == item:
			item.lock()
		else:
			item.clear_tint()
	else:
		# Valid placement - if this was the locked item, unlock it
		if locked_item == item:
			locked_item = null
			item.unlock()
		else:
			item.clear_tint()
	
	dragged_item = null

func _on_item_rotation_requested(item: InventoryItem) -> void:
	if locked_item != null and locked_item != item:
		# Can't rotate other items when one is locked
		return
	
	# Get the rotation click data
	var click_data = item.get_meta("rotation_click", null)
	if click_data == null:
		return
	
	var clicked_shape_coord = click_data["clicked_shape_coord"]
	var world_tile = click_data["world_tile"]

	# Rotate around the clicked tile in shape coordinates.
	item.rotate_around_shape_coord(clicked_shape_coord)
	
	# Keep clicked tile on the same world grid position.
	var new_bbox = item.get_transformed_bounding_box()
	var clicked_tile_offset = clicked_shape_coord - new_bbox.position
	item.grid_position = world_tile - clicked_tile_offset
	item.position = Vector2(item.grid_position * tile_size)
	
	var is_valid = _validate_item_placement(item)
	
	if not is_valid:
		# Lock the item and prevent other interactions
		locked_item = item
		item.lock()
	else:
		# Valid placement - update previous rotation and unlock if it was locked
		item.previous_rotation = item.item_rotation
		if locked_item == item:
			locked_item = null
			item.unlock()
	
	# Clean up metadata
	item.remove_meta("rotation_click")

func _process(_delta: float) -> void:
	if dragged_item:
		_update_dragged_item()

func _update_dragged_item() -> void:
	var mouse_pos = get_local_mouse_position()
	
	# Calculate grid position based on mouse and drag offset
	var tile_pos = Vector2i(int(mouse_pos.x / tile_size), int(mouse_pos.y / tile_size))
	var new_grid_pos = tile_pos - dragged_item.drag_offset
	
	var overlapping_items = _get_overlapping_items_at_position(dragged_item, new_grid_pos)
	if not overlapping_items.is_empty():
		# Collision starts/continues cooking. Keep dragged item at its last valid position.
		if not cooking_initiated:
			_debug_cooking("Cooking initiated. Candidate pos: %s" % str(new_grid_pos))
		cooking_initiated = true
		_track_cooking_item_under_cursor(tile_pos)
	else:
		# No collision -> cooking is disabled and dragging is free.
		if cooking_initiated:
			_debug_cooking("Cooking cleared. Candidate pos now non-colliding: %s" % str(new_grid_pos))
		cooking_initiated = false
		current_cooking_items.clear()
		dragged_item.set_grid_position(new_grid_pos)
	
	_update_cooking_previews()
	
	# Validate and update visual feedback
	var is_valid = _validate_item_placement(dragged_item)
	dragged_item.set_valid_state(is_valid)

func _has_overlap_with_other_items(item: InventoryItem) -> bool:
	var occupied_tiles = item.get_occupied_tiles()
	for other_item in items:
		if other_item == item:
			continue
		
		var other_tiles = other_item.get_occupied_tiles()
		for tile in occupied_tiles:
			if tile in other_tiles:
				return true
	return false

func _has_overlap_with_other_items_at_position(item: InventoryItem, grid_pos: Vector2i) -> bool:
	return not _get_overlapping_items_at_position(item, grid_pos).is_empty()

func _get_occupied_tiles_at_position(item: InventoryItem, grid_pos: Vector2i) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	var shape = item.get_transformed_shape()
	var bbox = item.get_transformed_bounding_box()
	
	for tile_pos in shape:
		var world_tile = grid_pos + tile_pos - bbox.position
		tiles.append(world_tile)
	
	return tiles

func _get_overlapping_items_at_position(item: InventoryItem, grid_pos: Vector2i) -> Array[InventoryItem]:
	var overlapping_items: Array[InventoryItem] = []
	var occupied_tiles = _get_occupied_tiles_at_position(item, grid_pos)
	
	for other_item in items:
		if other_item == item:
			continue
		
		var other_tiles = other_item.get_occupied_tiles()
		for tile in occupied_tiles:
			if tile in other_tiles:
				overlapping_items.append(other_item)
				break
	
	return overlapping_items

func _get_item_at_tile(tile: Vector2i) -> InventoryItem:
	for other_item in items:
		if other_item == dragged_item:
			continue
		if tile in other_item.get_occupied_tiles():
			return other_item
	return null

func _track_cooking_item_under_cursor(cursor_tile: Vector2i) -> void:
	var hovered_item = _get_item_at_tile(cursor_tile)
	if hovered_item == null:
		return
	if current_cooking_items.is_empty():
		current_cooking_items.append(hovered_item)
		_debug_cooking("Connected item under cursor tile %s: %s" % [str(cursor_tile), _describe_item(hovered_item)])
		return
	
	var last_idx = current_cooking_items.size() - 1
	var latest_item = current_cooking_items[last_idx]
	if hovered_item == latest_item:
		return
	
	# Backtrack one step: going back to the previous connected item removes the latest.
	if current_cooking_items.size() >= 2:
		var prev_item = current_cooking_items[current_cooking_items.size() - 2]
		if hovered_item == prev_item:
			var removed_item = current_cooking_items.pop_back()
			_debug_cooking("Backtracked over %s. Removed latest connection: %s" % [_describe_item(prev_item), _describe_item(removed_item)])
			return
	
	# Avoid duplicates when revisiting an already-connected item out of order.
	if current_cooking_items.has(hovered_item):
		return
	
	current_cooking_items.append(hovered_item)
	_debug_cooking("Connected item under cursor tile %s: %s" % [str(cursor_tile), _describe_item(hovered_item)])

func _update_cooking_previews() -> void:
	_clear_all_cooking_previews()
	if dragged_item == null:
		return
	if not cooking_initiated:
		return
	
	dragged_item.set_cooking_preview(true)
	for cooking_item in current_cooking_items:
		cooking_item.set_cooking_preview(true)

func _clear_all_cooking_previews() -> void:
	for item in items:
		item.set_cooking_preview(false)

func _debug_cooking(message: String) -> void:
	if not debug_cooking:
		return
	print("[Cooking] %s" % message)

func _describe_item(item: InventoryItem) -> String:
	if item == null:
		return "<null>"
	if item.item_data != null:
		return "ItemData(%s)@%s" % [item.item_data.resource_path, str(item.grid_position)]
	return "InventoryItem@%s" % str(item.grid_position)

func _validate_item_placement(item: InventoryItem) -> bool:
	var occupied_tiles = item.get_occupied_tiles()
	
	# Check if all tiles are within bounds
	for tile in occupied_tiles:
		if tile.x < 0 or tile.x >= grid_dimensions.x or tile.y < 0 or tile.y >= grid_dimensions.y:
			return false
	
	# Check if tiles overlap with other items
	if _has_overlap_with_other_items(item):
		return false
	
	return true
