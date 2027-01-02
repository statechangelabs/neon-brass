class_name XrBoard
extends MeshInstance3D
## A SubViewport drawn onto a 3D quad, following Degrees of Freedom
## game/headset/board.gd: the viewport is drawn a few times a second (or when
## something changes) and costs nothing between draws. Boards are children of
## the desk in room metres, so they are world-locked and never head-locked.

class Canvas extends Control:
	var paint: Callable

	func _draw() -> void:
		if paint.is_valid():
			paint.call(self, size)


var view := SubViewport.new()
var canvas := Canvas.new()
var px_size := Vector2i(512, 256)
var quad_m := Vector2(0.64, 0.32)
var _drawn := -9999
var _dirty := true
var _material: StandardMaterial3D
var _interval_ms := 200


## Build the viewport, canvas and quad material. Call once before adding the
## board to the tree; `painter` is `func(canvas: Control, size: Vector2)`.
func setup(p_px: Vector2i, p_quad_m: Vector2, painter: Callable, fine: int = XrTabletopMath.BOARD_FINE) -> void:
	px_size = p_px
	quad_m = p_quad_m
	view.size = px_size * maxi(fine, 1)
	view.size_2d_override = px_size
	view.size_2d_override_stretch = true
	view.transparent_bg = true
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.gui_disable_input = true
	add_child(view)
	canvas.paint = painter
	canvas.size = Vector2(px_size)
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.add_child(canvas)
	var q := QuadMesh.new()
	q.size = quad_m
	mesh = q
	_material = XrLook.board_material(view.get_texture())
	material_override = _material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func set_painter(painter: Callable) -> void:
	canvas.paint = painter
	_mark_dirty()


func refresh(force: bool = false) -> void:
	var now := Time.get_ticks_msec()
	if not force and not _dirty and now - _drawn < _interval_ms:
		return
	_drawn = now
	_dirty = false
	canvas.queue_redraw()
	view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _mark_dirty() -> void:
	_dirty = true


## Fade the whole board (0..1), used when it is summoned.
func set_opacity(a: float) -> void:
	var v := clampf(a, 0.0, 1.0)
	if _material != null:
		_material.albedo_color.a = 0.96 * v


## Board transform in room metres, relative to the desk it stands on.
func room_transform(desk_xf: Transform3D) -> Transform3D:
	return XrTabletopMath.board_room_transform(desk_xf, transform)
