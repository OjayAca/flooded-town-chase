class_name ObjectiveManager
extends Node3D
## Manages Rescue Beacon spawning, combo scoring, procedural glowing buoy and
## extraction dock visuals, and stage extraction completion checks.

## Emitted when the player picks up a Rescue Beacon.
signal beacon_collected(score_delta: int, combo: int, collected: int, quota: int, world_pos: Vector3)
## Emitted when all quota beacons are collected and the Extraction Dock opens.
signal extraction_opened(dock_cell: Vector2i)
## Emitted once when the player reaches the open Extraction Dock.
signal extraction_reached()
## Emitted whenever the combo multiplier or remaining combo timer ratio changes.
signal combo_changed(combo: int, time_ratio: float)

const MAX_SIMULTANEOUS_BEACONS: int = 2
const PICKUP_RADIUS_M: float = 1.05
const MAX_COMBO: int = 5
const BEACON_MIN_DIST_PRIMARY: int = 5
const BEACON_MIN_DIST_FALLBACK: int = 3
const EXTRACTION_MIN_DIST: int = 7
const INVALID_CELL: Vector2i = Vector2i(-1, -1)
const RING_SURFACE_Y: float = 0.032

const COLOR_BEACON_AMBER: Color = Color("#ffbe55")
const COLOR_BEACON_CYAN: Color = Color("#45eeff")
const COLOR_BEACON_LIGHT: Color = Color("#6cecff")
const COLOR_EXTRACTION: Color = Color("#2ef2a4")
const COLOR_EXTRACTION_DARK: Color = Color("#125a48")
const COLOR_COLLAR_DARK: Color = Color("#1b2636")


## Holds runtime references for one active Rescue Beacon instance.
class BeaconInstance:
	var cell: Vector2i = Vector2i(-1, -1)
	var root: Node3D = null
	var bob_pivot: Node3D = null
	var ring_mesh: MeshInstance3D = null
	var ring_mat: ShaderMaterial = null
	var light: OmniLight3D = null
	var phase: float = 0.0


var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _beacons: Array[BeaconInstance] = []
var _stage: int = 1
var _quota: int = 4
var _collected: int = 0
var _combo: int = 0
var _combo_window_sec: float = 10.0
var _combo_timer: float = 0.0
var _anim_time: float = 0.0

var _extraction_open: bool = false
var _extraction_claimed: bool = false
var _extraction_cell: Vector2i = INVALID_CELL
var _extraction_root: Node3D = null
var _extraction_halo: MeshInstance3D = null
var _extraction_ring: MeshInstance3D = null
var _extraction_ring_mat: ShaderMaterial = null
var _extraction_light: OmniLight3D = null

var _ring_shader: Shader = null
var _column_shader: Shader = null
var _ring_torus: TorusMesh = null
var _column_mesh_beacon: CylinderMesh = null
var _column_mesh_dock: CylinderMesh = null
var _buoy_collar_mesh: CylinderMesh = null
var _buoy_amber_mesh: CylinderMesh = null
var _buoy_dome_mesh: SphereMesh = null
var _buoy_cap_mesh: CylinderMesh = null
var _dock_base_mesh: CylinderMesh = null
var _dock_halo_mesh: TorusMesh = null
var _dock_bollard_mesh: CylinderMesh = null
var _dock_bollard_cap_mesh: SphereMesh = null

var _mat_collar: StandardMaterial3D = null
var _mat_amber_glow: StandardMaterial3D = null
var _mat_cyan_glow: StandardMaterial3D = null
var _mat_dock_base: StandardMaterial3D = null
var _mat_extraction_glow: StandardMaterial3D = null
var _mat_beacon_column: ShaderMaterial = null
var _mat_dock_column: ShaderMaterial = null


func _ready() -> void:
	_rng.randomize()
	_ensure_shared_resources()


## Starts a new stage, resetting objectives and spawning initial Rescue Beacons.
func start_stage(
	stage: int,
	quota: int,
	combo_window_sec: float,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i]
) -> void:
	_ensure_shared_resources()
	reset_all()
	_stage = maxi(1, stage)
	_quota = maxi(1, quota)
	_combo_window_sec = maxf(1.0, combo_window_sec)
	_collected = 0
	_combo = 0
	_combo_timer = 0.0
	_extraction_open = false
	_extraction_claimed = false
	_extraction_cell = INVALID_CELL

	var target_count: int = mini(MAX_SIMULTANEOUS_BEACONS, _quota)
	for _i: int in range(target_count):
		_spawn_beacon(player_cell, hunter_cells)

	combo_changed.emit(0, 0.0)


## Clears all active beacons, removes any extraction dock, and resets stage counters.
func reset_all() -> void:
	var had_combo: bool = _combo > 0 or _combo_timer > 0.0
	_clear_beacons()
	_clear_extraction_dock()
	_stage = 1
	_quota = 4
	_collected = 0
	_combo = 0
	_combo_timer = 0.0
	_combo_window_sec = 10.0
	_anim_time = 0.0
	_extraction_open = false
	_extraction_claimed = false
	_extraction_cell = INVALID_CELL
	if had_combo:
		combo_changed.emit(0, 0.0)


## Advances beacon/dock animations, combo decay, pickups, spawning, and extraction detection.
func update_objectives(
	delta: float,
	player_pos: Vector3,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	frozen: bool
) -> void:
	_ensure_shared_resources()
	_anim_time += delta
	_animate_visuals()

	if frozen:
		return

	if _combo_timer > 0.0:
		_combo_timer = maxf(0.0, _combo_timer - delta)
		if _combo_timer <= 0.0:
			_combo = 0
		combo_changed.emit(_combo, get_combo_time_ratio())

	var pickup_radius_sq: float = PICKUP_RADIUS_M * PICKUP_RADIUS_M
	var idx: int = _beacons.size() - 1
	while idx >= 0:
		var beacon: BeaconInstance = _beacons[idx]
		if beacon.root != null:
			var bpos: Vector3 = beacon.root.global_position
			var dx: float = player_pos.x - bpos.x
			var dz: float = player_pos.z - bpos.z
			if (dx * dx + dz * dz) < pickup_radius_sq:
				_handle_beacon_pickup(idx, bpos, player_cell, hunter_cells)
				if _collected >= _quota:
					break
		idx -= 1

	if _collected < _quota:
		var desired_beacons: int = mini(MAX_SIMULTANEOUS_BEACONS, _quota - _collected)
		while _beacons.size() < desired_beacons:
			var spawned: bool = _spawn_beacon(player_cell, hunter_cells)
			if not spawned:
				break
	elif _extraction_open and not _extraction_claimed and _extraction_root != null:
		var dpos: Vector3 = _extraction_root.global_position
		var edx: float = player_pos.x - dpos.x
		var edz: float = player_pos.z - dpos.z
		if (edx * edx + edz * edz) < pickup_radius_sq:
			_extraction_claimed = true
			extraction_reached.emit()


## Returns the grid cells of all currently active Rescue Beacons and any open Extraction Dock.
func get_active_objective_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for beacon: BeaconInstance in _beacons:
		cells.append(beacon.cell)
	if _extraction_open and _extraction_cell != INVALID_CELL:
		cells.append(_extraction_cell)
	return cells


## Returns how many Rescue Beacons have been collected in the current stage.
func get_collected_count() -> int:
	return _collected


## Returns the Rescue Beacon quota required to unlock extraction in the current stage.
func get_quota() -> int:
	return _quota


## Returns the current active combo multiplier (0 when inactive, 1..5 when active).
func get_combo() -> int:
	return _combo


## Returns the remaining combo timer as a normalized fraction in [0.0, 1.0].
func get_combo_time_ratio() -> float:
	if _combo <= 0 or _combo_window_sec <= 0.0:
		return 0.0
	return clampf(_combo_timer / _combo_window_sec, 0.0, 1.0)


## Returns true when the Extraction Dock is active and awaiting the player.
func is_extraction_open() -> bool:
	return _extraction_open


## Returns the grid cell of the open Extraction Dock, or Vector2i(-1, -1) if closed.
func get_extraction_cell() -> Vector2i:
	return _extraction_cell


func _handle_beacon_pickup(
	beacon_idx: int,
	world_pos: Vector3,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i]
) -> void:
	var beacon: BeaconInstance = _beacons[beacon_idx]
	_beacons.remove_at(beacon_idx)
	if beacon.root != null:
		remove_child(beacon.root)
		beacon.root.queue_free()

	_collected += 1
	if _combo_timer > 0.0:
		_combo = mini(MAX_COMBO, _combo + 1)
	else:
		_combo = 1
	_combo_timer = _combo_window_sec

	var score_delta: int = 100 * _stage * _combo
	beacon_collected.emit(score_delta, _combo, _collected, _quota, world_pos)
	combo_changed.emit(_combo, get_combo_time_ratio())

	if _collected >= _quota:
		_clear_beacons()
		_open_extraction_dock(player_cell, hunter_cells)


func _spawn_beacon(player_cell: Vector2i, hunter_cells: Array[Vector2i]) -> bool:
	var chosen: Vector2i = _pick_beacon_cell(player_cell, hunter_cells)
	if chosen == INVALID_CELL:
		return false

	var beacon: BeaconInstance = _build_beacon_node(chosen)
	_beacons.append(beacon)
	return true


func _pick_beacon_cell(player_cell: Vector2i, hunter_cells: Array[Vector2i]) -> Vector2i:
	var distances: Dictionary = TownMap.compute_bfs_distances(player_cell, true)
	if distances.is_empty():
		return INVALID_CELL

	var occupied: Dictionary = {}
	occupied[player_cell] = true
	for hc: Vector2i in hunter_cells:
		occupied[hc] = true
	for beacon: BeaconInstance in _beacons:
		occupied[beacon.cell] = true
	if _extraction_open and _extraction_cell != INVALID_CELL:
		occupied[_extraction_cell] = true

	var tier_primary: Array[Vector2i] = []
	var tier_fallback: Array[Vector2i] = []
	var tier_emergency: Array[Vector2i] = []

	for key: Variant in distances.keys():
		var cell: Vector2i = key as Vector2i
		if occupied.has(cell) or not TownMap.is_water(cell, true):
			continue
		var dist: int = int(distances[cell])
		if dist >= BEACON_MIN_DIST_PRIMARY:
			tier_primary.append(cell)
		elif dist >= BEACON_MIN_DIST_FALLBACK:
			tier_fallback.append(cell)
		elif dist >= 1:
			tier_emergency.append(cell)

	var pool: Array[Vector2i] = tier_primary
	if pool.is_empty():
		pool = tier_fallback
	if pool.is_empty():
		pool = tier_emergency
	if pool.is_empty():
		return INVALID_CELL

	var weights: Array[float] = []
	var total_weight: float = 0.0
	for cell: Vector2i in pool:
		var wall_count: int = _count_adjacent_walls(cell)
		var weight: float = 0.92
		if wall_count >= 3:
			weight = 2.35
		elif wall_count == 2:
			weight = 1.65
		elif wall_count == 1:
			weight = 1.05

		var min_hunter_manhattan: int = 99
		for hc: Vector2i in hunter_cells:
			var md: int = absi(cell.x - hc.x) + absi(cell.y - hc.y)
			if md < min_hunter_manhattan:
				min_hunter_manhattan = md
		if min_hunter_manhattan < 3:
			weight *= 0.45

		weights.append(weight)
		total_weight += weight

	var roll: float = _rng.randf_range(0.0, maxf(total_weight, 0.001))
	var accum: float = 0.0
	for i: int in range(pool.size()):
		accum += weights[i]
		if roll <= accum:
			return pool[i]
	return pool[pool.size() - 1]


func _open_extraction_dock(player_cell: Vector2i, hunter_cells: Array[Vector2i]) -> void:
	var chosen: Vector2i = _pick_extraction_cell(player_cell, hunter_cells)
	if chosen == INVALID_CELL:
		chosen = player_cell
	_extraction_cell = chosen
	_extraction_open = true
	_extraction_claimed = false
	_build_extraction_node(chosen)
	extraction_opened.emit(chosen)


func _pick_extraction_cell(player_cell: Vector2i, hunter_cells: Array[Vector2i]) -> Vector2i:
	var distances: Dictionary = TownMap.compute_bfs_distances(player_cell, true)
	if distances.is_empty():
		return INVALID_CELL

	var hunter_set: Dictionary = {}
	for hc: Vector2i in hunter_cells:
		hunter_set[hc] = true

	var preferred: Array[Vector2i] = []
	var best_cell: Vector2i = INVALID_CELL
	var best_dist: int = -1

	for key: Variant in distances.keys():
		var cell: Vector2i = key as Vector2i
		if cell == player_cell or not TownMap.is_water(cell, true):
			continue
		var dist: int = int(distances[cell])
		if dist > best_dist and not hunter_set.has(cell):
			best_dist = dist
			best_cell = cell
		if dist >= EXTRACTION_MIN_DIST and not hunter_set.has(cell):
			preferred.append(cell)

	if not preferred.is_empty():
		# Mildly prefer cells further from the player so extraction feels like a dash.
		var weights: Array[float] = []
		var total_w: float = 0.0
		for cell: Vector2i in preferred:
			var dist: int = int(distances[cell])
			var w: float = 1.0 + float(maxi(0, dist - EXTRACTION_MIN_DIST)) * 0.22
			weights.append(w)
			total_w += w
		var roll: float = _rng.randf_range(0.0, maxf(total_w, 0.001))
		var accum: float = 0.0
		for i: int in range(preferred.size()):
			accum += weights[i]
			if roll <= accum:
				return preferred[i]
		return preferred[preferred.size() - 1]

	return best_cell


func _count_adjacent_walls(cell: Vector2i) -> int:
	var count: int = 0
	for dir: Vector2i in TownMap.BFS_DIRECTIONS:
		if TownMap.is_building(cell + dir):
			count += 1
	return count


func _build_beacon_node(cell: Vector2i) -> BeaconInstance:
	var beacon: BeaconInstance = BeaconInstance.new()
	beacon.cell = cell
	beacon.phase = _rng.randf_range(0.0, TAU)

	var root: Node3D = Node3D.new()
	root.name = "RescueBeacon_%d_%d" % [cell.x, cell.y]
	root.position = TownMap.grid_to_world(cell, 0.0)
	add_child(root)
	beacon.root = root

	var bob_pivot: Node3D = Node3D.new()
	bob_pivot.name = "BuoyPivot"
	root.add_child(bob_pivot)
	beacon.bob_pivot = bob_pivot

	var collar: MeshInstance3D = MeshInstance3D.new()
	collar.mesh = _buoy_collar_mesh
	collar.material_override = _mat_collar
	collar.position = Vector3(0.0, 0.11, 0.0)
	collar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bob_pivot.add_child(collar)

	var amber_band: MeshInstance3D = MeshInstance3D.new()
	amber_band.mesh = _buoy_amber_mesh
	amber_band.material_override = _mat_amber_glow
	amber_band.position = Vector3(0.0, 0.25, 0.0)
	amber_band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bob_pivot.add_child(amber_band)

	var dome: MeshInstance3D = MeshInstance3D.new()
	dome.mesh = _buoy_dome_mesh
	dome.material_override = _mat_cyan_glow
	dome.position = Vector3(0.0, 0.43, 0.0)
	dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bob_pivot.add_child(dome)

	var cap: MeshInstance3D = MeshInstance3D.new()
	cap.mesh = _buoy_cap_mesh
	cap.material_override = _mat_collar
	cap.position = Vector3(0.0, 0.56, 0.0)
	cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bob_pivot.add_child(cap)

	var column: MeshInstance3D = MeshInstance3D.new()
	column.name = "LightColumn"
	column.mesh = _column_mesh_beacon
	column.material_override = _mat_beacon_column
	column.position = Vector3(0.0, 1.82, 0.0)
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(column)

	var ring_mat: ShaderMaterial = ShaderMaterial.new()
	ring_mat.shader = _ring_shader
	ring_mat.set_shader_parameter("ring_color", Color(0.32, 0.90, 1.0, 1.0))
	ring_mat.set_shader_parameter("alpha_val", 0.55)
	beacon.ring_mat = ring_mat

	var ring: MeshInstance3D = MeshInstance3D.new()
	ring.name = "PulseRing"
	ring.mesh = _ring_torus
	ring.material_override = ring_mat
	ring.position = Vector3(0.0, RING_SURFACE_Y, 0.0)
	ring.scale = Vector3(0.45, 0.04, 0.45)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	beacon.ring_mesh = ring

	var light: OmniLight3D = OmniLight3D.new()
	light.name = "BeaconLight"
	light.position = Vector3(0.0, 0.72, 0.0)
	light.light_color = COLOR_BEACON_LIGHT
	light.light_energy = 2.65
	light.omni_range = 5.6
	light.omni_attenuation = 1.25
	light.shadow_enabled = false
	root.add_child(light)
	beacon.light = light

	return beacon


func _build_extraction_node(cell: Vector2i) -> void:
	_clear_extraction_dock()

	var root: Node3D = Node3D.new()
	root.name = "ExtractionDock_%d_%d" % [cell.x, cell.y]
	root.position = TownMap.grid_to_world(cell, 0.0)
	add_child(root)
	_extraction_root = root

	var base: MeshInstance3D = MeshInstance3D.new()
	base.mesh = _dock_base_mesh
	base.material_override = _mat_dock_base
	base.position = Vector3(0.0, 0.06, 0.0)
	base.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(base)

	var halo: MeshInstance3D = MeshInstance3D.new()
	halo.name = "RotatingOctaHalo"
	halo.mesh = _dock_halo_mesh
	halo.material_override = _mat_extraction_glow
	halo.position = Vector3(0.0, 0.24, 0.0)
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(halo)
	_extraction_halo = halo

	for i: int in range(4):
		var angle: float = (float(i) / 4.0) * TAU + PI * 0.25
		var bx: float = cos(angle) * 0.68
		var bz: float = sin(angle) * 0.68
		var bollard: MeshInstance3D = MeshInstance3D.new()
		bollard.mesh = _dock_bollard_mesh
		bollard.material_override = _mat_collar
		bollard.position = Vector3(bx, 0.20, bz)
		bollard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(bollard)

		var bollard_cap: MeshInstance3D = MeshInstance3D.new()
		bollard_cap.mesh = _dock_bollard_cap_mesh
		bollard_cap.material_override = _mat_extraction_glow
		bollard_cap.position = Vector3(bx, 0.34, bz)
		bollard_cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(bollard_cap)

	var column: MeshInstance3D = MeshInstance3D.new()
	column.name = "ExtractionColumn"
	column.mesh = _column_mesh_dock
	column.material_override = _mat_dock_column
	column.position = Vector3(0.0, 2.55, 0.0)
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(column)

	_extraction_ring_mat = ShaderMaterial.new()
	_extraction_ring_mat.shader = _ring_shader
	_extraction_ring_mat.set_shader_parameter("ring_color", COLOR_EXTRACTION)
	_extraction_ring_mat.set_shader_parameter("alpha_val", 0.72)

	var ring: MeshInstance3D = MeshInstance3D.new()
	ring.name = "ExtractionPulseRing"
	ring.mesh = _ring_torus
	ring.material_override = _extraction_ring_mat
	ring.position = Vector3(0.0, RING_SURFACE_Y, 0.0)
	ring.scale = Vector3(0.75, 0.04, 0.75)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)
	_extraction_ring = ring

	var light: OmniLight3D = OmniLight3D.new()
	light.name = "ExtractionLight"
	light.position = Vector3(0.0, 0.90, 0.0)
	light.light_color = COLOR_EXTRACTION
	light.light_energy = 4.2
	light.omni_range = 8.4
	light.omni_attenuation = 1.15
	light.shadow_enabled = false
	root.add_child(light)
	_extraction_light = light


func _animate_visuals() -> void:
	for beacon: BeaconInstance in _beacons:
		var t: float = _anim_time + beacon.phase
		if beacon.bob_pivot != null:
			beacon.bob_pivot.position.y = sin(t * 2.8) * 0.065
			beacon.bob_pivot.rotation.y = t * 0.65
			beacon.bob_pivot.rotation.z = sin(t * 1.9) * 0.06
		if beacon.ring_mesh != null and beacon.ring_mat != null:
			var cycle: float = fposmod(t * 0.65, 1.0)
			var radius: float = lerpf(0.28, 0.98, cycle)
			var alpha: float = (1.0 - cycle) * (1.0 - cycle) * 0.72
			beacon.ring_mesh.scale = Vector3(radius, 0.04, radius)
			beacon.ring_mat.set_shader_parameter("alpha_val", alpha)
		if beacon.light != null:
			beacon.light.light_energy = 2.45 + 0.55 * sin(t * 3.6)

	if _extraction_open and _extraction_root != null:
		if _extraction_halo != null:
			_extraction_halo.rotation.y = _anim_time * 1.25
			_extraction_halo.position.y = 0.24 + sin(_anim_time * 2.7) * 0.045
		if _extraction_ring != null and _extraction_ring_mat != null:
			var e_cycle: float = fposmod(_anim_time * 0.58, 1.0)
			var e_radius: float = lerpf(0.56, 1.38, e_cycle)
			var e_alpha: float = (1.0 - e_cycle) * 0.85
			_extraction_ring.scale = Vector3(e_radius, 0.05, e_radius)
			_extraction_ring_mat.set_shader_parameter("alpha_val", e_alpha)
		if _extraction_light != null:
			_extraction_light.light_energy = 4.0 + 0.85 * sin(_anim_time * 3.4)


func _clear_beacons() -> void:
	for beacon: BeaconInstance in _beacons:
		if beacon.root != null:
			remove_child(beacon.root)
			beacon.root.queue_free()
	_beacons.clear()


func _clear_extraction_dock() -> void:
	if _extraction_root != null:
		remove_child(_extraction_root)
		_extraction_root.queue_free()
	_extraction_root = null
	_extraction_halo = null
	_extraction_ring = null
	_extraction_ring_mat = null
	_extraction_light = null


func _ensure_shared_resources() -> void:
	if _ring_shader != null:
		return

	_ring_shader = Shader.new()
	_ring_shader.code = """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float alpha_val : hint_range(0.0, 1.0) = 0.6;
uniform vec4 ring_color : source_color = vec4(0.32, 0.90, 1.0, 1.0);

void fragment() {
	ALBEDO = ring_color.rgb * alpha_val;
	ALPHA = alpha_val;
}
"""

	_column_shader = Shader.new()
	_column_shader.code = """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform vec4 beam_color : source_color = vec4(0.30, 0.92, 1.0, 1.0);
uniform float intensity : hint_range(0.0, 3.0) = 0.55;
uniform float pulse_speed = 2.6;

void fragment() {
	float h_fade = pow(clamp(UV.y, 0.0, 1.0), 1.65);
	float bottom_soft = smoothstep(0.0, 0.08, 1.0 - UV.y);
	float pulse = 0.80 + 0.20 * sin(TIME * pulse_speed);
	float alpha = h_fade * bottom_soft * intensity * pulse;
	ALBEDO = beam_color.rgb * alpha;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""

	_ring_torus = TorusMesh.new()
	_ring_torus.inner_radius = 0.84
	_ring_torus.outer_radius = 1.0
	_ring_torus.rings = 28
	_ring_torus.ring_segments = 6

	_column_mesh_beacon = CylinderMesh.new()
	_column_mesh_beacon.top_radius = 0.16
	_column_mesh_beacon.bottom_radius = 0.30
	_column_mesh_beacon.height = 3.6
	_column_mesh_beacon.radial_segments = 16
	_column_mesh_beacon.cap_top = false
	_column_mesh_beacon.cap_bottom = false

	_column_mesh_dock = CylinderMesh.new()
	_column_mesh_dock.top_radius = 0.38
	_column_mesh_dock.bottom_radius = 0.68
	_column_mesh_dock.height = 5.1
	_column_mesh_dock.radial_segments = 16
	_column_mesh_dock.cap_top = false
	_column_mesh_dock.cap_bottom = false

	_buoy_collar_mesh = CylinderMesh.new()
	_buoy_collar_mesh.top_radius = 0.24
	_buoy_collar_mesh.bottom_radius = 0.30
	_buoy_collar_mesh.height = 0.18
	_buoy_collar_mesh.radial_segments = 12

	_buoy_amber_mesh = CylinderMesh.new()
	_buoy_amber_mesh.top_radius = 0.20
	_buoy_amber_mesh.bottom_radius = 0.22
	_buoy_amber_mesh.height = 0.14
	_buoy_amber_mesh.radial_segments = 12

	_buoy_dome_mesh = SphereMesh.new()
	_buoy_dome_mesh.radius = 0.16
	_buoy_dome_mesh.height = 0.26
	_buoy_dome_mesh.radial_segments = 12
	_buoy_dome_mesh.rings = 8

	_buoy_cap_mesh = CylinderMesh.new()
	_buoy_cap_mesh.top_radius = 0.10
	_buoy_cap_mesh.bottom_radius = 0.15
	_buoy_cap_mesh.height = 0.08
	_buoy_cap_mesh.radial_segments = 8

	_dock_base_mesh = CylinderMesh.new()
	_dock_base_mesh.top_radius = 0.78
	_dock_base_mesh.bottom_radius = 0.84
	_dock_base_mesh.height = 0.12
	_dock_base_mesh.radial_segments = 8

	_dock_halo_mesh = TorusMesh.new()
	_dock_halo_mesh.inner_radius = 0.62
	_dock_halo_mesh.outer_radius = 0.74
	_dock_halo_mesh.rings = 8
	_dock_halo_mesh.ring_segments = 6

	_dock_bollard_mesh = CylinderMesh.new()
	_dock_bollard_mesh.top_radius = 0.07
	_dock_bollard_mesh.bottom_radius = 0.09
	_dock_bollard_mesh.height = 0.26
	_dock_bollard_mesh.radial_segments = 8

	_dock_bollard_cap_mesh = SphereMesh.new()
	_dock_bollard_cap_mesh.radius = 0.075
	_dock_bollard_cap_mesh.height = 0.12
	_dock_bollard_cap_mesh.radial_segments = 8
	_dock_bollard_cap_mesh.rings = 6

	_mat_collar = StandardMaterial3D.new()
	_mat_collar.albedo_color = COLOR_COLLAR_DARK
	_mat_collar.roughness = 0.55
	_mat_collar.metallic = 0.45

	_mat_amber_glow = StandardMaterial3D.new()
	_mat_amber_glow.albedo_color = COLOR_BEACON_AMBER
	_mat_amber_glow.emission_enabled = true
	_mat_amber_glow.emission = COLOR_BEACON_AMBER
	_mat_amber_glow.emission_energy_multiplier = 2.8
	_mat_amber_glow.roughness = 0.28

	_mat_cyan_glow = StandardMaterial3D.new()
	_mat_cyan_glow.albedo_color = COLOR_BEACON_CYAN
	_mat_cyan_glow.emission_enabled = true
	_mat_cyan_glow.emission = COLOR_BEACON_CYAN
	_mat_cyan_glow.emission_energy_multiplier = 3.4
	_mat_cyan_glow.roughness = 0.22

	_mat_dock_base = StandardMaterial3D.new()
	_mat_dock_base.albedo_color = COLOR_EXTRACTION_DARK
	_mat_dock_base.roughness = 0.62
	_mat_dock_base.metallic = 0.30

	_mat_extraction_glow = StandardMaterial3D.new()
	_mat_extraction_glow.albedo_color = COLOR_EXTRACTION
	_mat_extraction_glow.emission_enabled = true
	_mat_extraction_glow.emission = COLOR_EXTRACTION
	_mat_extraction_glow.emission_energy_multiplier = 3.6
	_mat_extraction_glow.roughness = 0.24

	_mat_beacon_column = ShaderMaterial.new()
	_mat_beacon_column.shader = _column_shader
	_mat_beacon_column.set_shader_parameter("beam_color", Color(0.32, 0.88, 1.0, 1.0))
	_mat_beacon_column.set_shader_parameter("intensity", 0.42)
	_mat_beacon_column.set_shader_parameter("pulse_speed", 2.8)

	_mat_dock_column = ShaderMaterial.new()
	_mat_dock_column.shader = _column_shader
	_mat_dock_column.set_shader_parameter("beam_color", COLOR_EXTRACTION)
	_mat_dock_column.set_shader_parameter("intensity", 0.62)
	_mat_dock_column.set_shader_parameter("pulse_speed", 2.2)
