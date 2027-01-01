class_name HunterBoat
extends Node3D
## Role-driven dark patrol hunter boat using hazard-aware BFS navigation,
## flare distraction, anti-clumping coordination, and distinct role lighting.

## Tactical pursuit archetype determining hunter visuals, speed, and goal selection.
enum HunterRole {
	CHASER = 0,
	INTERCEPTOR = 1,
	STALKER = 2,
}

const MODEL_PATH: String = "res://assets/models/hunter_boat.glb"
const COLOR_CHASER: Color = Color("#ff2a18")
const COLOR_INTERCEPTOR: Color = Color("#b838ff")
const COLOR_STALKER: Color = Color("#28e0ff")
const INTERCEPT_DIRECT_DIST: int = 3
const INTERCEPT_LEAD_STEPS: int = 4
const STALKER_LUNGE_DIST: int = 5
const FLARE_STUN_DURATION: float = 1.1
const ANTICLUMP_MAX_DETOUR: int = 2
const ROLE_MULT_CHASER: float = 1.00
const ROLE_MULT_INTERCEPTOR: float = 0.97
const ROLE_MULT_STALKER_PATROL: float = 0.92
const ROLE_MULT_STALKER_LUNGE: float = 1.14

@export var move_speed_tiles: float = 3.1
@export var turn_smoothing: float = 11.0
@export var crimson_color: Color = COLOR_CHASER
@export var crimson_energy: float = 5.5
@export var crimson_range: float = 9.5

var _hull_pivot: Node3D = null
var _crimson_light: OmniLight3D = null
var _headlight: SpotLight3D = null
var _wake_trail: WakeTrail = null
var _beacon_mesh: MeshInstance3D = null
var _beacon_material: StandardMaterial3D = null
var _fallback_eye_material: StandardMaterial3D = null

var _role: HunterRole = HunterRole.CHASER
var _spawn_cell: Vector2i = TownMap.HUNTER_START
var _effective_speed_tiles: float = -1.0

var _current_cell: Vector2i = TownMap.HUNTER_START
var _target_cell: Vector2i = TownMap.PLAYER_START
var _player_cell: Vector2i = TownMap.PLAYER_START
var _player_dir: Vector2i = Vector2i.UP
var _objective_cells: Array[Vector2i] = []
var _active_flares: Array[DecoyFlare] = []
var _occupied_hunter_cells: Array[Vector2i] = []
var _planned_path: Array[Vector2i] = []

var _move_from_cell: Vector2i = TownMap.HUNTER_START
var _move_to_cell: Vector2i = TownMap.HUNTER_START
var _step_progress: float = 0.0
var _is_moving: bool = false
var _frozen: bool = false
var _stun_timer: float = 0.0
var _is_lunging: bool = false

var _target_yaw: float = -PI * 0.5
var _bob_time: float = 0.0
var _is_day_mode: bool = false


func _ready() -> void:
	_build_visuals()
	_build_lights()
	_build_wake_trail()
	_apply_role_visuals()
	reset_to_start()


## Configures the hunter's pursuit role and spawn cell, updating visual role indicators.
func configure_role(role: HunterRole, spawn_cell: Vector2i) -> void:
	_role = role
	_spawn_cell = spawn_cell
	_apply_role_visuals()


## Returns the hunter's current tactical role enum value.
func get_role() -> HunterRole:
	return _role


## Returns the human-readable uppercase name of the hunter's role.
func get_role_name() -> String:
	match _role:
		HunterRole.INTERCEPTOR:
			return "INTERCEPTOR"
		HunterRole.STALKER:
			return "STALKER"
		_:
			return "CHASER"


## Returns the signature color associated with the hunter's role.
func get_role_color() -> Color:
	match _role:
		HunterRole.INTERCEPTOR:
			return COLOR_INTERCEPTOR
		HunterRole.STALKER:
			return COLOR_STALKER
		_:
			return COLOR_CHASER


## Sets the base speed in tiles/sec before applying role-specific multipliers.
func set_effective_speed(tiles_per_sec: float) -> void:
	_effective_speed_tiles = maxf(0.1, tiles_per_sec)


## Supplies per-tick tactical awareness data used for role targeting, flare lure, and anti-clumping.
func set_hunt_context(
	player_cell: Vector2i,
	player_dir: Vector2i,
	objective_cells: Array[Vector2i],
	active_flares: Array[DecoyFlare],
	occupied_hunter_cells: Array[Vector2i]
) -> void:
	_player_cell = player_cell
	_target_cell = player_cell
	_player_dir = player_dir
	_objective_cells = objective_cells
	_active_flares = active_flares
	_occupied_hunter_cells = occupied_hunter_cells


## Computes and returns the hunter's next navigation step using the current hunt context without mutating flare state.
func compute_next_step_for_test() -> Vector2i:
	var goal_cell: Vector2i = _compute_goal_cell()
	return _choose_next_step(goal_cell)


## Temporarily stuns the hunter in place (e.g., when inspecting a decoy flare).
func trigger_stun(duration: float) -> void:
	_stun_timer = maxf(_stun_timer, duration)


## Returns true while a STALKER hunter has LOS or close range and is lunging at the player.
func is_lunging() -> bool:
	return _is_lunging


## Returns the hunter's most recently computed shortest-path route for debug overlays.
func get_planned_path() -> Array[Vector2i]:
	return _planned_path


## Resets the hunter boat to its configured spawn cell and clears pursuit state and wake trails.
func reset_to_start() -> void:
	_current_cell = _spawn_cell
	_target_cell = TownMap.get_active_district().player_start
	_player_cell = _target_cell
	_player_dir = Vector2i.UP
	_objective_cells = []
	_active_flares = []
	_occupied_hunter_cells = []
	_planned_path = []
	_move_from_cell = _current_cell
	_move_to_cell = _current_cell
	_step_progress = 0.0
	_is_moving = false
	_frozen = false
	_stun_timer = 0.0
	_is_lunging = false
	_bob_time = 1.4

	global_position = TownMap.grid_to_world(_current_cell, 0.0)
	_target_yaw = _dir_to_yaw(Vector2i.RIGHT)
	rotation = Vector3(0.0, _target_yaw, 0.0)

	if _hull_pivot != null:
		_hull_pivot.position = Vector3.ZERO
		_hull_pivot.rotation = Vector3.ZERO
	if _wake_trail != null:
		_wake_trail.clear_trail()


## Returns the hunter boat's current grid cell.
func get_grid_cell() -> Vector2i:
	return TownMap.world_to_grid(global_position)


## Returns the horizontal world-space distance between the hunter boat and a target position.
func get_distance_to_world(pos: Vector3) -> float:
	var a: Vector2 = Vector2(global_position.x, global_position.z)
	var b: Vector2 = Vector2(pos.x, pos.z)
	return a.distance_to(b)


## Sets the player grid cell the hunter pursues using BFS shortest path.
func set_target_cell(cell: Vector2i) -> void:
	_target_cell = cell
	_player_cell = cell


## Freezes or unfreezes hunter pursuit while preserving ambient hull bobbing.
func set_frozen(frozen: bool) -> void:
	_frozen = frozen


## Clears the hunter boat's trailing wake ribbons and bow splash ripples.
func clear_wake_trail() -> void:
	if _wake_trail != null:
		_wake_trail.clear_trail()


## Switches hunter lighting between daylight balance and nocturnal shadows while keeping role gems bright.
func set_day_mode(is_day: bool) -> void:
	_is_day_mode = is_day
	if _crimson_light != null:
		_crimson_light.shadow_enabled = not _is_day_mode
	_update_role_lighting()


## Teleports the hunter to a world position facing a cardinal grid direction without leaving a wake streak.
func place_at_world(world_pos: Vector3, facing_dir: Vector2i) -> void:
	global_position = world_pos
	_current_cell = TownMap.world_to_grid(world_pos)
	_move_from_cell = _current_cell
	_move_to_cell = _current_cell
	_step_progress = 0.0
	_is_moving = false
	_planned_path = []
	_target_yaw = _dir_to_yaw(facing_dir)
	rotation = Vector3(0.0, _target_yaw, 0.0)
	clear_wake_trail()


func _physics_process(delta: float) -> void:
	_bob_time += delta

	if _stun_timer > 0.0:
		_stun_timer = maxf(0.0, _stun_timer - delta)

	if not _frozen and _stun_timer <= 0.0:
		_update_pursuit(delta)

	rotation.y = lerp_angle(rotation.y, _target_yaw, 1.0 - exp(-turn_smoothing * delta))

	if _hull_pivot != null:
		var pitch_boost: float = 0.052 if (_is_moving and _is_lunging) else (0.032 if _is_moving else 0.0)
		var target_pitch: float = sin(_bob_time * 2.2 + 0.5) * 0.018 + pitch_boost
		var target_roll: float = sin(_bob_time * 1.9 + 1.2) * 0.022
		_hull_pivot.position.y = sin(_bob_time * 2.7 + 0.9) * 0.015
		_hull_pivot.rotation.x = lerpf(_hull_pivot.rotation.x, target_pitch, 1.0 - exp(-8.0 * delta))
		_hull_pivot.rotation.z = lerpf(_hull_pivot.rotation.z, target_roll, 1.0 - exp(-8.0 * delta))

	_update_role_lighting()


func _update_role_lighting() -> void:
	var role_col: Color = get_role_color()
	var is_stunned: bool = _stun_timer > 0.0
	var lunge_mult: float = 1.48 if _is_lunging else 1.0
	var pulse_speed: float = 11.0 if _is_lunging else (2.5 if is_stunned else 4.5)
	var pulse_amp: float = 0.16 if _is_lunging else 0.06
	var stun_dim: float = 0.42 if is_stunned else 1.0
	var pulse: float = 1.0 + sin(_bob_time * pulse_speed) * pulse_amp

	var omni_day_scale: float = 0.30 if _is_day_mode else 1.0
	var headlight_day_scale: float = 0.25 if _is_day_mode else 1.0
	if _crimson_light != null:
		_crimson_light.light_color = role_col
		_crimson_light.light_energy = crimson_energy * lunge_mult * stun_dim * pulse * omni_day_scale
		_crimson_light.omni_range = crimson_range * (1.22 if _is_lunging else 1.0)
		_crimson_light.shadow_enabled = not _is_day_mode
	if _headlight != null:
		_headlight.light_color = role_col
		_headlight.light_energy = 6.0 * (1.65 if _is_lunging else 1.0) * stun_dim * pulse * headlight_day_scale
		_headlight.spot_range = 9.8 if _is_lunging else 7.6
	if _beacon_material != null:
		_beacon_material.albedo_color = role_col.lightened(0.28 if _is_lunging else 0.12)
		_beacon_material.emission = role_col
		_beacon_material.emission_energy_multiplier = (6.8 if _is_lunging else 4.0) * stun_dim * pulse
	if _beacon_mesh != null:
		_beacon_mesh.rotation.y += 0.035 if _is_lunging else 0.015
		var beacon_scale: float = 1.25 if _is_lunging else (0.85 if is_stunned else 1.0)
		_beacon_mesh.scale = Vector3.ONE * beacon_scale


func _update_pursuit(delta: float) -> void:
	if _check_flare_arrival():
		return

	var remaining_progress: float = _get_current_speed_tiles() * delta

	while remaining_progress > 0.0:
		if _stun_timer > 0.0:
			return
		if not _is_moving:
			var goal_cell: Vector2i = _compute_goal_cell()
			var next_step: Vector2i = _choose_next_step(goal_cell)
			if next_step == _current_cell or not TownMap.is_water(next_step, true):
				global_position = TownMap.grid_to_world(_current_cell, 0.0)
				_is_moving = false
				return
			_move_from_cell = _current_cell
			_move_to_cell = next_step
			_step_progress = 0.0
			_is_moving = true
			var step_dir: Vector2i = _move_to_cell - _move_from_cell
			_target_yaw = _dir_to_yaw(step_dir)

		var needed: float = 1.0 - _step_progress
		if remaining_progress >= needed:
			_current_cell = _move_to_cell
			_step_progress = 0.0
			_is_moving = false
			remaining_progress -= needed
			global_position = TownMap.grid_to_world(_current_cell, 0.0)
			if _check_flare_arrival():
				return
		else:
			_step_progress += remaining_progress
			remaining_progress = 0.0
			var from_pos: Vector3 = TownMap.grid_to_world(_move_from_cell, 0.0)
			var to_pos: Vector3 = TownMap.grid_to_world(_move_to_cell, 0.0)
			global_position = from_pos.lerp(to_pos, _step_progress)


func _get_current_speed_tiles() -> float:
	var base_speed: float = _effective_speed_tiles if _effective_speed_tiles >= 0.0 else move_speed_tiles
	var role_mult: float = ROLE_MULT_CHASER
	match _role:
		HunterRole.INTERCEPTOR:
			role_mult = ROLE_MULT_INTERCEPTOR
		HunterRole.STALKER:
			role_mult = ROLE_MULT_STALKER_LUNGE if _is_lunging else ROLE_MULT_STALKER_PATROL
		_:
			role_mult = ROLE_MULT_CHASER
	return base_speed * role_mult


func _check_flare_arrival() -> bool:
	var hunter_id: int = get_instance_id()
	for flare: DecoyFlare in _active_flares:
		if flare == null or not is_instance_valid(flare):
			continue
		if flare.remaining_time <= 0.0:
			continue
		if flare.has_hunter_inspected(hunter_id):
			continue
		if flare.grid_cell == _current_cell:
			flare.mark_hunter_inspected(hunter_id)
			trigger_stun(FLARE_STUN_DURATION)
			_is_lunging = false
			return true
	return false


func _compute_goal_cell() -> Vector2i:
	var dist_from_hunter: Dictionary = TownMap.compute_bfs_distances(_current_cell, true)

	# Priority 1: Active uninspected DecoyFlare within lure_radius_steps BFS steps.
	var best_flare: DecoyFlare = null
	var best_flare_dist: int = 999999
	var hunter_id: int = get_instance_id()
	for flare: DecoyFlare in _active_flares:
		if flare == null or not is_instance_valid(flare):
			continue
		if flare.remaining_time <= 0.0:
			continue
		if flare.has_hunter_inspected(hunter_id):
			continue
		if not dist_from_hunter.has(flare.grid_cell):
			continue
		var flare_dist: int = int(dist_from_hunter[flare.grid_cell])
		if flare_dist <= flare.lure_radius_steps and flare_dist < best_flare_dist:
			best_flare_dist = flare_dist
			best_flare = flare

	if best_flare != null:
		_is_lunging = false
		return best_flare.grid_cell

	# Priority 2: Role-specific hunting behavior.
	match _role:
		HunterRole.INTERCEPTOR:
			_is_lunging = false
			if dist_from_hunter.has(_player_cell) and int(dist_from_hunter[_player_cell]) <= INTERCEPT_DIRECT_DIST:
				return _player_cell
			return _compute_intercept_cell()

		HunterRole.STALKER:
			var has_los: bool = _has_line_of_sight(_current_cell, _player_cell)
			var close_range: bool = dist_from_hunter.has(_player_cell) and int(dist_from_hunter[_player_cell]) <= STALKER_LUNGE_DIST
			if has_los or close_range:
				_is_lunging = true
				return _player_cell
			_is_lunging = false
			return _pick_nearest_objective(dist_from_hunter)

		_:
			_is_lunging = false
			return _player_cell


func _compute_intercept_cell() -> Vector2i:
	if _player_dir == Vector2i.ZERO:
		return _player_cell
	var heading: Vector2i = _to_cardinal(_player_dir)
	var curr: Vector2i = _player_cell
	for _step: int in range(INTERCEPT_LEAD_STEPS):
		var forward_cell: Vector2i = curr + heading
		if TownMap.is_water(forward_cell, true):
			curr = forward_cell
			continue
		# Smoothly follow open corridors instead of reversing when hitting a wall.
		var turned: bool = false
		for offset: Vector2i in TownMap.BFS_DIRECTIONS:
			if offset == -heading:
				continue
			var candidate: Vector2i = curr + offset
			if TownMap.is_water(candidate, true):
				heading = offset
				curr = candidate
				turned = true
				break
		if not turned:
			break
	return curr


func _pick_nearest_objective(dist_from_hunter: Dictionary) -> Vector2i:
	var best_cell: Vector2i = _player_cell
	var best_dist: int = 999999
	var found_any: bool = false
	for obj_cell: Vector2i in _objective_cells:
		if not dist_from_hunter.has(obj_cell):
			continue
		var d: int = int(dist_from_hunter[obj_cell])
		if d < best_dist:
			best_dist = d
			best_cell = obj_cell
			found_any = true
	return best_cell if found_any else _player_cell


func _has_line_of_sight(from_cell: Vector2i, to_cell: Vector2i) -> bool:
	if from_cell == to_cell:
		return true
	if from_cell.x != to_cell.x and from_cell.y != to_cell.y:
		return false
	var step: Vector2i = Vector2i.ZERO
	if from_cell.x == to_cell.x:
		step = Vector2i(0, 1 if to_cell.y > from_cell.y else -1)
	else:
		step = Vector2i(1 if to_cell.x > from_cell.x else -1, 0)
	var curr: Vector2i = from_cell
	while curr != to_cell:
		if not TownMap.is_water(curr, true):
			return false
		curr += step
	return TownMap.is_water(to_cell, true)


func _choose_next_step(goal_cell: Vector2i) -> Vector2i:
	if _current_cell == goal_cell:
		_planned_path = [_current_cell]
		return _current_cell

	var came_from: Dictionary = TownMap.flood_bfs_navigable(goal_cell)
	if not came_from.has(_current_cell):
		if goal_cell != _player_cell:
			goal_cell = _player_cell
			came_from = TownMap.flood_bfs_navigable(goal_cell)
		if not came_from.has(_current_cell):
			_planned_path = []
			return _current_cell

	_planned_path = TownMap.trace_path(_current_cell, came_from)
	var raw_step: Variant = came_from[_current_cell]
	if not (raw_step is Vector2i):
		return _current_cell
	var optimal_step: Vector2i = raw_step as Vector2i

	# Anti-clumping: pick an unoccupied alternate neighbor within +2 BFS steps if optimal is occupied.
	if _occupied_hunter_cells.has(optimal_step):
		var dist_to_goal: Dictionary = TownMap.compute_bfs_distances(goal_cell, true)
		if dist_to_goal.has(optimal_step):
			var optimal_dist: int = int(dist_to_goal[optimal_step])
			var best_alt: Vector2i = optimal_step
			var best_alt_dist: int = optimal_dist + ANTICLUMP_MAX_DETOUR + 1
			for offset: Vector2i in TownMap.BFS_DIRECTIONS:
				var candidate: Vector2i = _current_cell + offset
				if candidate == optimal_step:
					continue
				if not TownMap.is_water(candidate, true):
					continue
				if _occupied_hunter_cells.has(candidate):
					continue
				if not dist_to_goal.has(candidate):
					continue
				var cand_dist: int = int(dist_to_goal[candidate])
				if cand_dist <= optimal_dist + ANTICLUMP_MAX_DETOUR and cand_dist < best_alt_dist:
					best_alt = candidate
					best_alt_dist = cand_dist
			if best_alt != optimal_step:
				var detour_tail: Array[Vector2i] = TownMap.trace_path(best_alt, came_from)
				var rebuilt_path: Array[Vector2i] = [_current_cell]
				rebuilt_path.append_array(detour_tail)
				_planned_path = rebuilt_path
				return best_alt

	return optimal_step


func _to_cardinal(dir: Vector2i) -> Vector2i:
	if absi(dir.x) >= absi(dir.y):
		return Vector2i(1 if dir.x > 0 else -1, 0)
	return Vector2i(0, 1 if dir.y > 0 else -1)


func _dir_to_yaw(dir: Vector2i) -> float:
	# Boats face Godot -Z.
	return atan2(-float(dir.x), -float(dir.y))


func _apply_role_visuals() -> void:
	var role_col: Color = get_role_color()
	crimson_color = role_col
	if _crimson_light != null:
		_crimson_light.light_color = role_col
	if _headlight != null:
		_headlight.light_color = role_col
	if _beacon_material != null:
		_beacon_material.albedo_color = role_col.lightened(0.12)
		_beacon_material.emission = role_col
	if _fallback_eye_material != null:
		_fallback_eye_material.albedo_color = role_col.lightened(0.10)
		_fallback_eye_material.emission = role_col


func _build_visuals() -> void:
	_hull_pivot = Node3D.new()
	_hull_pivot.name = "HullPivot"
	add_child(_hull_pivot)

	var loaded_model: bool = false
	if ResourceLoader.exists(MODEL_PATH):
		var packed: PackedScene = load(MODEL_PATH) as PackedScene
		if packed != null:
			var model_instance: Node = packed.instantiate()
			model_instance.name = "HunterBoatModel"
			_hull_pivot.add_child(model_instance)
			loaded_model = true

	if not loaded_model:
		_build_fallback_mesh()

	_build_role_beacon()
	_disable_shadow_casting_recursive(_hull_pivot)


func _build_role_beacon() -> void:
	var mast_mat: StandardMaterial3D = StandardMaterial3D.new()
	mast_mat.albedo_color = Color("#1e232c")
	mast_mat.metallic = 0.55
	mast_mat.roughness = 0.45

	var mast_mesh: CylinderMesh = CylinderMesh.new()
	mast_mesh.top_radius = 0.032
	mast_mesh.bottom_radius = 0.048
	mast_mesh.height = 0.30
	mast_mesh.radial_segments = 8
	var mast: MeshInstance3D = MeshInstance3D.new()
	mast.name = "RoleBeaconMast"
	mast.mesh = mast_mesh
	mast.position = Vector3(0.0, 0.54, 0.12)
	mast.material_override = mast_mat
	_hull_pivot.add_child(mast)

	var role_col: Color = get_role_color()
	_beacon_material = StandardMaterial3D.new()
	_beacon_material.albedo_color = role_col.lightened(0.12)
	_beacon_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_beacon_material.emission_enabled = true
	_beacon_material.emission = role_col
	_beacon_material.emission_energy_multiplier = 4.0

	var beacon_octa: BoxMesh = BoxMesh.new()
	beacon_octa.size = Vector3(0.18, 0.18, 0.18)
	_beacon_mesh = MeshInstance3D.new()
	_beacon_mesh.name = "RoleBeaconGem"
	_beacon_mesh.mesh = beacon_octa
	_beacon_mesh.position = Vector3(0.0, 0.78, 0.12)
	_beacon_mesh.rotation = Vector3(PI * 0.25, 0.0, PI * 0.25)
	_beacon_mesh.material_override = _beacon_material
	_hull_pivot.add_child(_beacon_mesh)


func _disable_shadow_casting_recursive(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child: Node in node.get_children():
		_disable_shadow_casting_recursive(child)


func _build_fallback_mesh() -> void:
	var hull_mat: StandardMaterial3D = StandardMaterial3D.new()
	hull_mat.albedo_color = Color("#181d26")
	hull_mat.roughness = 0.52
	hull_mat.metallic = 0.35

	var hull_mesh: BoxMesh = BoxMesh.new()
	hull_mesh.size = Vector3(0.68, 0.34, 1.48)
	var hull: MeshInstance3D = MeshInstance3D.new()
	hull.mesh = hull_mesh
	hull.position = Vector3(0.0, 0.17, 0.0)
	hull.material_override = hull_mat
	_hull_pivot.add_child(hull)

	var role_col: Color = get_role_color()
	_fallback_eye_material = StandardMaterial3D.new()
	_fallback_eye_material.albedo_color = role_col.lightened(0.10)
	_fallback_eye_material.emission_enabled = true
	_fallback_eye_material.emission = role_col
	_fallback_eye_material.emission_energy_multiplier = 4.5

	for side_sign: float in [-1.0, 1.0]:
		var eye_mesh: SphereMesh = SphereMesh.new()
		eye_mesh.radius = 0.085
		eye_mesh.height = 0.17
		var eye: MeshInstance3D = MeshInstance3D.new()
		eye.mesh = eye_mesh
		eye.position = Vector3(side_sign * 0.18, 0.28, -0.68)
		eye.material_override = _fallback_eye_material
		_hull_pivot.add_child(eye)


func _build_lights() -> void:
	var role_col: Color = get_role_color()
	_crimson_light = OmniLight3D.new()
	_crimson_light.name = "CrimsonLight"
	_crimson_light.position = Vector3(0.0, 0.58, -0.05)
	_crimson_light.light_color = role_col
	_crimson_light.light_energy = crimson_energy
	_crimson_light.omni_range = crimson_range
	_crimson_light.omni_attenuation = 1.15
	_crimson_light.shadow_enabled = true
	_crimson_light.shadow_bias = 0.03
	_crimson_light.shadow_normal_bias = 1.15
	_crimson_light.shadow_blur = 1.15
	add_child(_crimson_light)

	_headlight = SpotLight3D.new()
	_headlight.name = "RedHeadlight"
	_headlight.position = Vector3(0.0, 0.34, -0.78)
	_headlight.rotation_degrees = Vector3(-11.0, 0.0, 0.0)
	_headlight.light_color = role_col
	_headlight.light_energy = 6.0
	_headlight.spot_range = 7.6
	_headlight.spot_angle = 36.0
	_headlight.spot_attenuation = 1.15
	_headlight.shadow_enabled = false
	add_child(_headlight)


func _build_wake_trail() -> void:
	_wake_trail = WakeTrail.new()
	_wake_trail.name = "HunterWakeTrail"
	_wake_trail.bow_offset_z = -0.79
	_wake_trail.lateral_spread = 0.18
	_wake_trail.wake_color = Color(0.95, 0.97, 1.0, 0.68)
	add_child(_wake_trail)
	_wake_trail.setup(self, 0.76, 0.29)
