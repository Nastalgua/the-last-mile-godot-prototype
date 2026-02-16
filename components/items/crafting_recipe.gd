extends Resource
class_name CraftingRecipe

## Defines crafting conversion from connected input items to one output item.

@export var recipe_name: String = "Crafting Recipe"
@export var input_items: Array[ItemData] = []
@export var output_item: ItemData

func matches_input_items(connected_items: Array[ItemData]) -> bool:
	if input_items.is_empty() or output_item == null:
		return false
	return _build_item_count_map(input_items) == _build_item_count_map(connected_items)

func _build_item_count_map(item_list: Array[ItemData]) -> Dictionary:
	var counts: Dictionary = {}
	for item_data in item_list:
		if item_data == null:
			continue
		var key := _get_item_key(item_data)
		counts[key] = int(counts.get(key, 0)) + 1
	return counts

func _get_item_key(item_data: ItemData) -> String:
	var shape_parts: Array[String] = []
	for tile in item_data.shape:
		shape_parts.append("%d:%d" % [tile.x, tile.y])
	var shape_key := ",".join(shape_parts)
	# Use a content-based key so duplicated resources match their source asset.
	return "%s|%s|%s" % [item_data.item_name, str(item_data.item_color), shape_key]
