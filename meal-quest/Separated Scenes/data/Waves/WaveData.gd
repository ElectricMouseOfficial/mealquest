class_name WaveData
extends Resource
## One wave of the battle. Drag these into the "Waves" array on the Battle node, in order.

@export var title := ""   # shown before the intro, e.g. "Wave 1!" or "MINI BOSS!" (blank = nothing)
@export_multiline var intro_text := "A determined {enemy} appears!"   # {enemy} = the names of everything in this wave
@export var enemies: Array[Resource] = []   # 1 to 3 enemy resources (same kind you used for the old single Enemy slot)
@export_multiline var clear_text := "Wave cleared!"   # shown when this wave is beaten (never shown after the last wave; blank = skip)
