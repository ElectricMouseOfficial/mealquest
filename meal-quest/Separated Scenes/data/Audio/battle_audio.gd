class_name BattleAudio
extends Node
## Music and sound effects for the battle. Drag audio files onto the slots in the Inspector.
## Per-move sounds (Broil, Dinner Call, Taunt, ...) live in each move's own .tres file ("Sound" group).
## Per-character death sounds live in each party member's .tres file ("Death Sfx").
## Per-enemy attack and death sounds live in each enemy's .tres file ("Sound" group). Blank = the shared ones below.

@export_group("Music")
@export var music: AudioStream                              # drag your background music here
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var music_volume_db := -6.0
@export var music_fade_in := 1.0                            # seconds (0 = start at full volume)
@export var music_loop_start := 0.0                         # seconds into the track where the loop begins (0 = loop the whole track)

@export_group("Sound effects")
@export var damage_sfx: AudioStream                         # played whenever anyone takes damage
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var damage_volume_db := 0.0
@export_range(0.0, 0.5, 0.01) var damage_pitch_variation := 0.08   # random pitch so repeats don't sound identical
@export var heal_sfx: AudioStream                           # played whenever healing lands
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var heal_volume_db := 0.0
@export var slice_sfx: AudioStream                          # an enemy starts its attack (an enemy's own Attack Sfx wins)
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var slice_volume_db := 0.0
@export var hit_sfx: AudioStream                            # a food hits an enemy (blank = uses Damage Sfx)
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var hit_volume_db := 0.0
@export var death_sfx: AudioStream                          # generic knock-out sound (a member's own sound wins)
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var death_volume_db := 0.0
@export var enemy_death_sfx: AudioStream                    # an enemy is defeated (an enemy's own Death Sfx wins)
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var enemy_death_volume_db := 0.0

@export_group("Battle end")
@export var win_sfx: AudioStream                            # the battle is won
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var win_volume_db := 0.0
@export var lose_sfx: AudioStream                           # the party is wiped out
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var lose_volume_db := 0.0
@export var fade_music_on_end := true                       # fade the music out so the win / lose sound is clear
@export var end_music_fade := 0.6                           # seconds

@export_group("Crowd")
@export var cheer_sfx: AudioStream                          # the food lands a hit / wins
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var cheer_volume_db := -6.0
@export var jeer_sfx: AudioStream                           # the food gets hit / loses
@export_range(-40.0, 6.0, 0.5, "suffix:dB") var jeer_volume_db := -6.0
@export_range(0.0, 1.0, 0.05) var crowd_react_chance := 0.4   # chance the crowd reacts to a normal hit (win/lose always react)

var _music_player: AudioStreamPlayer
var _end_player: AudioStreamPlayer   # the win / lose sound, so the battle can wait for it before quitting


func _ready():
	print("BattleAudio ready at ", get_path(), " has_music=", music != null)
	_music_player = AudioStreamPlayer.new()
	_music_player.name = "MusicPlayer"
	add_child(_music_player)
	_music_player.finished.connect(_restart_music)


func play_music():
	print("play_music called on ", get_path(), " has_music=", music != null)
	if music == null:
		return
	_music_player.stream = music
	if music_fade_in > 0.0:
		_music_player.volume_db = -60.0
		_music_player.play()
		create_tween().tween_property(_music_player, "volume_db", music_volume_db, music_fade_in)
	else:
		_music_player.volume_db = music_volume_db
		_music_player.play()

# Called when the track ends: jump back to the loop point instead of the very start.
func _restart_music():
	var start := music_loop_start
	if music == null or start >= music.get_length():
		start = 0.0                  # a loop point past the end of the track would never play
	_music_player.play(start)

func stop_music(fade_out := 1.0):
	if not _music_player.playing:
		return
	if fade_out > 0.0:
		var t := create_tween()
		t.tween_property(_music_player, "volume_db", -60.0, fade_out)
		await t.finished
	_music_player.stop()

func play_damage():
	_play_sfx(damage_sfx, damage_volume_db, damage_pitch_variation)

func play_heal():
	_play_sfx(heal_sfx, heal_volume_db)

func play_slice():
	_play_sfx(slice_sfx, slice_volume_db, 0.05)

# An enemy's attack. Uses the enemy's own Attack Sfx if it has one, otherwise the shared Slice Sfx.
func play_enemy_attack(enemy: Resource = null):
	var own = enemy.get("attack_sfx") if enemy != null else null
	if own is AudioStream:
		_play_sfx(own, slice_volume_db, 0.05)
	else:
		play_slice()

func play_hit():
	if hit_sfx != null:
		_play_sfx(hit_sfx, hit_volume_db, damage_pitch_variation)
	else:
		play_damage()          # no hit sound assigned: fall back to the generic one

func play_death(member_sfx: AudioStream = null):
	_play_sfx(member_sfx if member_sfx != null else death_sfx, death_volume_db)

# An enemy falls. Uses the enemy's own Death Sfx if it has one, otherwise the shared Enemy Death Sfx.
func play_enemy_death(enemy: Resource = null):
	var own = enemy.get("death_sfx") if enemy != null else null
	_play_sfx(own if own is AudioStream else enemy_death_sfx, enemy_death_volume_db)

func play_win():
	if fade_music_on_end:
		stop_music(end_music_fade)
	_end_player = _play_sfx(win_sfx, win_volume_db)

func play_lose():
	if fade_music_on_end:
		stop_music(end_music_fade)
	_end_player = _play_sfx(lose_sfx, lose_volume_db)

# Waits until the win / lose sound has finished (returns at once if there isn't one),
# so the game doesn't quit in the middle of it.
func wait_for_end_sound():
	if _end_player != null and is_instance_valid(_end_player) and _end_player.playing:
		await _end_player.finished

# A move's own sound: set on the move's .tres (Sound group). Does nothing if the move has none,
# and is safe even if the move script doesn't have the Sound fields yet.
func play_move(move: Resource):
	if move == null:
		return
	var stream = move.get("sfx")
	if not (stream is AudioStream):
		return
	var vol = move.get("sfx_volume_db")
	var pitch = move.get("sfx_pitch_variation")
	_play_sfx(stream, vol if vol != null else 0.0, pitch if pitch != null else 0.0)

func play_cheer(always := false):
	if always or randf() < crowd_react_chance:
		_play_sfx(cheer_sfx, cheer_volume_db)

func play_jeer(always := false):
	if always or randf() < crowd_react_chance:
		_play_sfx(jeer_sfx, jeer_volume_db)

# Each sound gets its own player, so quick repeats overlap instead of cutting each other off.
# Returns the player (or null if there was no sound).
func _play_sfx(stream: AudioStream, volume_db: float, pitch_variation := 0.0) -> AudioStreamPlayer:
	if stream == null:
		return null
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = 1.0 + randf_range(-pitch_variation, pitch_variation)
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()
	return p
