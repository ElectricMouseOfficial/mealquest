extends Control

signal death_finished

@export var bite_count: int = 6
@export var time_between_bites: float = 0.22
@export var bite_jolt_distance: float = 7.0
@export var bite_jolt_duration: float = 0.11
@export var bite_radius: float = 68.0
@export var spawn_crumbs: bool = true
@export var crumb_color: Color = Color(0.55, 0.28, 0.22, 1.0)
@export var hide_on_finish: bool = true

const MAX_BITES := 32

const BITE_SHADER_CODE := """
shader_type canvas_item;

uniform int bite_total = 0;
// xy = UV position (0..1), z = radius in UV-x units
uniform vec3 bites[32];
uniform float aspect_ratio = 1.0;

void fragment() {
	vec4 tex_col = texture(TEXTURE, UV);
	for (int i = 0; i < 32; i++) {
		if (i >= bite_total) {
			break;
		}
		vec2 diff = UV - bites[i].xy;
		diff.y *= aspect_ratio;
		if (length(diff) <= bites[i].z) {
			tex_col.a = 0.0;
			break;
		}
	}
	COLOR = tex_col * COLOR;
}
"""

var _is_dying: bool = false
var _elapsed: float = 0.0
var _bites_taken: int = 0
var _next_bite_time: float = 0.0
var _jolt_timer: float = 0.0
var _jolt_dir: Vector2 = Vector2.ZERO
var _start_pos: Vector2
var _crumbs: Array[Dictionary] = []

var _target_rect: TextureRect = null
var _orig_material: Material = null
var _bite_material: ShaderMaterial = null
var _bite_data: PackedVector3Array = PackedVector3Array()

func _ready() -> void:
	z_index = 1
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_target_rect = get_parent() as TextureRect
	if _target_rect != null:
		_orig_material = _target_rect.material
	_bite_data.resize(MAX_BITES)
	set_process(false)

func play_death() -> void:
	if _is_dying:
		return

	if _target_rect == null:
		_target_rect = get_parent() as TextureRect
	if _target_rect != null and _orig_material == null and _target_rect.material != _bite_material:
		_orig_material = _target_rect.material

	visible = true
	modulate.a = 1.0
	z_index = 1

	if size.x <= 1.0 or size.y <= 1.0:
		if _target_rect != null and _target_rect.size.x > 1.0 and _target_rect.size.y > 1.0:
			size = _target_rect.size

	_setup_bite_shader()

	_is_dying = true
	_elapsed = 0.0
	_bites_taken = 0
	_next_bite_time = 0.0
	_jolt_timer = 0.0
	_start_pos = position

	_clear_crumbs()
	_disable_idle_scripts()
	_take_next_bite()
	set_process(true)

func _setup_bite_shader() -> void:
	if _target_rect == null:
		return

	for i: int in range(MAX_BITES):
		_bite_data[i] = Vector3.ZERO

	if _bite_material == null:
		var shader := Shader.new()
		shader.code = BITE_SHADER_CODE
		_bite_material = ShaderMaterial.new()
		_bite_material.shader = shader

	var span: Vector2 = _get_target_span()
	var aspect: float = span.y / maxf(1.0, span.x)

	_bite_material.set_shader_parameter("bite_total", 0)
	_bite_material.set_shader_parameter("bites", _bite_data)
	_bite_material.set_shader_parameter("aspect_ratio", aspect)
	_target_rect.material = _bite_material

func _cleanup_bite_shader() -> void:
	if _target_rect != null and _target_rect.material == _bite_material:
		_target_rect.material = _orig_material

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

func _get_target_span() -> Vector2:
	if size.x > 4.0 and size.y > 4.0:
		return size
	if _target_rect != null and _target_rect.size.x > 4.0 and _target_rect.size.y > 4.0:
		return _target_rect.size
	return Vector2(120.0, 120.0)

func _take_next_bite() -> void:
	var total_bites: int = maxi(1, bite_count)
	var step_index: int = _bites_taken
	_bites_taken += 1

	var span: Vector2 = _get_target_span()

	# Chew from bottom-right (progress = 0.0) up and left toward top-left (progress = 1.0)
	var progress: float = 0.0 if total_bites <= 1 else float(step_index) / float(total_bites - 1)
	var y_pos: float = lerpf(span.y * 0.9, span.y * 0.1, progress) + randf_range(-8.0, 8.0)
	var x_pos: float = lerpf(span.x * 0.85, span.x * 0.15, progress) + randf_range(-span.x * 0.08, span.x * 0.08)

	var bite_pos := Vector2(x_pos, y_pos)
	var chunk_radius: float = bite_radius * randf_range(1.05, 1.35)
	_push_scallop_to_shader(bite_pos, chunk_radius, span)

	if spawn_crumbs:
		_spawn_crumbs_at(bite_pos)

	_jolt_timer = maxf(0.02, bite_jolt_duration)
	_jolt_dir = Vector2(-0.75, -0.66).normalized()
	_next_bite_time = _elapsed + maxf(0.08, time_between_bites)

func _push_scallop_to_shader(ui_pos: Vector2, radius: float, span: Vector2) -> void:
	if _bite_material == null:
		return

	var w: float = maxf(1.0, span.x)
	var h: float = maxf(1.0, span.y)
	var base_uv := Vector2(ui_pos.x / w, ui_pos.y / h)
	var r_uv_x: float = radius / w

	var count_added: int = 0
	var current_total: int = int(_bite_material.get_shader_parameter("bite_total"))

	# Center bite lobe
	if current_total < MAX_BITES:
		_bite_data[current_total] = Vector3(base_uv.x, base_uv.y, r_uv_x * 0.78)
		current_total += 1
		count_added += 1

	# 5 scalloped tooth lobes along an arc
	var lobes: int = 5
	var spread_angle: float = PI * 0.82
	var base_rot: float = randf_range(-TAU, TAU)
	for i: int in range(lobes):
		if current_total >= MAX_BITES:
			break
		var frac: float = 0.0 if lobes <= 1 else (float(i) / float(lobes - 1)) - 0.5
		var theta: float = base_rot + (frac * spread_angle)
		var dist: float = radius * 0.62
		var lobe_ui := ui_pos + Vector2(cos(theta) * dist, sin(theta) * dist)
		var lobe_r: float = radius * randf_range(0.45, 0.62)
		_bite_data[current_total] = Vector3(lobe_ui.x / w, lobe_ui.y / h, lobe_r / w)
		current_total += 1
		count_added += 1

	if count_added > 0:
		_bite_material.set_shader_parameter("bite_total", current_total)
		_bite_material.set_shader_parameter("bites", _bite_data)

func _spawn_crumbs_at(origin: Vector2) -> void:
	for i: int in range(6):
		var crumb := ColorRect.new()
		var c_size: float = randf_range(5.0, 9.0)
		crumb.size = Vector2(c_size, c_size)
		crumb.color = crumb_color
		crumb.position = origin + Vector2(randf_range(-10.0, 10.0), randf_range(-8.0, 8.0))
		crumb.z_index = 3
		crumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(crumb)

		_crumbs.append({
			"node": crumb,
			"vel": Vector2(randf_range(-140.0, 60.0), randf_range(-140.0, -40.0)),
			"gravity": 500.0,
			"age": 0.0,
			"life": 0.45,
		})

func _clear_crumbs() -> void:
	for entry: Dictionary in _crumbs:
		var n: Variant = entry.get("node")
		if is_instance_valid(n):
			n.queue_free()
	_crumbs.clear()

func _process(delta: float) -> void:
	if not _is_dying:
		return

	_elapsed += delta
	var total_bites: int = maxi(1, bite_count)

	if _bites_taken < total_bites and _elapsed >= _next_bite_time:
		_take_next_bite()

	if _jolt_timer > 0.0:
		_jolt_timer = maxf(0.0, _jolt_timer - delta)
		var jolt_wave: float = sin((1.0 - (_jolt_timer / maxf(0.02, bite_jolt_duration))) * PI)
		position = _start_pos + (_jolt_dir * bite_jolt_distance * jolt_wave)
	else:
		position = _start_pos

	for entry: Dictionary in _crumbs:
		var c_node: Variant = entry.get("node")
		if not is_instance_valid(c_node):
			continue
		var crumb: ColorRect = c_node as ColorRect
		var age: float = float(entry["age"]) + delta
		var life: float = maxf(0.05, float(entry["life"]))
		entry["age"] = age

		var vel: Vector2 = entry["vel"]
		var gravity: float = float(entry["gravity"])
		vel.y += gravity * delta
		entry["vel"] = vel

		crumb.position += vel * delta
		crumb.modulate.a = clampf(1.0 - (age / life), 0.0, 1.0)

	var finish_time: float = maxf(0.15, time_between_bites) * float(total_bites) + 0.2
	if _bites_taken >= total_bites and _elapsed >= finish_time:
		_is_dying = false
		position = _start_pos
		_clear_crumbs()
		_cleanup_bite_shader()
		if hide_on_finish:
			visible = false
			if _target_rect != null:
				_target_rect.visible = false
		emit_signal("death_finished")
