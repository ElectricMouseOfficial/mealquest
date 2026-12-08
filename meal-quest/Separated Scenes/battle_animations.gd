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

# --- Enemy hit and death (replaces the enemy_damaged / enemy_died AnimationPlayer clips) ---
@export_group("Enemy hit and death")
@export var hit_flash_time := 0.7667          # same length as the old enemy_damaged clip
@export var hit_flash_blinks := 3
@export_range(0.0, 1.0) var hit_flash_low_alpha := 0.25
@export var enemy_death_time := 1.0           # same length as the old enemy_died clip

@export_group("Enemy lunge (enemies without the knife slash)")
@export var lunge_time := 0.25
@export var lunge_hold := 0.1
@export var lunge_return_time := 0.25
@export_range(0.0, 1.0) var lunge_distance := 0.75   # how far toward the target it dashes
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


# The idle-bob script on a sprite (on the node itself, or on a child), if it has one.
func _idle_of(node: Node) -> Node:
	if node.has_method("pause_idle"):
		return node
	for c in node.get_children():
		if c.has_method("pause_idle"):
			return c
	return null


# --- AnimationPlayer wrappers ------------------------------------------------
func play_enemy_hit(node: Control = null):
	var target: Control = node if node != null else enemy_sprite
	var t := _flash_enemy(target)
	await t.finished

func _flash_enemy(node: Control) -> Tween:
	var step := hit_flash_time / (maxi(1, hit_flash_blinks) * 2.0)
	var t := create_tween()
	for n in maxi(1, hit_flash_blinks):
		t.tween_property(node, "modulate:a", hit_flash_low_alpha, 0.0)
		t.tween_interval(step)
		t.tween_property(node, "modulate:a", 1.0, 0.0)
		t.tween_interval(step)
	return t

func play_enemy_death(node: Control = null):
	var target: Control = node if node != null else enemy_sprite
	var t := create_tween()
	t.tween_property(target, "modulate:a", 0.0, enemy_death_time)
	await t.finished

func play_shake():
	player.play("shake")
	await player.animation_finished

func play_mini_shake():
	player.play("mini_shake")
	await player.animation_finished


# --- Tomato attack ---------------------------------------------------------------
# on_impact is called the moment the tomato lands (apply damage there).
func play_tomato_attack(hero: TextureRect, on_impact: Callable, target: Control = null):
	if tomato_frames.is_empty():
		push_warning("BattleAnimations: 'Tomato Frames' is empty, so the tomato slides without rolling. Assign the frames on the Animations node.")

	# The idle bob rewrites the position every frame, which would drag the tomato back
	# home mid-roll. Pause it for the attack.
	var idle := _idle_of(hero)
	if idle:
		idle.call("pause_idle")

	var bar_box: Control = hero.get_node(BAR_BOX)   # child of the hero, so hide it while moving
	var start_pos := hero.global_position
	var original_texture := hero.texture
	var roll := tomato_frames.slice(0, roll_count)
	var splat := tomato_frames.slice(roll_count)

	var foe_node: Control = target if target != null else enemy_sprite
	var enemy_rect := foe_node.get_global_rect()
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
	var flash := _flash_enemy(foe_node)
	for f in splat:
		hero.texture = f
		await get_tree().create_timer(frame_time).timeout
	await get_tree().create_timer(splat_hold).timeout
	if flash.is_running():
		await flash.finished
	# Return
	hero.texture = original_texture
	var back := create_tween()
	back.tween_property(hero, "global_position", start_pos, return_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await back.finished

	hero.z_index = 1
	bar_box.show()
	if idle:
		idle.call("resume_idle")


# --- Knife attack (enemy) ------------------------------------------------------
func play_knife_attack(target: Control, attacker: Control = null):
	if knife_frames.is_empty():
		return

	var src: Control = attacker if attacker != null else enemy_sprite
	src.self_modulate.a = 0.0   # hide the enemy sprite, keep its health bar

	var center := target.get_global_rect().get_center()
	knife_vfx.show()
	for f in knife_frames:
		knife_vfx.texture = f
		knife_vfx.size = f.get_size() * knife_scale
		knife_vfx.global_position = center - knife_vfx.size / 2.0
		await get_tree().create_timer(knife_frame_time).timeout
	knife_vfx.hide()

	src.self_modulate.a = 1.0
	
	#---Ladle and Cheese Grater -------------------------------------------------
func play_enemy_lunge(attacker: Control, target: Control):
	var idle := _idle_of(attacker)
	if idle:
		idle.call("pause_idle")

	var start := attacker.global_position
	var goal := target.get_global_rect().get_center() - attacker.size / 2.0
	var dest := start.lerp(goal, lunge_distance)
	var old_z := attacker.z_index
	attacker.z_index = 3

	var go := create_tween()
	go.tween_property(attacker, "global_position", dest, lunge_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await go.finished
	await get_tree().create_timer(lunge_hold).timeout

	var back := create_tween()
	back.tween_property(attacker, "global_position", start, lunge_return_time) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await back.finished

	attacker.z_index = old_z
	if idle:
		idle.call("resume_idle")


# --- Move effects (heal, defend, attack up, shields, ...) ------------------------------
# Plays an effect centered on every node in `targets`, all in sync.
#   frames       the main effect (drawn in front of the sprite, or behind it if `behind`)
#   back_frames  optional second effect, always drawn BEHIND the sprite, played in sync
#                (for effects that circle the character: back half behind, front half in front)
#   anchor       the point of the image (0 to 1) that gets centered on the character.
#                (0.5, 0.5) = the middle of the image.
# Does nothing if there are no frames or no targets.
func play_vfx(targets: Array, frames: Array[Texture2D], step_time: float = 0.06,
		size_mult: float = 1.0, offset: Vector2 = Vector2.ZERO, behind: bool = false,
		back_frames: Array[Texture2D] = [], anchor: Vector2 = Vector2(0.5, 0.5)):
	if (frames.is_empty() and back_frames.is_empty()) or targets.is_empty():
		return

	var front_layers: Array[TextureRect] = []
	var back_layers: Array[TextureRect] = []
	for t in targets:
		var layer := _make_vfx_layer()
		overlay.add_child(layer)
		if behind and t.get_parent() == overlay:
			# Same draw level as the sprite, placed just before it in the tree:
			# drawn behind the sprite (and its health bar), but still above the background
			layer.z_index = t.z_index
			overlay.move_child(layer, t.get_index())
		front_layers.append(layer)

		if not back_frames.is_empty():
			var back := _make_vfx_layer()
			overlay.add_child(back)
			if t.get_parent() == overlay:
				back.z_index = t.z_index
				overlay.move_child(back, t.get_index())
			back_layers.append(back)

	var count := maxi(frames.size(), back_frames.size())
	for n in count:
		if back_layers.is_empty() and frames[n] == null:
			continue   # single effect: an empty slot is skipped
		for k in targets.size():
			var center: Vector2 = targets[k].get_global_rect().get_center() + offset
			_set_vfx_frame(front_layers[k], frames[n] if n < frames.size() else null, center, size_mult, anchor)
			if not back_layers.is_empty():
				_set_vfx_frame(back_layers[k], back_frames[n] if n < back_frames.size() else null, center, size_mult, anchor)
		await get_tree().create_timer(step_time).timeout

	for layer in front_layers:
		layer.queue_free()
	for layer in back_layers:
		layer.queue_free()


func _make_vfx_layer() -> TextureRect:
	var layer := TextureRect.new()
	layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	layer.stretch_mode = TextureRect.STRETCH_SCALE
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.z_index = 2
	return layer


func _set_vfx_frame(layer: TextureRect, tex: Texture2D, center: Vector2, size_mult: float, anchor: Vector2):
	if tex == null:
		layer.hide()
		return
	layer.show()
	layer.texture = tex
	layer.size = tex.get_size() * size_mult
	layer.global_position = center - layer.size * anchor

# One full-screen layer, like a cutscene. Covers the whole battle scene.
func play_fullscreen_vfx(frames: Array[Texture2D], step_time: float = 0.06, fade_time: float = 0.15):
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
		await get_tree().create_timer(step_time).timeout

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

	# A fallen ally shouldn't keep bobbing while it plays its death
	var idle := _idle_of(node)
	if idle:
		idle.call("pause_idle")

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
