class_name RainRipples
extends Node3D
## Continuously spawns expanding, fading circular raindrop ripple rings across water tiles.

## Maximum number of simultaneous active ripples on the water surface.
@export var max_ripples: int = 42
## Average spawn interval between new raindrops in seconds.
@export var spawn_interval: float = 0.06
## Water surface Y offset so ripples sit cleanly above the water plane.
@export var ripple_y: float = 0.025

var _water_cells: Array[Vector2i] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _spawn_accum: float = 0.0
var _base_spawn_interval: float = 0.06
var _effective_spawn_interval: float = 0.06
var _intensity_multiplier: float = 1.0
var _active: Array[Dictionary] = []
var _ring_mesh: TorusMesh
var _base_shader: Shader


func _ready() -> void:
	_rng.seed = 4099
	_base_spawn_interval = maxf(spawn_interval, 0.01)
	_effective_spawn_interval = _base_spawn_interval
	_ring_mesh = TorusMesh.new()
	_ring_mesh.inner_radius = 0.82
	_ring_mesh.outer_radius = 1.0
	_ring_mesh.rings = 24
	_ring_mesh.ring_segments = 4
	_build_ring_shader()
	refresh_water_cells()


## Clears all active ripple nodes, reloads water tiles from the active district,
## and pre-populates mid-expansion ripples for immediate visual continuity.
func refresh_water_cells() -> void:
	for item: Dictionary in _active:
		var mesh_node: MeshInstance3D = item["node"] as MeshInstance3D
		if is_instance_valid(mesh_node):
			remove_child(mesh_node)
			mesh_node.queue_free()
	_active.clear()
	_spawn_accum = 0.0
	_water_cells = TownMap.get_water_cells(false)

	# Pre-populate a few mid-expansion ripples so frame 1 already shows rain texture.
	for _i: int in range(16):
		var spawned: Dictionary = _spawn_ripple()
		if not spawned.is_empty():
			spawned["age"] = _rng.randf_range(0.05, float(spawned["duration"]) * 0.82)
			_apply_ripple_visual(spawned)


## Smoothly scales rain ripple spawn rate relative to the base interval, clamped to sane bounds.
func set_storm_intensity(multiplier: float) -> void:
	_intensity_multiplier = clampf(multiplier, 0.35, 3.0)
	_effective_spawn_interval = clampf(_base_spawn_interval / _intensity_multiplier, 0.018, 0.25)


func _process(delta: float) -> void:
	_spawn_accum += delta
	var effective_max: int = clampi(
		int(round(float(max_ripples) * clampf(_intensity_multiplier, 0.6, 1.8))),
		12,
		96
	)
	while _spawn_accum >= _effective_spawn_interval:
		_spawn_accum -= _effective_spawn_interval
		if _active.size() < effective_max:
			_spawn_ripple()

	var idx: int = _active.size() - 1
	while idx >= 0:
		var item: Dictionary = _active[idx]
		var age: float = float(item["age"]) + delta
		var duration: float = float(item["duration"])
		if age >= duration:
			var mesh_node: MeshInstance3D = item["node"] as MeshInstance3D
			mesh_node.queue_free()
			_active.remove_at(idx)
		else:
			item["age"] = age
			_apply_ripple_visual(item)
		idx -= 1


func _build_ring_shader() -> void:
	_base_shader = Shader.new()
	_base_shader.code = """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float alpha_val : hint_range(0.0, 1.0) = 0.35;
uniform vec4 ring_color : source_color = vec4(0.76, 0.87, 0.99, 1.0);

void fragment() {
	ALBEDO = ring_color.rgb * alpha_val;
	ALPHA = alpha_val;
}
"""


func _spawn_ripple() -> Dictionary:
	if _water_cells.is_empty():
		return {}
	var cell: Vector2i = _water_cells[_rng.randi_range(0, _water_cells.size() - 1)]
	var center: Vector3 = TownMap.grid_to_world(cell, ripple_y)
	var jitter: float = TownMap.TILE_SIZE * 0.34
	center.x += _rng.randf_range(-jitter, jitter)
	center.z += _rng.randf_range(-jitter, jitter)

	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = _base_shader
	mat.set_shader_parameter("alpha_val", 0.38)

	var mesh_node: MeshInstance3D = MeshInstance3D.new()
	mesh_node.mesh = _ring_mesh
	mesh_node.material_override = mat
	mesh_node.position = center
	mesh_node.scale = Vector3(0.08, 0.04, 0.08)
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_node)

	var item: Dictionary = {
		"node": mesh_node,
		"material": mat,
		"age": 0.0,
		"duration": _rng.randf_range(0.85, 1.45),
		"max_radius": _rng.randf_range(0.24, 0.44),
		"peak_alpha": _rng.randf_range(0.36, 0.58),
	}
	_active.append(item)
	return item


func _apply_ripple_visual(item: Dictionary) -> void:
	var progress: float = clampf(float(item["age"]) / maxf(float(item["duration"]), 0.001), 0.0, 1.0)
	var eased: float = 1.0 - pow(1.0 - progress, 2.0)
	var radius: float = lerpf(0.04, float(item["max_radius"]), eased)
	var mesh_node: MeshInstance3D = item["node"] as MeshInstance3D
	mesh_node.scale = Vector3(radius, 0.025, radius)

	var alpha: float = (1.0 - progress) * (1.0 - progress) * float(item["peak_alpha"])
	var mat: ShaderMaterial = item["material"] as ShaderMaterial
	mat.set_shader_parameter("alpha_val", alpha)
