class_name ButtonFx extends RefCounted

## ButtonFx.attach(button) wires hover lift on a Button: 1.0 → 1.02 scale on
## mouse_entered, back on mouse_exited. Press depress comes from the
## Button/pressed StyleBox (no scale tween there — would conflict).
##
## Skipped for compact variations like Chip / PlayerRow where the scale
## micro-jitter reads as noise rather than affordance.

const HOVER_SCALE: float = 1.02
const HOVER_DURATION: float = 0.12

const _SKIP_VARIATIONS := ["Chip", "ChipShort", "ChipMedium", "ChipLong", "ChipExposed", "PlayerRow"]


static func attach(btn: Button) -> void:
	if btn == null:
		return
	if _SKIP_VARIATIONS.has(str(btn.theme_type_variation)):
		return
	btn.pivot_offset = btn.size / 2.0
	btn.resized.connect(func(): btn.pivot_offset = btn.size / 2.0)
	btn.mouse_entered.connect(func(): _tween_scale(btn, HOVER_SCALE))
	btn.mouse_exited.connect(func(): _tween_scale(btn, 1.0))


static func _tween_scale(btn: Button, target: float) -> void:
	if not is_instance_valid(btn):
		return
	var tween := btn.create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tween.tween_property(btn, "scale", Vector2(target, target), HOVER_DURATION)


static func attach_recursive(root: Node) -> void:
	if root is Button:
		attach(root as Button)
	for child in root.get_children():
		attach_recursive(child)
