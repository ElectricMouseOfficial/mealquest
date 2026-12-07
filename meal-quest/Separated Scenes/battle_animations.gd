class_name BattleAnimations
extends Node
## Everything that moves: tomato roll, knife slash, shakes, death fades.
## Each function is awaitable, so the battle script just does `await anim.play_x()`.

# --- Tomato roll -> splat -> return ------------------------------------------
@export var tomato_frames: Array[Texture2D]   # in order: 9 roll + 1 splat
@export var roll_count := 9                   # first 9 = roll, the rest = splat
@export var roll_time := 0.6                  # seconds to roll to the enemy
@export var frame_time := 0.08                # seconds per splat frame
@export var splat_hold := 0.5                 # extra seconds the splat stays on screen
@export var return_time := 0.4                # seconds to slide back
@export_range(0.0, 1.0) var impact_x_ratio := 0.3   # where it lands on the enemy (0 = left edge, 0.5 = center)

# --- Knife slash ---------------------------------------------------------------
@export var knife_frames: Array[Texture2D]
@export var knife_frame_time := 0.06
@export var knife_scale := 0.5

# --- Death ---------------------------------------------------------------------
@export var death_frame_time := 0.1    # seconds per death frame
@export var death_hold := 0.6          # seconds the last frame (the puddle) stays before fading
@export var death_fade_time := 0.5

const BAR_BOX := "VBoxContainerH"   # health bar container under each party sprite

var player: AnimationPlayer
var enemy_sprite: TextureRect
var knife_vfx: TextureRect
var overlay: Control


func setup(anim_player: AnimationPlayer, enemy: TextureRect, overlay_parent: Control):
	player = anim_player
	enemy_sprite = enemy
	knife_vfx = TextureRect.new()
	knife_vfx.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	knife_vfx.stretch_mode = TextureRect.STRETCH_SCALE
	knife_vfx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	knife_vfx.z_index = 2
	knife_vfx.hide()
	overlay_parent.add_child(knife_vfx)

	overlay = overlay_parent


# --- AnimationPlayer wrappers ------------------------------------------------
func play_enemy_hit():
	player.play("enemy_damaged")
	await player.animation_finished

func play_enemy_death():
	player.play("enemy_died")
	await player.animation_finished

func play_shake():
	player.play("shake")
	await player.animation_finished

func play_mini_shake():
	player.play("mini_shake")
	await player.animation_finished


# --- Tomato attack ---------------------------------------------------------------
# on_impact is called the moment the tomato lands (apply damage there).
func play_tomato_attack(hero: TextureRect, on_impact: Callable):
	if tomato_frames.is_empty():
		push_warning("BattleAnimations: 'Tomato Frames' is empty, so the tomato slides without rolling. Assign the frames on the Animations node.")

	var bar_box: Control = hero.get_node(BAR_BOX)   # child of the hero, so hide it while moving
	var start_pos := hero.global_position
	var original_texture := hero.texture
	var roll := tomato_frames.slice(0, roll_count)
	var splat := tomato_frames.slice(roll_count)

	var enemy_rect := enemy_sprite.get_global_rect()
	var target_center := Vector2(
		enemy_rect.position.x + enemy_rect.size.x * impact_x_ratio,
		enemy_rect.get_center().y)
	var target_pos := target_center - hero.size / 2.0

	hero.z_index = 1
	bar_box.hide()

	# Roll: each roll frame shows once, spread across the trip
	var tween := create_tween()
	tween.tween_property(hero, "global_position", target_pos, roll_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if roll.is_empty():
		await tween.finished
	else:
		var step := roll_time / roll.size()
		for f in roll:
			hero.texture = f
			await get_tree().create_timer(step).timeout
		if tween.is_running():
			await tween.finished

	# Splat on impact
	on_impact.call()
	player.play("enemy_damaged")
	for f in splat:
		hero.texture = f
		await get_tree().create_timer(frame_time).timeout
	await get_tree().create_timer(splat_hold).timeout
	if player.is_playing():
		await player.animation_finished

	# Return
	hero.texture = original_texture
	var back := create_tween()
	back.tween_property(hero, "global_position", start_pos, return_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await back.finished

	hero.z_index = 1
	bar_box.show()


# --- Knife attack (enemy) ------------------------------------------------------
func play_knife_attack(target: Control):
	if knife_frames.is_empty():
		return

	enemy_sprite.self_modulate.a = 0.0   # hide the enemy sprite, keep its health bar

	var center := target.get_global_rect().get_center()
	knife_vfx.show()
	for f in knife_frames:
		knife_vfx.texture = f
		knife_vfx.size = f.get_size() * knife_scale
		knife_vfx.global_position = center - knife_vfx.size / 2.0
		await get_tree().create_timer(knife_frame_time).timeout
	knife_vfx.hide()

	enemy_sprite.self_modulate.a = 1.0


# --- Move effects (heal, defend, attack up, ...) --------------------------------------
# Plays an effect centered on every node in `targets`, all in sync.
# Does nothing if there are no frames or no targets.
func play_vfx(targets: Array, frames: Array[Texture2D], frame_time: float = 0.06,
		size_mult: float = 1.0, offset: Vector2 = Vector2.ZERO):
	if frames.is_empty() or targets.is_empty():
		return

	var layers: Array[TextureRect] = []
	for t in targets:
		var layer := TextureRect.new()
		layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		layer.stretch_mode = TextureRect.STRETCH_SCALE
		layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.z_index = 2
		overlay.add_child(layer)
		layers.append(layer)

	for f in frames:
		if f == null:
			continue
		for k in layers.size():
			var center: Vector2 = targets[k].get_global_rect().get_center() + offset
			layers[k].texture = f
			layers[k].size = f.get_size() * size_mult
			layers[k].global_position = center - layers[k].size / 2.0
		await get_tree().create_timer(frame_time).timeout

	for layer in layers:
		layer.queue_free()

# One full-screen layer, like a cutscene. Covers the whole battle scene.
func play_fullscreen_vfx(frames: Array[Texture2D], frame_time: float = 0.06, fade_time: float = 0.15):
	if frames.is_empty():
		return

	var layer := TextureRect.new()
	layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	layer.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED   # fills the screen without squashing
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.z_index = 50                                              # above sprites, bars and the hover panel
	layer.modulate.a = 0.0
	overlay.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	for f in frames:
		if f != null:
			layer.texture = f
			break

	if fade_time > 0.0:
		var fade_in := create_tween()
		fade_in.tween_property(layer, "modulate:a", 1.0, fade_time)
		await fade_in.finished
	else:
		layer.modulate.a = 1.0

	for f in frames:
		if f == null:
			continue
		layer.texture = f
		await get_tree().create_timer(frame_time).timeout

	if fade_time > 0.0:
		var fade_out := create_tween()
		fade_out.tween_property(layer, "modulate:a", 0.0, fade_time)
		await fade_out.finished
	layer.queue_free()
	
# --- Party member death ----------------------------------------------------------
# frames is optional: with frames it plays them, holds the last one, then fades.
# With no frames it just fades.
func play_party_death(node: TextureRect, frames: Array[Texture2D] = []):
	var bar_box: Control = node.get_node_or_null(BAR_BOX)

	# Look for a child Control node that has a play_death() method (your custom death script)
	var custom_death: Control = null
	for child: Node in node.get_children():
		if child is Control and child.has_method("play_death"):
			custom_death = child as Control
			break

	if custom_death != null:
		custom_death.call("play_death")
		if custom_death.has_signal("death_finished"):
			await custom_death.death_finished
		if bar_box != null:
			bar_box.hide()
		return

	# Fallback for any party member without a custom death child script
	if not frames.is_empty():
		for f in frames:
			node.texture = f
			await get_tree().create_timer(death_frame_time).timeout
		await get_tree().create_timer(death_hold).timeout

	var tween := create_tween().set_parallel(true)
	tween.tween_property(node, "self_modulate:a", 0.0, death_fade_time)
	if bar_box != null:
		tween.tween_property(bar_box, "modulate:a", 0.0, death_fade_time)
	await tween.finished
	if bar_box != null:
		bar_box.hide()
