extends Resource
class_name ScoringConfig

@export var customer_patience_duration_in_seconds: int = 60
@export var game_time_in_seconds: int = 150
@export_range(0.1, 60.0, 0.1) var seconds_before_next_order: float = 4.0

@export var min_score_one_star: int = 60
@export var min_score_two_star: int = 80
@export var min_score_three_star: int = 90
