class_name XrRehearsal
extends RefCounted
## Stage.rehearse's pattern from Degrees of Freedom (game/view/stage.gd), for
## the Neon Brass WorldView: in the dark before the first picture, draw one of
## every kind of mesh and multimesh so the graphics card builds its pipelines
## and the first jump does not hitch. Everything changed is recorded and put
## back exactly, including visibility, multimesh counts, custom AABBs and LOD
## bias. Pure enough to unit-test with any node tree.

static func snapshot(root: Node) -> Dictionary:
	var saved := {"multimesh": {}, "mesh": {}}
	if root == null:
		return saved
	for n in root.find_children("*", "MultiMeshInstance3D", true, false):
		var mm := (n as MultiMeshInstance3D).multimesh
		if mm != null:
			(saved["multimesh"] as Dictionary)[n] = [mm.visible_instance_count, n.visible]
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			(saved["mesh"] as Dictionary)[n] = [mi.visible, mi.custom_aabb, mi.lod_bias]
	return saved


static func begin(saved: Dictionary) -> void:
	for n in saved.get("multimesh", {}):
		if is_instance_valid(n) and n.multimesh != null:
			n.visible = true
			n.multimesh.visible_instance_count = 1
	for n in saved.get("mesh", {}):
		if is_instance_valid(n):
			n.visible = true
			n.custom_aabb = AABB(Vector3.ONE * -10000.0, Vector3.ONE * 20000.0)
			n.lod_bias = maxf(n.lod_bias, 100.0)


static func restore(saved: Dictionary) -> void:
	var mm_saved: Dictionary = saved.get("multimesh", {})
	for n in mm_saved:
		if is_instance_valid(n) and n.multimesh != null:
			var v: Array = mm_saved[n]
			n.multimesh.visible_instance_count = int(v[0])
			n.visible = bool(v[1])
	var mesh_saved: Dictionary = saved.get("mesh", {})
	for n in mesh_saved:
		if is_instance_valid(n):
			var m: Array = mesh_saved[n]
			n.visible = bool(m[0])
			n.custom_aabb = m[1]
			n.lod_bias = float(m[2])


static func active(saved: Dictionary) -> bool:
	return not (saved.get("multimesh", {}) as Dictionary).is_empty() or not (saved.get("mesh", {}) as Dictionary).is_empty()
