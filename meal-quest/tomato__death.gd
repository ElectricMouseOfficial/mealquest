extends Control

signal death_finished

@export var squish_duration: float = 0.65
@export var max_squash_x: float = 1.42
@export var min_squash_y: float = 0.24
@export var hold_after_squish: float = 0.55
@export var juice_count: int = 18
@export var juice_color: Color = Color(0.86, 0.14, 0.12, 1.0)
@export var hide_on_finish: bool = true

var _is_dying: bool = false
var _elapsed: float = 0.0
var _start_pos: Vector2
var _target_rect: Control = null
var _orig_pivot: Vector2 = Vector2.ZERO
var _orig_scale: Vector2 = Vector2.ONE
var _orig_pos: Vector2 = Vector2.ZERO
var _droplets: Array[Dictionary] = []

class _JuiceDrop extends Control:
	var drop_color: Color = Color(0.86, 0.14, 0.12, 1.0)
	var radius: float = 5.0

	func _draw() -> void:
		draw_circle(Vector2.ZERO, radius, drop_color)

func _ready() -> void:
	z_index = 2
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_target_rect = get_parent() as Control
	set_process(false)

func play_death() -> void:
	if _is_dying:
		return

	if _target_rect == null:
		_target_rect = get_parent() as Control

	visible = true
	modulate.a = 1.0
	z_index = 2

	if size.x <= 1.0 or size.y <= 1.0:
		if _target_rect != null and _target_rect.size.x > 1.0 and _target_rect.size.y > 1.0:
			size = _target_rect.size

	_start_pos = position
	if _target_rect != null:
		_orig_pivot = _target_rect.pivot_offset
		_orig_scale = _target_rect.scale
		_orig_pos = _target_rect.position
		# Anchor scaling from bottom-center so the tomato squishes down onto the surface
		_target_rect.pivot_offset = Vector2(_target_rect.size.x * 0.5, _target_rect.size.y)
		_target_rect.visible = true
		_target_rect.modulate.a = 1.0

	_clear_droplets()
	_disable_idle_scripts()
	_spawn_juice()

	_is_dying = true
	_elapsed = 0.0
	set_process(true)

func _disable_idle_scripts() -> void:
	var candidates: Array[Node] = [self]
	if get_parent() != null:
		candidates.append(get_parent())
	candidates.append_array(get_children())

	for node: Node in candidates:
		if node is CanvasItem:
			var script_res: Script = node.get_script()
			if script_res != null and script_res.resource_path.ends_with("control_idle.gd"):
				node.set_process(false)

func _get_span() -> Vector2:
	if size.x > 4.0 and size.y > 4.0:
		return size
	if _target_rect != null and _target_rect.size.x > 4.0 and _target_rect.size.y > 4.0:
		return _target_rect.size
	return Vector2(100.0, 100.0)

func _spawn_juice() -> void:
	var span: Vector2 = _get_span()
	var origin := Vector2(span.x * 0.5, span.y * 0.55)

	for i: int in range(maxi(1, juice_count)):
		var drop := _JuiceDrop.new()
		drop.drop_color = juice_color
		drop.radius = randf_range(3.5, 7.5)
		drop.position = origin + Vector2(randf_range(-14.0, 14.0), randf_range(-10.0, 8.0))
		drop.z_index = 3
		drop.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(drop)

		var angle: float = randf_range(-PI * 0.92, -PI * 0.08)
		var speed: float = randf_range(50.0, 145.0)
		_droplets.append({
			"node": drop,
			"vel": Vector2(cos(angle), sin(angle)) * speed,
			"gravity": 340.0,
			"age": 0.0,
			"life": randf_range(0.75, 1.15),
		})

func _clear_droplets() -> void:
	for entry: Dictionary in _droplets:
		var n: Variant = entry.get("node")
		if is_instance_valid(n):
			n.queue_free()
	_droplets.clear()

func _restore_target_transform() -> void:
	if _target_rect != null:
		_target_rect.scale = _orig_scale
		_target_rect.pivot_offset = _orig_pivot
		_target_rect.position = _orig_pos

func _process(delta: float) -> void:
	if not _is_dying:
		return

	_elapsed += delta
	var dur: float = maxf(0.05, squish_duration)
	var t: float = clampf(_elapsed / dur, 0.0, 1.0)
	# Ease-out cubic for a smooth squish impact
	var eased: float = 1.0 - pow(1.0 - t, 3.0)

	if _target_rect != null:
		var sx: float = lerpf(1.0, max_squash_x, eased)
		var sy: float = lerpf(1.0, min_squash_y, eased)
		_target_rect.scale = Vector2(_orig_scale.x * sx, _orig_scale.y * sy)

	for entry: Dictionary in _droplets:
		var d_node: Variant = entry.get("node")
		if not is_instance_valid(d_node):
			continue
		var drop: _JuiceDrop = d_node as _JuiceDrop
		var age: float = float(entry["age"]) + delta
		var life: float = maxf(0.05, float(entry["life"]))
		entry["age"] = age

		var vel: Vector2 = entry["vel"]
		var gravity: float = float(entry["gravity"])
		vel.y += gravity * delta
		entry["vel"] = vel

		drop.position += vel * delta
		drop.modulate.a = clampf(1.0 - (age / life), 0.0, 1.0)

	var total_time: float = dur + maxf(0.0, hold_after_squish)
	if _elapsed >= total_time:
		_is_dying = false
		position = _start_pos
		_clear_droplets()
		if hide_on_finish:
			visible = false
			if _target_rect != null:
				_target_rect.visible = false
		_restore_target_transform()
		emit_signal("death_finished")
