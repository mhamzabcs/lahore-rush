extends SceneTree
## Regenerates the input map in project.godot from the table below.
##   godot --headless --path godot --script res://tools/setup_input.gd
## Physical key codes, so WASD stays in the same place on non-QWERTY layouts.

const ACTIONS := {
	"accelerate": [KEY_W, KEY_UP],
	"brake": [KEY_S, KEY_DOWN],
	"steer_left": [KEY_A, KEY_LEFT],
	"steer_right": [KEY_D, KEY_RIGHT],
	"jump": [KEY_SPACE],
	"handbrake": [KEY_C],
	"nitro": [KEY_SHIFT],
	"look_back": [KEY_B],
	"start": [KEY_ENTER],
	"pause": [KEY_P],
	"restart": [KEY_R],
	"mute": [KEY_M],
	"online": [KEY_O],
}


func _init() -> void:
	for action: String in ACTIONS:
		var events: Array[InputEventKey] = []
		for key: Key in ACTIONS[action]:
			var ev := InputEventKey.new()
			ev.device = -1 # match every keyboard device
			ev.physical_keycode = key
			events.append(ev)
		ProjectSettings.set_setting("input/" + action, {"deadzone": 0.2, "events": events})
	var err := ProjectSettings.save()
	print("input map saved (%d actions): %s" % [ACTIONS.size(), error_string(err)])
	quit(0 if err == OK else 1)
