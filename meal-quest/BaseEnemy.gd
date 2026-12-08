extends Resource

@export var name: String = "Enemy"
@export var texture: Texture = null
@export var health: int = 100
@export var damage: int = 10

@export_group("Wave behaviour")
@export_enum("knife", "drain", "all") var attack_kind := "knife"   # knife = one ally (sometimes two) | drain = one ally, heals itself | all = every living ally
@export_multiline var attack_text := "{enemy} slices at {target} OWCH!"
@export var damaged_texture: Texture2D = null                       # shown under 50% HP (blank = none; the knife falls back to the UI's Enemy Damaged Tex)
@export var display_size := Vector2.ZERO                            # (0, 0) = keep the size of the Enemy node
@export_range(0.0, 1.0, 0.05) var drain_ratio := 0.5                # "drain": share of the damage dealt that it heals back
@export_range(0.1, 1.0, 0.05) var all_damage_ratio := 0.5           # "all": each ally takes this share of its damage
