extends Control
## Turn flow only. This is the one script that knows about all the modules.
##   Team       (team_manager.gd)       rules + data
##   Animations (battle_animations.gd)  movement and effects
##   UI         (battle_ui.gd)          menus, bars, text
##   Waves      (wave_data.gd)          which enemies show up, in what order

# One living (or defeated) enemy in the current wave.
class Foe:
	var data: Resource
	var node: TextureRect
	var index := 0              # position in the wave; matches the UI's enemy index
	var name := ""
	var hp := 0
	var max_hp := 0
	var damage := 0
	var kind := "knife"         # "knife", "drain" or "all" (set on the enemy resource)
	var defeated := false
	var dot_damage := 0
	var dot_turns := 0
	var dot_name := "burn"
	var atk_mult := 1.0         # Locular Lob lowers this; it resets after this enemy's next attack


@export var waves: Array[WaveData] = []     # fought in order. The last wave ends the battle.
@export var enemy: Resource                 # old single-enemy slot: only used when Waves is empty
@export var extra_enemy_offset := Vector2(-170, 0)   # where the 2nd/3rd enemy sit, relative to the Enemy node (skipped if you made Enemy2 / Enemy3 yourself)
@export_multiline var double_attack_text := "Out of desperation it attacks again!"   # shown before the second slash ({enemy} = the enemy's name)
@export_multiline var drain_text := "{enemy} slurps up {amount} HP!"                  # shown when a "drain" enemy heals itself

@onready var team: TeamManager = $Team
@onready var anim = $Animations
@onready var ui: BattleUI = $UI
@onready var enemy_sprite: TextureRect = $Enemy     # slot 0. Extra slots are Enemy2, Enemy3
@onready var puns: SpectatorPuns = get_node_or_null("Puns") as SpectatorPuns   # optional

var party_nodes: Array[TextureRect] = []
var foes: Array[Foe] = []
var wave_index := 0
var active_index := 0     # party index of whoever is acting
var turn_pos := 0         # position within team.turn_order
var _ending := false      # true once the final win or a loss has started
var shield_fusion: FusionData = null   # set while a party shield is up this round
var audio: BattleAudio    # found in _ready(), however the audio scene is named or nested
var _shield_dot_done := false          # so a shield only applies its DOT once per enemy attack
var _slots: Array[TextureRect] = []    # enemy sprites, reused from wave to wave
var _slot_size: Array[Vector2] = []
var _spectators: Node

# --- Dev shortcuts (work only when running from the editor / debug builds) ---------
@export var debug_shortcuts := true
@export var debug_win_key: Key = KEY_W     # instantly beat the current wave
@export var debug_lose_key: Key = KEY_L    # instantly lose the battle
@export_group("Enemy attacks")
@export_range(0.0, 1.0, 0.05) var double_attack_chance := 0.35      # chance a "knife" enemy swings at 2 allies
@export_range(0.1, 1.0, 0.05) var double_attack_damage_ratio := 0.5 # each target takes this share of the normal damage


func _ready():
	team.setup()
	for m in team.members:
		var node := get_node(m.scene_node) as TextureRect
		party_nodes.append(node)
		ui.status_register(node)

	_build_enemy_slots()

	anim.setup($AnimationPlayer, enemy_sprite, self)
	if puns == null:
		# No (working) Puns node in the scene: make one so the puns still work
		puns = SpectatorPuns.new()
		puns.name = "Puns"
		add_child(puns)
		push_warning("No Puns node with spectator_puns.gd found, created one with the default puns.")
	_spectators = get_node_or_null("Background/Spectators")
	puns.setup(_spectators, self)

	audio = _find_audio(self)
	if audio == null:
		audio = BattleAudio.new()
		audio.name = "Audio"
		add_child(audio)
		push_warning("No BattleAudio node found, created a silent one.")
	audio.play_music()

	ui.setup(team, party_nodes, $Textbox, $ActionsPanel)

	team.health_changed.connect(ui.set_party_health)
	ui.move_chosen.connect(_on_move_chosen)
	team.fusion_changed.connect(ui.set_fusion_bar)
	ui.fusion_chosen.connect(_on_fusion_chosen)

	await _start_wave(0)


# --- Dev shortcuts -----------------------------------------------------------
func _input(event):
	if not debug_shortcuts or not OS.is_debug_build() or _ending:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == debug_win_key:
			debug_win()
		elif event.keycode == debug_lose_key:
			debug_lose()

func debug_win():
	for f in foes:
		f.hp = 0
		ui.set_enemy_health(f.index, 0, f.max_hp)
	_check_downs()

func debug_lose():
	_party_wiped()


# --- Helpers -----------------------------------------------------------------
# Reads an optional property from an enemy resource (so old enemy resources still work).
func _prop(res: Resource, prop: String, default: Variant) -> Variant:
	var v: Variant = res.get(prop)
	return default if v == null else v

# True while anyone is still standing. (Don't use next_living_pos for this mid-round:
# allies who lost their turn to a fusion are skipped by it even though they're alive.)
func _party_alive() -> bool:
	for k in party_nodes.size():
		if team.is_alive(k):
			return true
	return false

func _all_down() -> bool:
	for f in foes:
		if f.hp > 0:
			return false
	return true

# The enemy the selector is on (or the first living one if that one is gone).
func _target_foe() -> Foe:
	var i: int = ui.selected_enemy
	if i >= 0 and i < foes.size() and foes[i].hp > 0:
		return foes[i]
	for f in foes:
		if f.hp > 0:
			return f
	return null

func _join_names(names: PackedStringArray) -> String:
	if names.size() <= 1:
		return "".join(names)
	if names.size() == 2:
		return "%s and %s" % [names[0], names[1]]
	return "%s, and %s" % [", ".join(names.slice(0, names.size() - 1)), names[names.size() - 1]]


# --- Waves -------------------------------------------------------------------
# Builds the enemy sprites every wave will reuse. Enemy is slot 0. Slots 2 and 3 are
# your own Enemy2 / Enemy3 nodes if they exist, otherwise copies of Enemy.
func _build_enemy_slots():
	var home := enemy_sprite.position
	var needed := 1
	for w in waves:
		if w != null:
			needed = maxi(needed, w.enemies.size())

	_slots.clear()
	_slot_size.clear()
	_slots.append(enemy_sprite)
	for n in range(1, needed):
		var node := get_node_or_null("Enemy%d" % (n + 1)) as TextureRect
		if node == null:
			node = enemy_sprite.duplicate() as TextureRect
			node.name = "Enemy%d" % (n + 1)
			node.position = home + extra_enemy_offset * n
			add_child(node)
			move_child(node, enemy_sprite.get_index() + n)   # same draw order as the original
		_slots.append(node)

	for s in _slots:
		_slot_size.append(s.size)
		ui.status_register(s)   # once per slot (clones were made first, so they don't copy the status bar)
		s.hide()

func _wave_at(w: int) -> WaveData:
	if waves.is_empty():
		var single := WaveData.new()   # no waves set up: fight the old single Enemy
		single.enemies.append(enemy)
		return single
	return waves[w]

func _spawn_foes(wave: WaveData):
	foes.clear()
	var nodes: Array[TextureRect] = []
	for s in _slots:
		s.hide()

	for i in mini(wave.enemies.size(), _slots.size()):
		var d: Resource = wave.enemies[i]
		var node := _slots[i]
		node.modulate = Color.WHITE
		node.self_modulate = Color.WHITE
		node.size = _slot_size[i]
		var size_override: Vector2 = _prop(d, "display_size", Vector2.ZERO)
		if size_override != Vector2.ZERO:
			node.size = size_override
		node.show()
		ui.status_clear(node)

		var f := Foe.new()
		f.data = d
		f.node = node
		f.index = i
		f.name = d.name
		f.hp = d.health
		f.max_hp = d.health
		f.damage = d.damage
		f.kind = str(_prop(d, "attack_kind", "knife"))
		foes.append(f)
		nodes.append(node)

	ui.set_enemies(nodes, wave.enemies)
	for f in foes:
		ui.set_enemy_health(f.index, f.hp, f.max_hp)

func _start_wave(w: int):
	wave_index = w
	var wave := _wave_at(w)
	_spawn_foes(wave)

	var names := PackedStringArray()
	for f in foes:
		names.append(f.name.to_upper())
	var text := wave.intro_text.replace("{enemy}", _join_names(names))
	if wave.title != "":
		text = "%s %s" % [wave.title, text]
	await ui.say(text)
	start_player_turn()

# Runs after anything that can lower an enemy's HP. Plays the death of anyone who just
# fell. Returns true if the whole wave is over (the next wave, or the win, was started).
func _check_downs() -> bool:
	for f in foes:
		if f.hp > 0 or f.defeated:
			continue
		f.defeated = true
		audio.play_enemy_death(f.data)
		ui.set_enemy_alive(f.index, false)
		ui.status_clear(f.node)
		ui.show_text("%s was defeated!" % f.name)
		await anim.play_enemy_death(f.node)
		if not _all_down() and ui.textbox.visible:
			await ui.textbox_closed
	if _all_down():
		await _wave_cleared()
		return true
	return false

func _wave_cleared():
	if wave_index + 1 >= maxi(1, waves.size()):
		await _win_battle()
		return

	var wave := _wave_at(wave_index)
	if wave.clear_text != "":
		await ui.say(wave.clear_text)

	# A new wave starts a fresh round
	shield_fusion = null
	team.end_round()
	for p in party_nodes:
		ui.status_clear(p)
	await _start_wave(wave_index + 1)

func _win_battle():
	_ending = true
	audio.play_win()
	audio.play_cheer(true)
	if puns:
		await puns.play_victory()   # all spectators cheer and jump
	await get_tree().create_timer(.25).timeout
	await audio.wait_for_end_sound()
	get_tree().quit()


# --- Turn flow ---------------------------------------------------------------
func start_player_turn():
	if _ending:
		return
	turn_pos = team.next_living_pos(0)
	if turn_pos == -1:
		await _party_wiped()
		return
	active_index = team.turn_order[turn_pos]
	ui.status_turn_start(ui.party_nodes[active_index])
	ui.show_moves(active_index)

func _on_move_chosen(move_index: int):
	var i := active_index
	var move: MoveData = team.members[i].moves[move_index]
	var foe := _target_foe()   # whoever the selector is on right now

	team.begin_move(i, move_index)
	ui.hide_moves()
	if move.text != "":
		await ui.say(move.text)
	if _ending:
		return
	audio.play_move(move)
	
	var wave_over := false
	match move.kind:
		"attack":
			wave_over = await _do_attack(i, move, foe)
		"defend":
			team.set_guard(i)
			await _play_move_vfx(move, i)
			ui.status_add(ui.party_nodes[i], &"defend", ui.Expire.OWN_TURN | ui.Expire.HIT)
		"taunt":
			team.set_taunt(i)
			await _play_move_vfx(move, i)
			ui.status_add(ui.party_nodes[i], &"taunt")
		"heal":
			await _do_heal(i, move)
		"rally":
			team.set_rally(move.rally_bonus)
			await _play_move_vfx(move, i)
			ui.status_add_to_others(i, &"dmg_up", ui.Expire.TURN_END)

	if wave_over or _ending:
		return   # the wave ended (the next one already started, or the battle is over)
	_advance_turn()

func _advance_turn():
	var next := team.next_living_pos(turn_pos + 1)
	if next == -1:
		ui.status_turn_end(ui.party_nodes[active_index])
		await get_tree().create_timer(.25).timeout
		enemy_turn()
	else:
		turn_pos = next
		ui.status_turn_end(ui.party_nodes[active_index])
		active_index = team.turn_order[turn_pos]
		ui.status_turn_start(ui.party_nodes[active_index])
		ui.show_moves(active_index)


# --- Player moves ------------------------------------------------------------
func _apply_enemy_damage(foe: Foe, dmg: int, attacker: String = "", source: int = -1):
	foe.hp = maxi(0, foe.hp - dmg)
	if source != -1:
		team.add_fusion_charge(source, dmg)   # dealing damage charges that ally's bar
	ui.set_enemy_health(foe.index, foe.hp, foe.max_hp)
	ui.show_enemy_damage_number(foe.index, dmg)
	audio.play_hit()
	audio.play_cheer()

	if _spectators and _spectators.has_method("trigger_damage_reaction"):
		_spectators.trigger_damage_reaction()
	if puns:
		puns.say_dealt(attacker)

# Returns true if this attack ended the wave.
func _do_attack(i: int, move: MoveData, foe: Foe) -> bool:
	var dmg := team.attack_damage(i, move)
	var attacker := team.members[i].name

	if move.attack_anim == "vfx_only":
		await _play_move_vfx(move, i, -1, foe)        # this move's own frames, no tomato roll
		_apply_enemy_damage(foe, dmg, attacker, i)
		await anim.play_enemy_hit(foe.node)
	elif team.members[i].scene_node == "Hero":
		var on_impact := func(): _apply_enemy_damage(foe, dmg, attacker, i)
		await anim.play_tomato_attack(party_nodes[i], on_impact, foe.node)
	else:
		_apply_enemy_damage(foe, dmg, attacker, i)
		await anim.play_enemy_hit(foe.node)

	await ui.say("%s dealt %d damage to %s!" % [attacker, dmg, foe.name])

	if foe.hp > 0 and move.enemy_attack_down > 0.0:
		await _apply_enemy_attack_down(foe, move.enemy_attack_down)
	return await _check_downs()

func _apply_enemy_attack_down(foe: Foe, amount: float):
	foe.atk_mult = minf(foe.atk_mult, 1.0 - amount)   # the strongest weakening wins; they don't stack
	ui.status_add(foe.node, &"atk_down", ui.Expire.NONE, 1,
		{"percent": int(round((1.0 - foe.atk_mult) * 100.0))})
	await ui.say("%s's next attack is weakened!" % foe.name)

# Plays the move's effect. `user` is who used the move; `healed` is the ally a heal landed on;
# `foe` is the enemy an "enemy" effect plays on (defaults to the selected one).
func _play_move_vfx(move: MoveData, user: int, healed: int = -1, foe: Foe = null):
	if move.vfx_frames.is_empty() and move.vfx_back_frames.is_empty():
		return
	if move.vfx_target == "screen":
		await anim.play_fullscreen_vfx(move.vfx_frames, move.vfx_frame_time, move.vfx_fade_time)
		return

	var mode := move.vfx_target
	if mode == "default":
		if move.kind == "rally":
			mode = "all_allies"
		elif healed != -1:
			mode = "healed"
		elif move.kind == "attack":
			mode = "enemy"
		else:
			mode = "self"

	var targets: Array = []
	match mode:
		"all_allies":
			for k in party_nodes.size():
				if team.is_alive(k):
					targets.append(party_nodes[k])
		"enemy":
			var tf: Foe = foe if foe != null else _target_foe()
			if tf != null:
				targets.append(tf.node)
		"healed":
			targets.append(party_nodes[healed])
		_:
			targets.append(party_nodes[user])

	await anim.play_vfx(targets, move.vfx_frames, move.vfx_frame_time, move.vfx_scale,
		move.vfx_offset, move.vfx_behind, move.vfx_back_frames, move.vfx_anchor)

func _do_heal(healer: int, move: MoveData):
	var target := team.heal_target(healer)
	await _play_move_vfx(move, healer, target)   # effect first, then the HP changes
	var result := team.heal_lowest(healer, move.heal_amount)   # emits health_changed -> UI updates
	ui.show_heal_number(result.index, move.heal_amount)
	audio.play_heal()
	await ui.say("%s recovered %d HP!" % [team.members[result.index].name, result.healed])


# --- Enemy turn --------------------------------------------------------------
func enemy_turn():
	if _ending:
		return

	for foe in foes.duplicate():
		if foe.hp <= 0:
			continue

		if foe.dot_turns > 0:
			await _tick_dot(foe)
			var wave_over: bool = await _check_downs()
			if wave_over or _ending:
				return
			if foe.hp <= 0:
				continue   # the DOT finished it off, so it doesn't attack

		await _foe_attack(foe)
		if _ending:
			return

	shield_fusion = null
	team.end_round()
	start_player_turn()

# One enemy's whole attack: pick targets, announce it, then strike each target.
func _foe_attack(foe: Foe):
	var base_dmg := maxi(1, int(foe.damage * foe.atk_mult))
	var dmg := base_dmg
	var targets: Array[int] = []
	var target_label := ""

	if foe.kind == "all":
		# Hits every living ally for a smaller share of the damage
		for k in party_nodes.size():
			if team.is_alive(k):
				targets.append(k)
		if targets.is_empty():
			return
		dmg = maxi(1, int(base_dmg * float(_prop(foe.data, "all_damage_ratio", 0.5))))
		target_label = "the whole party"
	else:
		# Usually one ally. A knife enemy sometimes makes a wide swing at two
		if foe.kind == "knife" and randf() < double_attack_chance:
			targets = team.pick_enemy_targets(2)
		if targets.size() < 2:
			targets.clear()
			targets.append(team.pick_enemy_target())
		else:
			dmg = maxi(1, int(base_dmg * double_attack_damage_ratio))
		target_label = team.members[targets[0]].name

	var text := str(_prop(foe.data, "attack_text", "{enemy} slices at {target} OWCH!"))
	await ui.say(text.replace("{enemy}", foe.name).replace("{target}", target_label))

	_shield_dot_done = false
	for n in targets.size():
		if foe.kind == "knife" and n > 0:
			await ui.say(double_attack_text.replace("{enemy}", foe.name))
		await _enemy_strike(foe, targets[n], dmg)
		if _ending:
			return

	foe.atk_mult = 1.0      # a Locular Lob weakening only lasts for this one attack
	ui.status_remove(foe.node, &"atk_down")

# One hit on one ally: animation, then block or damage. (The round ends in enemy_turn.)
func _enemy_strike(foe: Foe, idx: int, dmg: int):
	var target := team.members[idx]
	audio.play_enemy_attack(foe.data)
	if foe.kind == "knife":
		await anim.play_knife_attack(party_nodes[idx], foe.node)
	else:
		await anim.play_enemy_lunge(foe.node, party_nodes[idx])

	if team.is_guarding(idx):
		if puns:
			puns.say_blocked(target.name)
		await anim.play_mini_shake()
		await ui.say("%s defended successfully!" % target.name)
		ui.status_hit(ui.party_nodes[idx])
		team.consume_guard(idx)   # blocks the next hit only (needs consume_guard in team_manager.gd)
		if shield_fusion != null and not _shield_dot_done:
			_shield_dot_done = true
			if shield_fusion.dot_damage > 0 and shield_fusion.dot_turns > 0:
				await _try_apply_dot(foe, shield_fusion)
	else:
		# Impact: HP drops and the screen shakes immediately, then the text
		team.damage_member(idx, dmg)
		ui.show_party_damage_number(idx, dmg)
		audio.play_damage()
		audio.play_jeer()
		if puns:
			puns.say_taken(target.name)
		await anim.play_shake()
		await ui.say("%s dealt %d damage to %s!" % [foe.name, dmg, target.name])

		if foe.kind == "drain":
			await _drain(foe, dmg)

		if not team.is_alive(idx):
			audio.play_death(target.death_sfx)
			await anim.play_party_death(party_nodes[idx], target.death_frames)
			await ui.say("%s was knocked out!" % target.name)
			ui.status_clear(ui.party_nodes[idx])

	if not _party_alive():
		await _party_wiped()

# "drain" enemies heal themselves for a share of the damage they dealt.
func _drain(foe: Foe, dealt: int):
	if foe.hp <= 0:
		return
	var heal := maxi(1, int(dealt * float(_prop(foe.data, "drain_ratio", 0.5))))
	var gained := mini(foe.max_hp, foe.hp + heal) - foe.hp
	if gained <= 0:
		return
	foe.hp += gained
	ui.set_enemy_health(foe.index, foe.hp, foe.max_hp)
	ui.show_enemy_heal_number(foe.index, gained)
	audio.play_heal()
	await ui.say(drain_text.replace("{enemy}", foe.name).replace("{amount}", str(gained)))

func _party_wiped():
	_ending = true
	audio.play_lose()
	ui.show_text("Your party was defeated...")
	# Play every remaining party member's death animation (they all go down).
	for k in party_nodes.size():
		if team.is_alive(k):
			var m = team.members[k]
			audio.play_death(m.death_sfx)
			await anim.play_party_death(party_nodes[k], m.death_frames)
			ui.status_clear(party_nodes[k])
	audio.play_jeer(true)
	if puns:
		await puns.play_defeat()   # all spectators cry
	if ui.textbox.visible:
		await ui.textbox_closed
	await audio.wait_for_end_sound()
	get_tree().quit()


# --- Fusions -----------------------------------------------------------------
func _on_fusion_chosen():
	var i := active_index
	var fusion := team.find_fusion(i)
	if fusion == null:
		return
	var users := team.fusion_users(fusion)
	team.spend_fusion(users, i)
	var foe := _target_foe()
	ui.hide_moves()
	await ui.say(fusion.text)
	if _ending:
		return

	var wave_over := false
	match fusion.fusion_effect:
		"party_shield":
			await _do_party_shield(i, fusion)
		"heal_buff":
			await _do_heal_buff(i, fusion)
		_:
			wave_over = await _do_fusion_attack(i, users, fusion, foe)
	if wave_over or _ending:
		return
	_advance_turn()

# Returns true if this attack ended the wave.
func _do_fusion_attack(actor: int, users: Array[int], fusion: FusionData, foe: Foe) -> bool:
	var dmg := team.fusion_damage(users, fusion)
	await _play_move_vfx(fusion, actor, -1, foe)
	_apply_enemy_damage(foe, dmg, team.members[actor].name)   # no source, so a fusion doesn't recharge bars
	await anim.play_enemy_hit(foe.node)
	await ui.say("%s dealt %d damage to %s!" % [fusion.name, dmg, foe.name])
	if foe.hp > 0 and fusion.dot_damage > 0 and fusion.dot_turns > 0:
		await _try_apply_dot(foe, fusion)
	return await _check_downs()

func _do_party_shield(actor: int, fusion: FusionData):
	for k in party_nodes.size():
		if team.is_alive(k):
			team.set_guard(k)          # whole party blocks the next enemy attack
	shield_fusion = fusion
	await _play_move_vfx(fusion, actor)

func _do_heal_buff(actor: int, fusion: FusionData):
	await _play_move_vfx(fusion, actor)

	var any_healed := false
	for r in team.heal_party(fusion.heal_amount):   # emits health_changed -> bars update
		if r.healed > 0:
			ui.show_heal_number(r.index, r.healed)
			any_healed = true
	if any_healed:
		audio.play_heal()

	# If nobody is left to act this round, carry the buff into the next round
	var rounds := fusion.buff_rounds
	if team.next_living_pos(turn_pos + 1) == -1:
		rounds += 1
	team.set_rally(fusion.rally_bonus, rounds)

	await ui.say("The party recovers %d HP and feels fired up!" % fusion.heal_amount)


# --- Damage over time (per enemy) ---------------------------------------------
func _tick_dot(foe: Foe):
	foe.dot_turns -= 1
	if foe.dot_turns > 0:
		ui.status_add(foe.node, &"dot", ui.Expire.NONE, foe.dot_turns,
			{"name": foe.dot_name, "damage": foe.dot_damage, "turns": foe.dot_turns})
	else:
		ui.status_remove(foe.node, &"dot")
	foe.hp = maxi(0, foe.hp - foe.dot_damage)
	ui.set_enemy_health(foe.index, foe.hp, foe.max_hp)
	ui.show_enemy_damage_number(foe.index, foe.dot_damage)
	audio.play_damage()
	await anim.play_enemy_hit(foe.node)
	await ui.say("%s takes %d damage from the %s!" % [foe.name, foe.dot_damage, foe.dot_name])

# Returns true if the new DOT took effect. A weaker DOT never overrides a stronger one.
func _apply_enemy_dot(foe: Foe, dmg: int, turns: int, dot_name: String) -> bool:
	if foe.dot_turns > 0:
		if dmg < foe.dot_damage:
			return false
		if dmg == foe.dot_damage and turns <= foe.dot_turns:
			return false
	foe.dot_damage = dmg
	foe.dot_turns = turns
	foe.dot_name = dot_name
	ui.status_add(foe.node, &"dot", ui.Expire.NONE, turns,
		{"name": dot_name, "damage": dmg, "turns": turns})
	return true

func _try_apply_dot(foe: Foe, fusion: FusionData):
	if _apply_enemy_dot(foe, fusion.dot_damage, fusion.dot_turns, fusion.dot_name):
		await ui.say("%s is afflicted with %s!" % [foe.name, fusion.dot_name])
	else:
		await ui.say("%s is already suffering a stronger effect!" % foe.name)


# Searches every child (and their children) for the node running battle_audio.gd.
func _find_audio(node: Node) -> BattleAudio:
	for c in node.get_children():
		if c is BattleAudio:
			return c
		var found := _find_audio(c)
		if found != null:
			return found
	return null
