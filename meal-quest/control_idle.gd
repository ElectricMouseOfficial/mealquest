extends Control
## Idle bob: a gentle up/down bob and squash on a sprite.
## BattleAnimations calls pause_idle() / resume_idle() around animations that move the
## sprite (the tomato roll, deaths), so this script doesn't fight them for its position.

@export var bob_height: float = 3.5
@export var bob_speed: float = 1.8 ## Slower default speed (radians/sec)
@export var speed_randomness: float = 0.25 ## Adds +/- random speed variation per node
@export var squash_amount: float = 0.02 ## Gentle default squash/stretch
@export var size_randomness: float = 0.25 ## Varies bob & squash intensity per node
@export var phase_offset: float = -1.0 ## Set >= 0.0 for a fixed offset; -1.0 randomizes per instance

@export_group("Random Idle Accent")
@export var enable_random_accent: bool = true
@export var min_accent_interval: float = 2.5
@export var max_accent_interval: float = 6.0
@export var accent_hop_height: float = 2.0

var _base_pos: Vector2
var _base_scale: Vector2
var _phase: float = 0.0
var _speed_mult: float = 1.0
var _size_mult: float = 1.0
var _time: float = 0.0
var _paused := false

var _accent_timer: float = 0.0
var _accent_active: float = 0.0
var _accent_duration: float = 0.35
var _accent_strength: float = 1.0

func _ready() -> void:
	_base_pos = position
	_base_scale = scale
	pivot_offset = size * 0.5

	if phase_offset < 0.0:
		_phase = randf() * TAU
	else:
		_phase = phase_offset

	_speed_mult = maxf(0.2, 1.0 + randf_range(-speed_randomness, speed_randomness))
	_size_mult = maxf(0.2, 1.0 + randf_range(-size_randomness, size_randomness))
	_reset_accent_timer()

# Stop bobbing and put the node back at rest, so another animation can move it freely.
func pause_idle() -> void:
	_paused = true
	position = _base_pos
	scale = _base_scale

# Start bobbing again from wherever the node ended up.
func resume_idle() -> void:
	_base_pos = position
	_base_scale = scale
	_paused = false

func _reset_accent_timer() -> void:
	var low: float = minf(min_accent_interval, max_accent_interval)
	var high: float = maxf(min_accent_interval, max_accent_interval)
	_accent_timer = randf_range(maxf(0.2, low), maxf(0.3, high))

func _process(delta: float) -> void:
	if _paused:
		return

	_time += delta * bob_speed * _speed_mult
	var wave := sin(_time + _phase)

	var effective_bob := bob_height * _size_mult
	var effective_squash := squash_amount * _size_mult

	var accent_offset_y := 0.0
	var accent_scale_boost := 0.0

	if enable_random_accent:
		if _accent_active > 0.0:
			_accent_active = maxf(0.0, _accent_active - delta)
			var progress := 1.0 - (_accent_active / _accent_duration)
			var arc := sin(progress * PI)
			accent_offset_y = -arc * accent_hop_height * _accent_strength
			accent_scale_boost = arc * (effective_squash * 0.35) * minf(_accent_strength, 1.1)
		else:
			_accent_timer -= delta
			if _accent_timer <= 0.0:
				_accent_active = _accent_duration
				_accent_strength = randf_range(0.8, 1.15)
				_reset_accent_timer()

	position = _base_pos + Vector2(0.0, (-wave * effective_bob) + accent_offset_y)

	var scale_x := 1.0 - (wave * effective_squash) + (accent_scale_boost * 0.25)
	var scale_y := 1.0 + (wave * effective_squash) + accent_scale_boost
	scale = Vector2(_base_scale.x * scale_x, _base_scale.y * scale_y)
