extends SceneTree

const Build = preload("res://addons/estragon/editor/build_service.gd")

func _initialize() -> void:
	var report: Dictionary = Build.run_build()
	print(JSON.stringify(report))
	quit(0 if report.ok and "workbench/generated/Workbench.gd" in report.outputs else 1)
