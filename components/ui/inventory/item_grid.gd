extends Control
class_name ItemGrid

@export var inventory_slot_scene: PackedScene
@export var grid_dimensions: Vector2i = Vector2i(8, 8)
@export var tile_size: int = 16
@export var debug_cooking: bool = false
@export var crafting_recipes: Array[CraftingRecipe] = []

var slots: Array[ColorRect] = []
var items: Array[InventoryItem] = []
var dragged_item: InventoryItem = null
var locked_item: InventoryItem = null # Item with invalid rotation
var cooking_initiated: bool = false
var current_cooking_items: Array[InventoryItem] = []

func _ready() -> void:
	add_to_group("inventory_grid")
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

func add_item(item_data: ItemData, grid_pos: Vector2i, item_rotation_steps: int = 0) -> InventoryItem:
	var item = InventoryItem.new()
	item.item_data = item_data
	item.tile_size = tile_size
	item.grid_position = grid_pos
	item.item_rotation = ((item_rotation_steps % 4) + 4) % 4
	
	item.picked_up.connect(_on_item_picked_up)
	item.dropped.connect(_on_item_dropped)
	item.rotation_requested.connect(_on_item_rotation_requested)
	
	add_child(item)
	items.append(item)
	
	item.set_grid_position(grid_pos)
	
	return item

func begin_external_drag(item_data: ItemData) -> void:
	if item_data == null:
		return
	if locked_item != null:
		return
	if dragged_item != null:
		return

	var mouse_pos := get_local_mouse_position()
	var mouse_tile := Vector2i(int(mouse_pos.x / tile_size), int(mouse_pos.y / tile_size))

	var item := add_item(item_data, mouse_tile)
	item.set_meta("destroy_on_invalid_drop", true)
	item.start_external_drag(Vector2i.ZERO)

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

	var connected_items_snapshot: Array[InventoryItem] = []
	if cooking_initiated:
		connected_items_snapshot = current_cooking_items.duplicate()

	cooking_initiated = false
	current_cooking_items.clear()
	_clear_all_cooking_previews()

	var is_valid = _validate_item_placement(item)

	if not is_valid:
		var destroy_on_invalid_drop := bool(item.get_meta("destroy_on_invalid_drop", false))
		if destroy_on_invalid_drop:
			if items.has(item):
				items.erase(item)
			item.queue_free()
		else:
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
		if item.has_meta("destroy_on_invalid_drop"):
			item.remove_meta("destroy_on_invalid_drop")
		
		_try_craft_connection(item, connected_items_snapshot)
	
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
		var touch_drag_active := false
		if dragged_item.has_method("is_touch_drag_active"):
			touch_drag_active = bool(dragged_item.call("is_touch_drag_active"))
		if dragged_item.is_being_dragged and not touch_drag_active and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			dragged_item._stop_drag()

func _update_dragged_item() -> void:
	var pointer_global := get_viewport().get_mouse_position()
	if dragged_item != null and dragged_item.has_method("get_current_pointer_global_position"):
		pointer_global = dragged_item.call("get_current_pointer_global_position")
	var mouse_pos: Vector2 = pointer_global - global_position
	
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

func get_item_count_map() -> Dictionary:
	var counts: Dictionary = {}
	for item in items:
		if item == null or item.item_data == null:
			continue
		var key := _get_item_data_key(item.item_data)
		counts[key] = int(counts.get(key, 0)) + 1
	return counts

func can_fulfill_order(order_entries: Array) -> bool:
	if order_entries.is_empty():
		return true
	
	var counts := get_item_count_map()
	for entry in order_entries:
		if entry == null:
			return false
		
		var item_data := _get_order_entry_item_data(entry)
		var quantity: int = _get_order_entry_quantity(entry)
		if item_data == null or quantity <= 0:
			return false
		
		var key := _get_item_data_key(item_data)
		if int(counts.get(key, 0)) < quantity:
			return false
	return true

func fulfill_order(order_entries: Array) -> bool:
	if not can_fulfill_order(order_entries):
		return false
	
	var pending_by_key: Dictionary = {}
	for entry in order_entries:
		var item_data := _get_order_entry_item_data(entry)
		var quantity: int = _get_order_entry_quantity(entry)
		pending_by_key[_get_item_data_key(item_data)] = quantity
	
	var items_to_remove: Array[InventoryItem] = []
	for item in items:
		if item == null or item.item_data == null:
			continue
		var key := _get_item_data_key(item.item_data)
		var remaining: int = int(pending_by_key.get(key, 0))
		if remaining <= 0:
			continue
		items_to_remove.append(item)
		pending_by_key[key] = remaining - 1
	
	for remaining_count in pending_by_key.values():
		if int(remaining_count) > 0:
			return false
	
	for removed_item in items_to_remove:
		if removed_item == null:
			continue
		if dragged_item == removed_item:
			dragged_item = null
		if locked_item == removed_item:
			locked_item = null
		if items.has(removed_item):
			items.erase(removed_item)
		removed_item.queue_free()
	
	cooking_initiated = false
	current_cooking_items.clear()
	_clear_all_cooking_previews()
	return true

func _get_item_data_key(item_data: ItemData) -> String:
	if item_data == null:
		return ""
	if item_data.resource_path != "":
		return item_data.resource_path
	return "instance_%s" % str(item_data.get_instance_id())

func _get_order_entry_item_data(entry: Variant) -> ItemData:
	if entry is Dictionary:
		return entry.get("item_data", null) as ItemData
	if entry is Object:
		return entry.get("item_data") as ItemData
	return null

func _get_order_entry_quantity(entry: Variant) -> int:
	if entry is Dictionary:
		return int(entry.get("quantity", 0))
	if entry is Object:
		return int(entry.get("quantity", 0))
	return 0

func _try_craft_connection(dropped_item: InventoryItem, connected_items: Array[InventoryItem]) -> bool:
	if crafting_recipes.is_empty():
		return false

	var connected_group: Array[InventoryItem] = []
	connected_group.append(dropped_item)
	for item in connected_items:
		if item == null or item == dropped_item:
			continue
		if not connected_group.has(item):
			connected_group.append(item)

	if connected_group.is_empty():
		return false

	var recipe = _find_matching_recipe_for_items(connected_group)
	if recipe == null:
		return false

	_execute_crafting_recipe(recipe, connected_group)
	return true

func _find_matching_recipe_for_items(connection_items: Array[InventoryItem]) -> Resource:
	var connected_item_data: Array[ItemData] = []
	for item in connection_items:
		if item == null or item.item_data == null:
			continue
		connected_item_data.append(item.item_data)

	for recipe in crafting_recipes:
		if recipe == null:
			continue
		if not recipe.has_method("matches_input_items"):
			continue
		if recipe.matches_input_items(connected_item_data):
			return recipe

	return null

func _execute_crafting_recipe(recipe: Resource, consumed_items: Array[InventoryItem]) -> void:
	if not recipe.has_method("matches_input_items"):
		return
	if recipe.output_item == null:
		return

	var consumed_tile_set: Dictionary = {}
	for consumed_item in consumed_items:
		if consumed_item == null:
			continue
		for tile in consumed_item.get_occupied_tiles():
			consumed_tile_set[tile] = true

	# Remove consumed items first, then search for output placement around remaining items.
	for consumed_item in consumed_items:
		if consumed_item == null:
			continue
		if items.has(consumed_item):
			items.erase(consumed_item)
		consumed_item.queue_free()

	var output_placement: Variant = _find_best_output_placement(recipe.output_item, consumed_tile_set)
	if output_placement != null:
		add_item(recipe.output_item, output_placement["position"], output_placement["rotation"])
		_debug_cooking(
			"Crafted '%s' at %s (rot=%d)"
			% [recipe.output_item.item_name, str(output_placement["position"]), int(output_placement["rotation"])]
		)
		return

	# No valid fit: spawn in the "best invalid" position and lock interactions
	# to this output item until the player places it somewhere valid.
	var invalid_output_placement: Variant = _find_best_invalid_output_placement(recipe.output_item)
	var crafted_item := add_item(
		recipe.output_item,
		invalid_output_placement["position"],
		invalid_output_placement["rotation"]
	)
	locked_item = crafted_item
	crafted_item.lock()
	_debug_cooking(
		"Crafted '%s' in invalid fallback position %s (rot=%d); item locked until moved to valid space."
		% [
			recipe.output_item.item_name,
			str(invalid_output_placement["position"]),
			int(invalid_output_placement["rotation"])
		]
	)

func _find_best_output_placement(output_item_data: ItemData, consumed_tile_set: Dictionary) -> Variant:
	if output_item_data == null:
		return null

	var fallback_valid_position := Vector2i(-1, -1)
	var fallback_valid_rotation := 0

	for y in range(grid_dimensions.y):
		for x in range(grid_dimensions.x):
			var candidate_position := Vector2i(x, y)
			for rot in range(4):
				var output_bbox := output_item_data.get_bounding_box(rot)
				if output_bbox.size.x <= 0 or output_bbox.size.y <= 0:
					continue

				if candidate_position.x + output_bbox.size.x > grid_dimensions.x:
					continue
				if candidate_position.y + output_bbox.size.y > grid_dimensions.y:
					continue

				var output_tiles := _get_item_data_tiles_at_position(output_item_data, candidate_position, rot)
				if _tiles_overlap_existing_items(output_tiles):
					continue

				# Track first globally valid fallback (top-left scan order, then rotation).
				if fallback_valid_position == Vector2i(-1, -1):
					fallback_valid_position = candidate_position
					fallback_valid_rotation = rot

				var is_perfect := true
				for tile in output_tiles:
					if not consumed_tile_set.has(tile):
						is_perfect = false
						break

				# First priority: exact fit entirely within consumed tiles.
				# Scan is top-left to bottom-right, then rotation 0..3 for tie-break.
				if is_perfect:
					return {
						"position": candidate_position,
						"rotation": rot
					}

	# If no perfect consumed-tile fit exists, use any valid spot.
	if fallback_valid_position != Vector2i(-1, -1):
		return {
			"position": fallback_valid_position,
			"rotation": fallback_valid_rotation
		}
	return null

func _get_item_data_tiles_at_position(item_data: ItemData, grid_pos: Vector2i, rotation_steps: int = 0) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	var shape := item_data.get_rotated_shape(rotation_steps)
	var bbox := item_data.get_bounding_box(rotation_steps)
	for tile_pos in shape:
		tiles.append(grid_pos + tile_pos - bbox.position)
	return tiles

func _tiles_overlap_existing_items(candidate_tiles: Array[Vector2i]) -> bool:
	for existing_item in items:
		if existing_item == null:
			continue
		var existing_tiles = existing_item.get_occupied_tiles()
		for tile in candidate_tiles:
			if tile in existing_tiles:
				return true
	return false

func _find_best_invalid_output_placement(output_item_data: ItemData) -> Variant:
	if output_item_data == null:
		return {
			"position": Vector2i.ZERO,
			"rotation": 0
		}

	var occupied_tiles: Dictionary = {}
	for existing_item in items:
		if existing_item == null:
			continue
		for tile in existing_item.get_occupied_tiles():
			occupied_tiles[tile] = true

	var best_position := Vector2i.ZERO
	var best_rotation := 0
	var best_empty_coverage := -1

	for rot in range(4):
		var output_bbox := output_item_data.get_bounding_box(rot)
		var min_x := -output_bbox.size.x + 1
		var min_y := -output_bbox.size.y + 1
		var max_x := grid_dimensions.x - 1
		var max_y := grid_dimensions.y - 1

		for y in range(min_y, max_y + 1):
			for x in range(min_x, max_x + 1):
				var candidate_position := Vector2i(x, y)
				var output_tiles := _get_item_data_tiles_at_position(output_item_data, candidate_position, rot)

				var empty_coverage := 0
				var has_in_bounds_tile := false
				for tile in output_tiles:
					var in_bounds := tile.x >= 0 and tile.x < grid_dimensions.x and tile.y >= 0 and tile.y < grid_dimensions.y
					if not in_bounds:
						continue
					has_in_bounds_tile = true
					if not occupied_tiles.has(tile):
						empty_coverage += 1

				if not has_in_bounds_tile:
					continue

				if empty_coverage > best_empty_coverage:
					best_empty_coverage = empty_coverage
					best_position = candidate_position
					best_rotation = rot
				elif empty_coverage == best_empty_coverage:
					if candidate_position.y < best_position.y or (candidate_position.y == best_position.y and candidate_position.x < best_position.x):
						best_position = candidate_position
						best_rotation = rot
					elif candidate_position == best_position and rot < best_rotation:
						best_rotation = rot

	return {
		"position": best_position,
		"rotation": best_rotation
	}
