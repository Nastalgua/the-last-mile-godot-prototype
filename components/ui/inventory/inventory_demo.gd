extends Node

@export var item_grid: ItemGrid

# Example item resources
@export var pistol_data: ItemData
@export var shotgun_data: ItemData
@export var herb_data: ItemData
@export var tetris_l_data: ItemData
@export var t_shape_data: ItemData

const EXAMPLE_RECIPE_PATHS: Array[String] = [
	"res://components/ui/inventory/example_recipes/herb_pair_to_pistol_recipe.tres",
	"res://components/ui/inventory/example_recipes/pistol_and_shotgun_to_t_shape_recipe.tres",
	"res://components/ui/inventory/example_recipes/tetris_l_and_t_shape_to_shotgun_recipe.tres",
	"res://components/ui/inventory/example_recipes/pistol_and_tetris_l_to_herb_recipe.tres"
]

func _ready() -> void:
	if item_grid:
		# item_grid.crafting_recipes = _load_example_recipes()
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
	print("- Crafting recipes loaded from components/ui/inventory/example_recipes")

func _load_example_recipes() -> Array[CraftingRecipe]:
	var recipes: Array[CraftingRecipe] = []
	for recipe_path in EXAMPLE_RECIPE_PATHS:
		var recipe_resource = load(recipe_path)
		if recipe_resource is CraftingRecipe:
			recipes.append(recipe_resource)
	return recipes
