extends SceneTree
func _initialize() -> void:
	var directory := OS.get_cmdline_user_args()[0]
	var a := Image.load_from_file(directory.path_join("native-splats.png"))
	var b := Image.load_from_file(directory.path_join("v9-dry.png"))
	a.convert(Image.FORMAT_RGB8)
	b.convert(Image.FORMAT_RGB8)
	var mask := Image.load_from_file(directory.path_join("native-mask.png"))
	var total: float=0
	var foreground: float=0
	var count: int=0
	var silhouette: int=0
	var overlap: int=0
	for y in a.get_height():
		for x in a.get_width():
			var p:=a.get_pixel(x,y)
			var q:=b.get_pixel(x,y)
			var delta: float=(absf(p.r-q.r)+absf(p.g-q.g)+absf(p.b-q.b))*255/3
			total+=delta
			var native_terrain: bool=mask.get_pixel(x,y).r>0.9
			var sky:=b.get_pixel(0,y)
			var browser_terrain: bool=absf(q.r-sky.r)+absf(q.g-sky.g)+absf(q.b-sky.b)>0.05
			silhouette+=int(native_terrain!=browser_terrain)
			overlap+=int(native_terrain and browser_terrain)
			if native_terrain:
				foreground+=delta
				count+=1
	var report={"mean_rgb_255":total/(a.get_width()*a.get_height()),"native_terrain_mean_rgb_255":foreground/maxi(count,1),"native_terrain_pixels":count,"approximate_silhouette_mismatch":silhouette,"approximate_overlap":overlap}
	var file:=FileAccess.open(directory.path_join("v9-comparison.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"\t"))
	quit()
