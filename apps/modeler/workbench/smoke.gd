extends SceneTree

const Proof = preload("res://workbench/verification.gd")

func _initialize() -> void:
	_verify.call_deferred()

func _verify() -> void:
	var packed := load("res://workbench/workbench.tscn") as PackedScene
	if packed == null:
		quit(1)
		return
	var workbench := packed.instantiate() as Control
	root.add_child(workbench)
	var proof := Proof.new()
	root.add_child(proof)
	var args := OS.get_cmdline_user_args()
	var output := ""
	var capture := args.find("--output")
	if capture >= 0 and capture+1 < args.size():
		output = args[capture+1]
	var legacy := args.find("--capture")
	var legacy_capture: String = args[legacy+1] if legacy >= 0 and legacy+1 < args.size() else ""
	proof.run.call_deferred(workbench,output,legacy_capture)
