class_name TownBuilder
extends Node3D
## Procedurally constructs the flooded 24x13 town architecture, roofs, lit facades,
## window water reflections, chimneys, skylights, corner trees, and floodwater AO mask.

## Deterministic RNG seed for reproducible town layout details.
@export var town_seed: int = 1337
## Path to the optional parent WaterPlane node to receive AO and noise textures.
@export var water_plane_path: NodePath = NodePath("../WaterPlane")

const MODEL_ROOF_H: String = "res://assets/models/building_roof_h.glb"
const MODEL_ROOF_V: String = "res://assets/models/building_roof_v.glb"
const MODEL_ROOF_HIP: String = "res://assets/models/building_roof_hip.glb"
const MODEL_CHIMNEY: String = "res://assets/models/chimney_cluster.glb"
const MODEL_SKYLIGHT: String = "res://assets/models/skylight.glb"
const MODEL_TREE: String = "res://assets/models/tree_cluster.glb"

const TEX_SHINGLES_ALBEDO: String = "res://assets/textures/roof_shingles_albedo.png"
const TEX_SHINGLES_NORMAL: String = "res://assets/textures/roof_shingles_normal.png"
const TEX_STUCCO_ALBEDO: String = "res://assets/textures/facade_stucco_albedo.png"
const TEX_WATER_NOISE: String = "res://assets/textures/water_noise.png"
const SHADER_REFLECTION: String = "res://shaders/reflection.gdshader"

const WALL_HEIGHT: float = 1.35
const ROOF_PEAK_HEIGHT: float = 1.96
const ROOF_HALF_SPAN: float = 1.06
const ROOF_SLOPE_RAD: float = 0.522  # atan((1.96 - 1.35) / 1.06)
const REFLECTION_Y: float = 0.018
const AO_SKIRT_Y: float = 0.012
const MAX_TREE_CLUSTERS: int = 8

## Five muted nocturnal roof palettes inspired by the reference artwork.
const ROOF_PALETTES: Array[Color] = [
	Color(0.38, 0.47, 0.60, 1.0),  # Readable muted slate blue
	Color(0.61, 0.39, 0.35, 1.0),  # Warm dusty terracotta
	Color(0.37, 0.39, 0.45, 1.0),  # Weathered charcoal-gray
	Color(0.39, 0.50, 0.45, 1.0),  # Muted olive-slate
	Color(0.58, 0.48, 0.36, 1.0),  # Warm ochre-tan
]

const COLOR_WIN_AMBER: Color = Color(1.0, 0.72, 0.28, 1.0)
const COLOR_WIN_PALE: Color = Color(1.0, 0.86, 0.52, 1.0)
const COLOR_WIN_BLUE: Color = Color(0.46, 0.72, 1.0, 1.0)
const COLOR_WIN_DARK: Color = Color(0.10, 0.12, 0.17, 1.0)

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _scene_roof_h: PackedScene
var _scene_roof_v: PackedScene
var _scene_roof_hip: PackedScene
var _scene_chimney: PackedScene
var _scene_skylight: PackedScene
var _scene_tree: PackedScene

var _tex_shingles_albedo: Texture2D
var _tex_shingles_normal: Texture2D
var _tex_stucco_albedo: Texture2D
var _tex_water_noise: Texture2D

var _wall_material: StandardMaterial3D
var _roof_materials: Array[StandardMaterial3D] = []
var _win_mat_amber: StandardMaterial3D
var _win_mat_pale: StandardMaterial3D
var _win_mat_blue: StandardMaterial3D
var _win_mat_dark: StandardMaterial3D
var _frame_material: StandardMaterial3D
var _skirt_material: StandardMaterial3D
var _skylight_glow_mat: StandardMaterial3D
var _reflection_shader: Shader
var _reflection_materials: Dictionary = {}

var _window_pane_mesh: BoxMesh
var _window_frame_mesh: BoxMesh
var _lintel_mesh: BoxMesh
var _skirt_mesh_h: PlaneMesh
var _skirt_mesh_v: PlaneMesh

var _parcel_palette_map: Dictionary = {}
var _roof_kind_map: Dictionary = {}

var _buildings_root: Node3D
var _details_root: Node3D
var _windows_root: Node3D
var _reflections_root: Node3D
var _trees_root: Node3D
var _is_day_mode: bool = false


func _ready() -> void:
	rebuild_town()


## Switches town facades, windows, skylights, waterline skirts, and reflections between day and night.
func set_day_mode(is_day: bool) -> void:
	_is_day_mode = is_day
	_apply_time_of_day_materials()


## Clears any previously generated geometry and deterministically rebuilds the active district.
func rebuild_town() -> void:
	_clear_children()
	_rng.seed = town_seed + TownMap.get_active_district().seed_offset
	_parcel_palette_map.clear()
	_roof_kind_map.clear()

	_buildings_root = Node3D.new()
	_buildings_root.name = "Buildings"
	add_child(_buildings_root)

	_details_root = Node3D.new()
	_details_root.name = "RoofDetails"
	add_child(_details_root)

	_windows_root = Node3D.new()
	_windows_root.name = "FacadeWindows"
	add_child(_windows_root)

	_reflections_root = Node3D.new()
	_reflections_root.name = "WindowReflections"
	add_child(_reflections_root)

	_trees_root = Node3D.new()
	_trees_root.name = "Trees"
	add_child(_trees_root)

	_load_resources()
	_create_shared_materials_and_meshes()
	_configure_water_shader()
	_assign_rowhouse_parcels()
	_build_all_buildings()
	_place_corner_trees()
	_apply_time_of_day_materials()


func _apply_time_of_day_materials() -> void:
	if _reflections_root != null:
		_reflections_root.visible = not _is_day_mode

	if _is_day_mode:
		if _wall_material != null:
			_wall_material.albedo_color = Color(0.93, 0.90, 0.87, 1.0)
		if _skirt_material != null:
			_skirt_material.albedo_color = Color(0.05, 0.14, 0.22, 0.22)
		_set_window_day_glass(_win_mat_amber, Color(0.32, 0.45, 0.58, 1.0))
		_set_window_day_glass(_win_mat_pale, Color(0.36, 0.49, 0.62, 1.0))
		_set_window_day_glass(_win_mat_blue, Color(0.28, 0.42, 0.56, 1.0))
		if _skylight_glow_mat != null:
			_skylight_glow_mat.emission_enabled = false
			_skylight_glow_mat.albedo_color = Color(0.28, 0.42, 0.56, 1.0)
			_skylight_glow_mat.roughness = 0.46
			_skylight_glow_mat.metallic = 0.12
	else:
		if _wall_material != null:
			_wall_material.albedo_color = Color(0.86, 0.84, 0.85, 1.0)
		if _skirt_material != null:
			_skirt_material.albedo_color = Color(0.020, 0.036, 0.068, 0.30)
		_set_window_night_glow(_win_mat_amber, COLOR_WIN_AMBER, 1.85)
		_set_window_night_glow(_win_mat_pale, COLOR_WIN_PALE, 1.62)
		_set_window_night_glow(_win_mat_blue, COLOR_WIN_BLUE, 1.50)
		if _skylight_glow_mat != null:
			_skylight_glow_mat.albedo_color = Color(1.0, 0.76, 0.32, 1.0)
			_skylight_glow_mat.emission_enabled = true
			_skylight_glow_mat.emission = Color(1.0, 0.72, 0.26, 1.0)
			_skylight_glow_mat.emission_energy_multiplier = 2.05
			_skylight_glow_mat.roughness = 0.18
			_skylight_glow_mat.metallic = 0.0


func _set_window_day_glass(mat: StandardMaterial3D, glass_color: Color) -> void:
	if mat == null:
		return
	mat.emission_enabled = false
	mat.albedo_color = glass_color
	mat.roughness = 0.14
	mat.metallic = 0.35


func _set_window_night_glow(mat: StandardMaterial3D, glow_color: Color, energy: float) -> void:
	if mat == null:
		return
	mat.albedo_color = glow_color
	mat.emission_enabled = true
	mat.emission = glow_color
	mat.emission_energy_multiplier = energy
	mat.roughness = 0.18
	mat.metallic = 0.0


func _clear_children() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()


func _load_optional_scene(path: String) -> PackedScene:
	if ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is PackedScene:
			return res as PackedScene
	return null


func _load_optional_texture(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is Texture2D:
			return res as Texture2D
	return null


func _load_resources() -> void:
	_scene_roof_h = _load_optional_scene(MODEL_ROOF_H)
	_scene_roof_v = _load_optional_scene(MODEL_ROOF_V)
	_scene_roof_hip = _load_optional_scene(MODEL_ROOF_HIP)
	_scene_chimney = _load_optional_scene(MODEL_CHIMNEY)
	_scene_skylight = _load_optional_scene(MODEL_SKYLIGHT)
	_scene_tree = _load_optional_scene(MODEL_TREE)

	_tex_shingles_albedo = _load_optional_texture(TEX_SHINGLES_ALBEDO)
	_tex_shingles_normal = _load_optional_texture(TEX_SHINGLES_NORMAL)
	_tex_stucco_albedo = _load_optional_texture(TEX_STUCCO_ALBEDO)
	_tex_water_noise = _load_optional_texture(TEX_WATER_NOISE)

	if ResourceLoader.exists(SHADER_REFLECTION):
		var res: Resource = load(SHADER_REFLECTION)
		if res is Shader:
			_reflection_shader = res as Shader


func _create_shared_materials_and_meshes() -> void:
	# Stucco wall material shared across all buildings.
	_wall_material = StandardMaterial3D.new()
	_wall_material.albedo_color = Color(0.86, 0.84, 0.85, 1.0)
	if _tex_stucco_albedo != null:
		_wall_material.albedo_texture = _tex_stucco_albedo
	_wall_material.roughness = 0.92
	_wall_material.metallic = 0.0

	# Create varied roof shingle materials (5 palettes x 2 subtle shade variants = 10).
	_roof_materials.clear()
	for base_color: Color in ROOF_PALETTES:
		for shade_mult: float in [0.92, 1.08]:
			var mat: StandardMaterial3D = StandardMaterial3D.new()
			mat.albedo_color = Color(
				clampf(base_color.r * shade_mult, 0.0, 1.0),
				clampf(base_color.g * shade_mult, 0.0, 1.0),
				clampf(base_color.b * shade_mult, 0.0, 1.0),
				1.0
			)
			if _tex_shingles_albedo != null:
				mat.albedo_texture = _tex_shingles_albedo
			if _tex_shingles_normal != null:
				mat.normal_enabled = true
				mat.normal_texture = _tex_shingles_normal
				mat.normal_scale = 0.9
			mat.roughness = 0.88
			mat.metallic = 0.02
			mat.metallic_specular = 0.30
			_roof_materials.append(mat)

	# Window glass materials (rich amber/pale/blue hues against darker nocturnal town).
	_win_mat_amber = _make_window_material(COLOR_WIN_AMBER, 1.85)
	_win_mat_pale = _make_window_material(COLOR_WIN_PALE, 1.62)
	_win_mat_blue = _make_window_material(COLOR_WIN_BLUE, 1.50)
	_win_mat_dark = StandardMaterial3D.new()
	_win_mat_dark.albedo_color = COLOR_WIN_DARK
	_win_mat_dark.roughness = 0.22
	_win_mat_dark.metallic = 0.2

	_frame_material = StandardMaterial3D.new()
	_frame_material.albedo_color = Color(0.08, 0.09, 0.12, 1.0)
	_frame_material.roughness = 0.88

	_skirt_material = StandardMaterial3D.new()
	_skirt_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_skirt_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_skirt_material.albedo_color = Color(0.020, 0.036, 0.068, 0.30)
	_skirt_material.cull_mode = BaseMaterial3D.CULL_DISABLED

	_skylight_glow_mat = StandardMaterial3D.new()
	_skylight_glow_mat.albedo_color = Color(1.0, 0.76, 0.32, 1.0)
	_skylight_glow_mat.emission_enabled = true
	_skylight_glow_mat.emission = Color(1.0, 0.72, 0.26, 1.0)
	_skylight_glow_mat.emission_energy_multiplier = 2.05
	_skylight_glow_mat.roughness = 0.18

	# Shared reflection materials keyed by window tint.
	_reflection_materials.clear()
	_reflection_materials["amber"] = _make_reflection_material(COLOR_WIN_AMBER, 0.62)
	_reflection_materials["pale"] = _make_reflection_material(COLOR_WIN_PALE, 0.56)
	_reflection_materials["blue"] = _make_reflection_material(COLOR_WIN_BLUE, 0.54)

	# Shared small meshes for facade windows and waterline AO skirts.
	_window_pane_mesh = BoxMesh.new()
	_window_pane_mesh.size = Vector3(0.22, 0.34, 0.03)

	_window_frame_mesh = BoxMesh.new()
	_window_frame_mesh.size = Vector3(0.28, 0.40, 0.025)

	_lintel_mesh = BoxMesh.new()
	_lintel_mesh.size = Vector3(TownMap.TILE_SIZE - 0.04, 0.09, 0.06)

	_skirt_mesh_h = PlaneMesh.new()
	_skirt_mesh_h.size = Vector2(TownMap.TILE_SIZE, 0.34)

	_skirt_mesh_v = PlaneMesh.new()
	_skirt_mesh_v.size = Vector2(0.34, TownMap.TILE_SIZE)


func _make_window_material(col: Color, emission_energy: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = col
	mat.emission_enabled = true
	mat.emission = col
	mat.emission_energy_multiplier = emission_energy
	mat.roughness = 0.18
	return mat


func _make_reflection_material(col: Color, intensity: float) -> Material:
	if _reflection_shader != null:
		var sm: ShaderMaterial = ShaderMaterial.new()
		sm.shader = _reflection_shader
		sm.set_shader_parameter("tint_color", col)
		sm.set_shader_parameter("intensity", intensity)
		sm.set_shader_parameter("ripple_speed", 2.35)
		sm.set_shader_parameter("ripple_strength", 0.065)
		return sm
	var fallback: StandardMaterial3D = StandardMaterial3D.new()
	fallback.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fallback.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fallback.albedo_color = Color(col.r, col.g, col.b, 0.32)
	return fallback


func _configure_water_shader() -> void:
	var water_node: Node = get_node_or_null(water_plane_path)
	if water_node == null or not (water_node is MeshInstance3D):
		return
	var water_mesh: MeshInstance3D = water_node as MeshInstance3D
	var mat: Material = water_mesh.get_surface_override_material(0)
	if mat == null or not (mat is ShaderMaterial):
		return
	var water_mat: ShaderMaterial = mat as ShaderMaterial
	if _tex_water_noise != null:
		water_mat.set_shader_parameter("noise_tex", _tex_water_noise)
		water_mat.set_shader_parameter("use_noise_tex", 0.55)

	var ao_tex: ImageTexture = _build_building_ao_texture()
	water_mat.set_shader_parameter("building_ao_tex", ao_tex)
	water_mat.set_shader_parameter("use_building_ao", 1.0)
	water_mat.set_shader_parameter(
		"map_world_size",
		Vector2(float(TownMap.GRID_WIDTH) * TownMap.TILE_SIZE, float(TownMap.GRID_HEIGHT) * TownMap.TILE_SIZE)
	)


func _build_building_ao_texture() -> ImageTexture:
	var scale_factor: int = 4
	var w: int = TownMap.GRID_WIDTH * scale_factor
	var h: int = TownMap.GRID_HEIGHT * scale_factor
	var field: PackedFloat32Array = PackedFloat32Array()
	field.resize(w * h)
	for py: int in range(h):
		var gy: int = int(floor(float(py) / float(scale_factor)))
		for px: int in range(w):
			var gx: int = int(floor(float(px) / float(scale_factor)))
			field[py * w + px] = 0.0 if TownMap.is_building(Vector2i(gx, gy)) else 1.0

	# Soft multi-pass blur so AO darkens smoothly into water channels.
	var temp: PackedFloat32Array = PackedFloat32Array()
	temp.resize(w * h)
	for _pass: int in range(4):
		for py: int in range(h):
			for px: int in range(w):
				var acc: float = 0.0
				var cnt: float = 0.0
				for dy: int in range(-1, 2):
					var ny: int = clampi(py + dy, 0, h - 1)
					for dx: int in range(-1, 2):
						var nx: int = clampi(px + dx, 0, w - 1)
						acc += field[ny * w + nx]
						cnt += 1.0
				temp[py * w + px] = acc / cnt
		field = temp.duplicate()

	var img: Image = Image.create_empty(w, h, false, Image.FORMAT_L8)
	for py: int in range(h):
		for px: int in range(w):
			var v: float = clampf(field[py * w + px], 0.0, 1.0)
			img.set_pixel(px, py, Color(v, v, v, 1.0))
	return ImageTexture.create_from_image(img)


func _count_run(cell: Vector2i, dir: Vector2i) -> int:
	var count: int = 1
	var cur: Vector2i = cell + dir
	while TownMap.is_building(cur):
		count += 1
		cur += dir
	cur = cell - dir
	while TownMap.is_building(cur):
		count += 1
		cur -= dir
	return count


func _assign_rowhouse_parcels() -> void:
	# Step 1: determine orientation kind ("h", "v", "hip") per building cell.
	for gy: int in range(TownMap.GRID_HEIGHT):
		for gx: int in range(TownMap.GRID_WIDTH):
			var cell: Vector2i = Vector2i(gx, gy)
			if not TownMap.is_building(cell):
				continue
			var h_len: int = _count_run(cell, Vector2i(1, 0))
			var v_len: int = _count_run(cell, Vector2i(0, 1))
			if h_len == 1 and v_len == 1:
				_roof_kind_map[cell] = "hip"
			elif h_len >= v_len:
				_roof_kind_map[cell] = "h"
			else:
				_roof_kind_map[cell] = "v"

	# Step 2: group collinear neighbors into 1-3 tile rowhouse parcels for rich palette variation.
	var last_palette: int = -1
	for gy: int in range(TownMap.GRID_HEIGHT):
		for gx: int in range(TownMap.GRID_WIDTH):
			var cell: Vector2i = Vector2i(gx, gy)
			if not TownMap.is_building(cell) or _parcel_palette_map.has(cell):
				continue
			var kind: String = str(_roof_kind_map[cell])
			var pal_idx: int = _rng.randi_range(0, ROOF_PALETTES.size() - 1)
			if pal_idx == last_palette:
				pal_idx = (pal_idx + _rng.randi_range(1, ROOF_PALETTES.size() - 1)) % ROOF_PALETTES.size()
			last_palette = pal_idx
			var shade_variant: int = _rng.randi_range(0, 1)
			var mat_idx: int = pal_idx * 2 + shade_variant

			var parcel_len: int = 1 if kind == "hip" else _rng.randi_range(1, 3)
			var step: Vector2i = Vector2i(1, 0) if kind == "h" else Vector2i(0, 1)
			var cursor: Vector2i = cell
			for _k: int in range(parcel_len):
				if not TownMap.is_building(cursor) or _parcel_palette_map.has(cursor):
					break
				if str(_roof_kind_map[cursor]) != kind:
					break
				_parcel_palette_map[cursor] = mat_idx
				cursor += step


func _build_all_buildings() -> void:
	for gy: int in range(TownMap.GRID_HEIGHT):
		for gx: int in range(TownMap.GRID_WIDTH):
			var cell: Vector2i = Vector2i(gx, gy)
			if not TownMap.is_building(cell):
				continue
			var kind: String = str(_roof_kind_map[cell])
			var mat_idx: int = int(_parcel_palette_map[cell])
			var roof_mat: StandardMaterial3D = _roof_materials[mat_idx]
			var world_pos: Vector3 = TownMap.grid_to_world(cell, 0.0)

			var bldg: Node3D = _instantiate_building_block(kind, roof_mat)
			bldg.position = world_pos
			bldg.name = "Bldg_%d_%d" % [gx, gy]
			_buildings_root.add_child(bldg)

			_scatter_roof_detail(cell, kind, world_pos)
			_add_waterline_ao_skirts(cell, world_pos)

			if TownMap.is_water(cell + Vector2i(0, 1)):
				_build_south_facade_windows(cell, world_pos)


func _instantiate_building_block(kind: String, roof_mat: StandardMaterial3D) -> Node3D:
	var packed: PackedScene = _scene_roof_hip
	if kind == "h":
		packed = _scene_roof_h
	elif kind == "v":
		packed = _scene_roof_v

	if packed != null:
		var inst: Node = packed.instantiate()
		if inst is Node3D:
			var node3d: Node3D = inst as Node3D
			_apply_building_materials(node3d, roof_mat)
			return node3d

	return _build_fallback_building(kind, roof_mat)


func _apply_building_materials(root: Node, roof_mat: StandardMaterial3D) -> void:
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.mesh != null:
			for s: int in range(mi.mesh.get_surface_count()):
				var surf_mat: Material = mi.mesh.surface_get_material(s)
				var mat_name: String = surf_mat.resource_name if surf_mat != null else ""
				if mat_name.findn("Roof") != -1:
					mi.set_surface_override_material(s, roof_mat)
				elif mat_name.findn("Wall") != -1:
					mi.set_surface_override_material(s, _wall_material)
	for child: Node in root.get_children():
		_apply_building_materials(child, roof_mat)


func _build_fallback_building(kind: String, roof_mat: StandardMaterial3D) -> Node3D:
	var root: Node3D = Node3D.new()

	var wall_mesh: BoxMesh = BoxMesh.new()
	wall_mesh.size = Vector3(TownMap.TILE_SIZE, WALL_HEIGHT, TownMap.TILE_SIZE)
	var wall_inst: MeshInstance3D = MeshInstance3D.new()
	wall_inst.mesh = wall_mesh
	wall_inst.material_override = _wall_material
	wall_inst.position = Vector3(0.0, WALL_HEIGHT * 0.5, 0.0)
	root.add_child(wall_inst)

	var prism: PrismMesh = PrismMesh.new()
	var roof_h: float = ROOF_PEAK_HEIGHT - WALL_HEIGHT
	prism.size = Vector3(TownMap.TILE_SIZE + 0.08, roof_h, TownMap.TILE_SIZE + 0.08)
	var roof_inst: MeshInstance3D = MeshInstance3D.new()
	roof_inst.mesh = prism
	roof_inst.material_override = roof_mat
	roof_inst.position = Vector3(0.0, WALL_HEIGHT + roof_h * 0.5, 0.0)
	if kind == "h":
		roof_inst.rotation.y = PI * 0.5
	root.add_child(roof_inst)

	return root


func _scatter_roof_detail(cell: Vector2i, kind: String, world_pos: Vector3) -> void:
	# Keep outer perimeter slightly sparser so focus stays on central rooftops.
	var is_edge: bool = (
		cell.x == 0 or cell.x == TownMap.GRID_WIDTH - 1
		or cell.y == 0 or cell.y == TownMap.GRID_HEIGHT - 1
	)
	var roll: float = _rng.randf()
	var skylight_chance: float = 0.08 if is_edge else 0.14
	var chimney_chance: float = 0.28 if is_edge else 0.37

	if roll < skylight_chance:
		_place_skylight(kind, world_pos)
	elif roll < skylight_chance + chimney_chance:
		_place_chimney(kind, world_pos)


func _place_chimney(kind: String, world_pos: Vector3) -> void:
	var side_sign: float = -1.0 if _rng.randf() < 0.5 else 1.0
	var lateral: float = _rng.randf_range(0.32, 0.54) * side_sign
	var along: float = _rng.randf_range(-0.46, 0.46)
	var roof_y: float = WALL_HEIGHT + (ROOF_PEAK_HEIGHT - WALL_HEIGHT) * (1.0 - absf(lateral) / ROOF_HALF_SPAN) - 0.14

	var node: Node3D
	if _scene_chimney != null:
		node = _scene_chimney.instantiate() as Node3D
	else:
		node = Node3D.new()
		var bm: BoxMesh = BoxMesh.new()
		bm.size = Vector3(0.28, 0.38, 0.28)
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = bm
		mi.material_override = _frame_material
		mi.position.y = 0.19
		node.add_child(mi)

	if kind == "h":
		node.position = world_pos + Vector3(along, roof_y, lateral)
	else:
		node.position = world_pos + Vector3(lateral, roof_y, along)
	node.rotation.y = float(_rng.randi_range(0, 3)) * (PI * 0.5)
	_details_root.add_child(node)


func _place_skylight(kind: String, world_pos: Vector3) -> void:
	var side_sign: float = 1.0 if _rng.randf() < 0.68 else -1.0
	var lateral: float = _rng.randf_range(0.36, 0.50) * side_sign
	var along: float = _rng.randf_range(-0.34, 0.34)
	var roof_y: float = WALL_HEIGHT + (ROOF_PEAK_HEIGHT - WALL_HEIGHT) * (1.0 - absf(lateral) / ROOF_HALF_SPAN) + 0.025

	var node: Node3D
	if _scene_skylight != null:
		node = _scene_skylight.instantiate() as Node3D
		_boost_skylight_emission(node)
	else:
		node = Node3D.new()
		var bm: BoxMesh = BoxMesh.new()
		bm.size = Vector3(0.34, 0.06, 0.30)
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = bm
		mi.material_override = _skylight_glow_mat
		node.add_child(mi)

	if kind == "h":
		node.position = world_pos + Vector3(along, roof_y, lateral)
		node.rotation.x = ROOF_SLOPE_RAD * side_sign
	elif kind == "v":
		node.position = world_pos + Vector3(lateral, roof_y, along)
		node.rotation.z = -ROOF_SLOPE_RAD * side_sign
	else:
		node.position = world_pos + Vector3(0.0, roof_y, lateral)
		node.rotation.x = ROOF_SLOPE_RAD * side_sign
	_details_root.add_child(node)


func _boost_skylight_emission(root: Node) -> void:
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.mesh != null:
			for s: int in range(mi.mesh.get_surface_count()):
				var sm: Material = mi.mesh.surface_get_material(s)
				var mname: String = sm.resource_name if sm != null else ""
				if mname.findn("Glass") != -1 or mname.findn("Glow") != -1 or mname.findn("Light") != -1:
					mi.set_surface_override_material(s, _skylight_glow_mat)
	for child: Node in root.get_children():
		_boost_skylight_emission(child)


func _add_waterline_ao_skirts(cell: Vector2i, world_pos: Vector3) -> void:
	var half: float = TownMap.TILE_SIZE * 0.5
	if TownMap.is_water(cell + Vector2i(0, 1)):
		var s: MeshInstance3D = MeshInstance3D.new()
		s.mesh = _skirt_mesh_h
		s.material_override = _skirt_material
		s.position = world_pos + Vector3(0.0, AO_SKIRT_Y, half + 0.16)
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_buildings_root.add_child(s)
	if TownMap.is_water(cell + Vector2i(0, -1)):
		var n: MeshInstance3D = MeshInstance3D.new()
		n.mesh = _skirt_mesh_h
		n.material_override = _skirt_material
		n.position = world_pos + Vector3(0.0, AO_SKIRT_Y, -half - 0.16)
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_buildings_root.add_child(n)
	if TownMap.is_water(cell + Vector2i(1, 0)):
		var e: MeshInstance3D = MeshInstance3D.new()
		e.mesh = _skirt_mesh_v
		e.material_override = _skirt_material
		e.position = world_pos + Vector3(half + 0.16, AO_SKIRT_Y, 0.0)
		e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_buildings_root.add_child(e)
	if TownMap.is_water(cell + Vector2i(-1, 0)):
		var w_skirt: MeshInstance3D = MeshInstance3D.new()
		w_skirt.mesh = _skirt_mesh_v
		w_skirt.material_override = _skirt_material
		w_skirt.position = world_pos + Vector3(-half - 0.16, AO_SKIRT_Y, 0.0)
		w_skirt.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_buildings_root.add_child(w_skirt)


func _build_south_facade_windows(cell: Vector2i, world_pos: Vector3) -> void:
	var south_z: float = world_pos.z + TownMap.TILE_SIZE * 0.5
	var window_y: float = 0.56

	# Subtle dark lintel cornice bar spanning the facade above the window strip.
	var lintel: MeshInstance3D = MeshInstance3D.new()
	lintel.mesh = _lintel_mesh
	lintel.material_override = _frame_material
	lintel.position = Vector3(world_pos.x, window_y + 0.28, south_z + 0.015)
	lintel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_windows_root.add_child(lintel)

	var win_count: int = 4 if _rng.randf() < 0.65 else 5
	var spacing: float = 1.66 / float(win_count)
	var start_x: float = world_pos.x - spacing * (float(win_count - 1) * 0.5)

	for i: int in range(win_count):
		var wx: float = start_x + float(i) * spacing

		var frame: MeshInstance3D = MeshInstance3D.new()
		frame.mesh = _window_frame_mesh
		frame.material_override = _frame_material
		frame.position = Vector3(wx, window_y, south_z + 0.010)
		frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_windows_root.add_child(frame)

		var roll: float = _rng.randf()
		var pane_mat: StandardMaterial3D = _win_mat_dark
		var refl_key: String = ""
		if roll < 0.30:
			pane_mat = _win_mat_amber
			refl_key = "amber"
		elif roll < 0.46:
			pane_mat = _win_mat_pale
			refl_key = "pale"
		elif roll < 0.54:
			pane_mat = _win_mat_blue
			refl_key = "blue"

		var pane: MeshInstance3D = MeshInstance3D.new()
		pane.mesh = _window_pane_mesh
		pane.material_override = pane_mat
		pane.position = Vector3(wx, window_y, south_z + 0.022)
		pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_windows_root.add_child(pane)

		if refl_key != "":
			_spawn_window_reflection(cell, wx, south_z, refl_key)


func _spawn_window_reflection(_cell: Vector2i, wx: float, south_z: float, refl_key: String) -> void:
	var refl_len: float = _rng.randf_range(1.12, 1.48)
	var refl_w: float = _rng.randf_range(0.28, 0.36)

	var quad: PlaneMesh = PlaneMesh.new()
	quad.size = Vector2(refl_w, refl_len)

	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = _reflection_materials[refl_key] as Material
	mi.position = Vector3(wx, REFLECTION_Y, south_z + 0.04 + refl_len * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_reflections_root.add_child(mi)


func _place_corner_trees() -> void:
	var active_district: TownMap.DistrictDef = TownMap.get_active_district()
	var reserved_cells: Array[Vector2i] = [active_district.player_start]
	for spawn_cell: Vector2i in active_district.hunter_spawns:
		reserved_cells.append(spawn_cell)

	# Candidate sheltered water pockets adjacent to at least two perpendicular building walls.
	# We tuck trees softly toward the building corner so navigable canal centerlines stay open.
	var candidates: Array[Dictionary] = []
	for gy: int in range(1, TownMap.GRID_HEIGHT - 1):
		for gx: int in range(1, TownMap.GRID_WIDTH - 1):
			var cell: Vector2i = Vector2i(gx, gy)
			if not TownMap.is_water(cell):
				continue
			if reserved_cells.has(cell):
				continue
			var n: bool = TownMap.is_building(cell + Vector2i(0, -1))
			var s: bool = TownMap.is_building(cell + Vector2i(0, 1))
			var e: bool = TownMap.is_building(cell + Vector2i(1, 0))
			var w: bool = TownMap.is_building(cell + Vector2i(-1, 0))
			var corner_offset: Vector2 = Vector2.ZERO
			var score: int = 0
			if n and w:
				corner_offset = Vector2(-0.56, -0.54)
				score += 2
			elif n and e:
				corner_offset = Vector2(0.56, -0.54)
				score += 2
			elif s and w:
				corner_offset = Vector2(-0.56, 0.54)
				score += 1
			elif s and e:
				corner_offset = Vector2(0.56, 0.54)
				score += 1
			if score == 0:
				continue
			# Prefer dead-end alcoves and spots away from the immediate start spawns.
			var walls: int = int(n) + int(s) + int(e) + int(w)
			if walls >= 3:
				score += 2
			candidates.append({
				"cell": cell,
				"offset": corner_offset,
				"score": score,
			})

	# Deterministic shuffle then sort by score descending, maintaining healthy spacing.
	for i: int in range(candidates.size() - 1, 0, -1):
		var j: int = _rng.randi_range(0, i)
		var tmp: Dictionary = candidates[i]
		candidates[i] = candidates[j]
		candidates[j] = tmp

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["score"]) > int(b["score"])
	)

	var placed_cells: Array[Vector2i] = []
	for cand: Dictionary in candidates:
		if placed_cells.size() >= MAX_TREE_CLUSTERS:
			break
		var cell: Vector2i = cand["cell"] as Vector2i
		var too_close: bool = false
		for prev: Vector2i in placed_cells:
			if absf(float(cell.x - prev.x)) + absf(float(cell.y - prev.y)) < 4.5:
				too_close = true
				break
		if too_close:
			continue
		placed_cells.append(cell)

		var off: Vector2 = cand["offset"] as Vector2
		var pos: Vector3 = TownMap.grid_to_world(cell, 0.0) + Vector3(off.x, 0.0, off.y)
		var tree_node: Node3D = _instantiate_tree()
		tree_node.position = pos
		tree_node.rotation.y = _rng.randf_range(0.0, TAU)
		var sc: float = _rng.randf_range(0.76, 0.96)
		tree_node.scale = Vector3(sc, sc * 0.92, sc)
		tree_node.name = "Tree_%d_%d" % [cell.x, cell.y]
		_trees_root.add_child(tree_node)


func _instantiate_tree() -> Node3D:
	if _scene_tree != null:
		var inst: Node = _scene_tree.instantiate()
		if inst is Node3D:
			return inst as Node3D

	var root: Node3D = Node3D.new()
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.24, 0.36, 0.22, 1.0)
	mat.roughness = 0.92
	var sph: SphereMesh = SphereMesh.new()
	sph.radius = 0.45
	sph.height = 0.85
	for off: Vector3 in [Vector3(0, 0.55, 0), Vector3(0.32, 0.45, 0.18), Vector3(-0.28, 0.48, -0.22)]:
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = sph
		mi.material_override = mat
		mi.position = off
		root.add_child(mi)
	return root
