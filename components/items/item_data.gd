extends Resource
class_name ItemData

## Defines an item's shape and visual properties

@export var item_name: String = "Item"
@export var item_color: Color = Color.WHITE
@export var icon_texture: Texture2D
@export var abbreviation: String = ""

## Shape defined as an array of Vector2i relative to origin (0,0)
## Example: [Vector2i(0,0), Vector2i(1,0), Vector2i(0,1)] for an L-shape
@export var shape: Array[Vector2i] = [Vector2i(0, 0)]

func get_abbreviation() -> String:
	if abbreviation != "":
		return abbreviation
	if item_name != "":
		return item_name.left(1).to_upper()
	return "?"

## Get shape rotated by 90 degrees clockwise (always from original shape)
func get_rotated_shape(rotations: int) -> Array[Vector2i]:
	var rotated: Array[Vector2i] = []
	
	# Normalize rotations to 0-3
	rotations = rotations % 4
	if rotations < 0:
		rotations += 4
	
	# Rotate each tile around origin (0,0)
	for tile in shape:
		var rotated_tile = tile
		
		# Rotate 90 degrees clockwise for each rotation
		for i in rotations:
			var temp = rotated_tile
			rotated_tile = Vector2i(-temp.y, temp.x)
		
		rotated.append(rotated_tile)
	
	return rotated

func get_bounding_box(rotations: int = 0) -> Rect2i:
	var rotated = get_rotated_shape(rotations)
	if rotated.is_empty():
		return Rect2i(0, 0, 1, 1)
	
	var min_x = rotated[0].x
	var max_x = rotated[0].x
	var min_y = rotated[0].y
	var max_y = rotated[0].y
	
	for tile in rotated:
		min_x = min(min_x, tile.x)
		max_x = max(max_x, tile.x)
		min_y = min(min_y, tile.y)
		max_y = max(max_y, tile.y)
	
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)
