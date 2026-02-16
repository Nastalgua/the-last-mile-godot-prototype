extends Control
class_name StoreItemBar

@export var slide_distance: float = 28.0
@export var slide_duration: float = 0.2
@export var panel_spacing_from_inventory: float = 10.0
@export var inventory_panel_path: NodePath = NodePath("../Inventory")

@export_group("Slot Layout")
@export_range(28, 120, 1) var slot_size: int = 56
@export_range(2, 20, 1) var slot_padding: int = 5
@export_range(0, 16, 1) var slot_gap: int = 4
@export_range(12, 96, 1) var icon_size_px: int = 46

@export_group("Fallback Icon")
@export_range(4, 24, 1) var fallback_tile_size: int = 12
@export_range(1, 4, 1) var fallback_tile_padding: int = 1

var _items: Array[ItemData] = []
var _item_grid: ItemGrid
var _inventory_panel: Control
var _root_panel: PanelContainer
var _slot_row: HBoxContainer
var _bar_tween: Tween
var _is_shown: bool = false
var _base_y: float = 0.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	modulate.a = 0.0
	_build_ui()
	_resolve_item_grid()
	_resolve_inventory_panel()
	_update_layout_from_parent()

	var parent_control := get_parent() as Control
	if parent_control != null:
		parent_control.resized.connect(_update_layout_from_parent)
	if _inventory_panel != null:
		_inventory_panel.resized.connect(_update_layout_from_parent)

func _process(_delta: float) -> void:
	# Keep the bar glued under the inventory panel even if layout updates late.
	if _is_shown or visible:
		_update_layout_from_parent()

func set_items(items: Array[ItemData]) -> void:
	_items.clear()
	for item_data in items:
		if item_data != null:
			_items.append(item_data)
	_rebuild_slots()
	_update_layout_from_parent()

func clear_items() -> void:
	_items.clear()
	_rebuild_slots()

func set_bar_visible(should_show: bool, animate: bool = true) -> void:
	_update_layout_from_parent()
	_is_shown = should_show

	if is_instance_valid(_bar_tween):
		_bar_tween.kill()

	if should_show:
		if animate:
			# Wait one deferred tick so anchors/layout settle before showing.
			visible = false
			modulate.a = 0.0
			call_deferred("_show_after_layout", true)
		else:
			_show_after_layout(false)
		return

	if animate and visible:
		_bar_tween = create_tween()
		_bar_tween.set_trans(Tween.TRANS_CUBIC)
		_bar_tween.set_ease(Tween.EASE_IN)
		_bar_tween.tween_property(self, "modulate:a", 0.0, slide_duration)
		_bar_tween.finished.connect(func() -> void:
			if not _is_shown:
				visible = false
		)
	else:
		visible = false
		modulate.a = 0.0

func _show_after_layout(animate: bool) -> void:
	if not _is_shown:
		return
	_update_layout_from_parent()
	visible = true
	if animate:
		_bar_tween = create_tween()
		_bar_tween.set_trans(Tween.TRANS_CUBIC)
		_bar_tween.set_ease(Tween.EASE_OUT)
		_bar_tween.tween_property(self, "modulate:a", 1.0, slide_duration)
	else:
		modulate.a = 1.0

func _build_ui() -> void:
	for child in get_children():
		child.queue_free()

	_root_panel = PanelContainer.new()
	_root_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root_panel)

	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.07, 0.07, 0.07, 0.84)
	panel_style.corner_radius_top_left = 6
	panel_style.corner_radius_top_right = 6
	panel_style.corner_radius_bottom_right = 6
	panel_style.corner_radius_bottom_left = 6
	panel_style.content_margin_left = 4
	panel_style.content_margin_right = 4
	panel_style.content_margin_top = 4
	panel_style.content_margin_bottom = 4
	_root_panel.add_theme_stylebox_override("panel", panel_style)

	_slot_row = HBoxContainer.new()
	_slot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_slot_row.add_theme_constant_override("separation", slot_gap)
	_root_panel.add_child(_slot_row)

func _rebuild_slots() -> void:
	if not is_instance_valid(_slot_row):
		return

	for child in _slot_row.get_children():
		child.queue_free()

	for item_data in _items:
		_slot_row.add_child(_build_slot(item_data))

	_root_panel.reset_size()
	_root_panel.size = _root_panel.get_combined_minimum_size()
	custom_minimum_size = _root_panel.size
	size = custom_minimum_size

func _build_slot(item_data: ItemData) -> Control:
	var button := Button.new()
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(slot_size, slot_size)
	button.flat = true

	var normal_style := StyleBoxFlat.new()
	normal_style.bg_color = Color(0.17, 0.17, 0.17, 0.96)
	normal_style.corner_radius_top_left = 4
	normal_style.corner_radius_top_right = 4
	normal_style.corner_radius_bottom_right = 4
	normal_style.corner_radius_bottom_left = 4
	normal_style.content_margin_left = slot_padding
	normal_style.content_margin_right = slot_padding
	normal_style.content_margin_top = slot_padding
	normal_style.content_margin_bottom = slot_padding

	var hover_style := normal_style.duplicate() as StyleBoxFlat
	hover_style.bg_color = Color(0.25, 0.25, 0.25, 1.0)
	button.add_theme_stylebox_override("normal", normal_style)
	button.add_theme_stylebox_override("pressed", hover_style)
	button.add_theme_stylebox_override("hover", hover_style)

	var icon_center := CenterContainer.new()
	icon_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(icon_center)
	icon_center.add_child(_build_item_icon(item_data))

	button.button_down.connect(_on_slot_button_down.bind(item_data))
	return button

func _build_item_icon(item_data: ItemData) -> Control:
	if item_data != null and item_data.icon_texture != null:
		var texture_rect := TextureRect.new()
		texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_rect.texture = item_data.icon_texture
		texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var content_size: float = float(max(18, slot_size - slot_padding * 2))
		var icon_size: float = min(float(icon_size_px), content_size)
		texture_rect.custom_minimum_size = Vector2(icon_size, icon_size)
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
	var content_size: float = float(max(18, slot_size - slot_padding * 2))
	var target_icon_size: float = min(float(icon_size_px), content_size)
	var fit_tile_size: int = int(floor(min(
		target_icon_size / max(1.0, float(bbox.size.x)),
		target_icon_size / max(1.0, float(bbox.size.y))
	)))
	var tile_px: int = max(fallback_tile_size, fit_tile_size)

	var size_x := float(bbox.size.x * tile_px + fallback_tile_padding * 2)
	var size_y := float(bbox.size.y * tile_px + fallback_tile_padding * 2)
	icon_root.custom_minimum_size = Vector2(size_x, size_y)
	icon_root.size = icon_root.custom_minimum_size

	for tile in shape:
		var tile_rect := ColorRect.new()
		tile_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tile_rect.color = color
		tile_rect.custom_minimum_size = Vector2(tile_px - 1, tile_px - 1)
		tile_rect.size = tile_rect.custom_minimum_size
		var local_tile := tile - bbox.position
		tile_rect.position = Vector2(
			local_tile.x * tile_px + fallback_tile_padding,
			local_tile.y * tile_px + fallback_tile_padding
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

func _on_slot_button_down(item_data: ItemData) -> void:
	if item_data == null:
		return
	_resolve_item_grid()
	if _item_grid == null:
		return
	_item_grid.begin_external_drag(item_data)

func _resolve_item_grid() -> void:
	if _item_grid != null and is_instance_valid(_item_grid):
		return
	var grid_from_group := get_tree().get_first_node_in_group("inventory_grid")
	if grid_from_group is ItemGrid:
		_item_grid = grid_from_group as ItemGrid

func _resolve_inventory_panel() -> void:
	if _inventory_panel != null and is_instance_valid(_inventory_panel):
		return
	if inventory_panel_path == NodePath():
		return
	var panel_node := get_node_or_null(inventory_panel_path)
	if panel_node is Control:
		_inventory_panel = panel_node as Control

func _update_layout_from_parent() -> void:
	var parent_control := get_parent() as Control
	if parent_control == null:
		return
	_resolve_inventory_panel()
	if _inventory_panel == null:
		return

	_root_panel.reset_size()
	_root_panel.size = _root_panel.get_combined_minimum_size()
	custom_minimum_size = _root_panel.size
	size = custom_minimum_size

	position.x = floor(_inventory_panel.position.x + (_inventory_panel.size.x - size.x) * 0.5)
	_base_y = _inventory_panel.position.y + _inventory_panel.size.y + panel_spacing_from_inventory
	position.y = _base_y
