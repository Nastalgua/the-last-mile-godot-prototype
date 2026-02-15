extends Node

@export var item_grid: ItemGrid

# Example item resources
@export var pistol_data: ItemData
@export var shotgun_data: ItemData
@export var herb_data: ItemData
@export var tetris_l_data: ItemData
@export var t_shape_data: ItemData

func _ready() -> void:
	if item_grid:
		# Add some test items to the inventory
		if pistol_data:
			item_grid.add_item(pistol_data, Vector2i(1, 1))
		
		if shotgun_data:
			item_grid.add_item(shotgun_data, Vector2i(4, 1))
		
		if herb_data:
			item_grid.add_item(herb_data, Vector2i(7, 1))
			item_grid.add_item(herb_data.duplicate(), Vector2i(7, 2))
		
		if tetris_l_data:
			item_grid.add_item(tetris_l_data, Vector2i(1, 4))
		
		if t_shape_data:
			item_grid.add_item(t_shape_data, Vector2i(5, 5))
	
	print("Inventory Demo Controls:")
	print("- Click and drag items to move them")
	print("- Double-click any tile to rotate around that tile")
	print("- Green tint = valid placement while dragging")
	print("- Red tint = invalid placement")
	print("- Invalid rotation locks OTHER items (but you can still move/rotate the locked one)")
	print("- Move locked item to valid position to unlock")
