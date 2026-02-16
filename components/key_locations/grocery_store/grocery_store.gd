extends StaticBody2D
class_name GroceryStore

signal player_presence_changed(store: GroceryStore, is_inside: bool)

@export var bar_items: Array[ItemData] = []
@export var player_path: NodePath

@onready var _area: Area2D = $Area2D

var _player: Node2D

func _ready() -> void:
	add_to_group("grocery_store")
	_resolve_player()
	_area.body_entered.connect(_on_area_body_entered)
	_area.body_exited.connect(_on_area_body_exited)

func _on_area_body_entered(body: Node) -> void:
	if not _is_player_body(body):
		return
	player_presence_changed.emit(self, true)

func _on_area_body_exited(body: Node) -> void:
	if not _is_player_body(body):
		return
	player_presence_changed.emit(self, false)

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

func _is_player_body(body: Node) -> bool:
	if _player == null:
		return false
	if body == _player:
		return true
	if body.get_parent() == _player:
		return true
	return false
