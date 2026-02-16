extends Control

enum Difficulty {
	EASY,
	NORMAL,
	HARD
}

@export_file("*.tscn") var play_scene_path: String = "res://scenes/main.tscn"

@onready var _play_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/PlayButton
@onready var _easy_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyButtons/EasyButton
@onready var _normal_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyButtons/NormalButton
@onready var _hard_button: Button = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyButtons/HardButton

var selected_difficulty: int = Difficulty.NORMAL

func _ready() -> void:
	_play_button.pressed.connect(_on_play_pressed)
	_easy_button.toggled.connect(_on_easy_toggled)
	_normal_button.toggled.connect(_on_normal_toggled)
	_hard_button.toggled.connect(_on_hard_toggled)

func _on_play_pressed() -> void:
	# Store the selected difficulty for later scene access.
	get_tree().set_meta("difficulty", selected_difficulty)
	get_tree().change_scene_to_file(play_scene_path)

func _on_easy_toggled(is_pressed: bool) -> void:
	if is_pressed:
		selected_difficulty = Difficulty.EASY

func _on_normal_toggled(is_pressed: bool) -> void:
	if is_pressed:
		selected_difficulty = Difficulty.NORMAL

func _on_hard_toggled(is_pressed: bool) -> void:
	if is_pressed:
		selected_difficulty = Difficulty.HARD
