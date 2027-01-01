class_name HazardManager
extends Node3D
## Cycles telegraphed canal hazards (floodgates, whirlpools, and storm squalls)
## while preserving strict BFS map connectivity and restoring baseline visuals on reset.

## Emitted when a new hazard event begins its telegraph or squall warning phase.
signal hazard_announced(banner_text: String, accent_color: Color)
## Emitted each time a squall triggers a lightning flash spike.
signal lightning_flashed()

const EVENT_FLOODGATE: int = 0
const EVENT_WHIRLPOOL: int = 1
const EVENT_SQUALL: int = 2

const FLOODGATE_TELEGRAPH_SEC: float = 2.8
const FLOODGATE_ACTIVE_SEC: float = 12.0
const FLOODGATE_MIN_PLAYER_DIST: int = 4
const FLOODGATE_MIN_HUNTER_DIST: int = 2

const WHIRLPOOL_TELEGRAPH_SEC: float = 2.0
const WHIRLPOOL_ACTIVE_SEC: float = 10.0
const WHIRLPOOL_MIN_PLAYER_DIST: int = 3
const WHIRLPOOL_SLOW_RADIUS_M: float = 1.35
const WHIRLPOOL_SPEED_SCALE: float = 0.58

const SQUALL_DURATION_SEC: float = 9.0
const LIGHTNING_DECAY_SEC: float = 0.42
const LIGHTNING_PEAK_ENERGY: float = 2.9

const DEFAULT_RAIN_DENSITY: float = 1.05
const DEFAULT_RAIN_SLANT_DEG: float = 12.0
const DEFAULT_RAIN_OPACITY: float = 0.38
const DEFAULT_RAIN_VIGNETTE: float = 0.22
const DEFAULT_WATER_WAVE_SPEED: float = 0.22
const DEFAULT_MOON_ENERGY: float = 0.88

const COLOR_BANNER_FLOODGATE: Color = Color("#ffbe55")
const COLOR_BANNER_WHIRLPOOL: Color = Color("#48dce8")
const COLOR_BANNER_SQUALL: Color = Color("#8eb8ff")


## Tracks a single floodgate hazard from amber buoy telegraph through active barricade.
class FloodgateInstance:
	var cell: Vector2i = Vector2i(-1, -1)
	var is_active: bool = false
	var timer: float = 0.0
	var root: Node3D = null
	var telegraph_group: Node3D = null
	var barricade_group: Node3D = null
	var caution_ring: MeshInstance3D = null
	var caution_ring_mat: ShaderMaterial = null
	var warning_light: OmniLight3D = null
	var phase: float = 0.0


## Tracks a single whirlpool hazard from cyan-slate warning ring through active vortex.
class WhirlpoolInstance:
	var cell: Vector2i = Vector2i(-1, -1)
	var world_pos: Vector3 = Vector3.ZERO
	var is_active: bool = false
	var timer: float = 0.0
	var root: Node3D = null
	var ring_outer: MeshInstance3D = null
	var ring_mid: MeshInstance3D = null
	var ring_inner: MeshInstance3D = null
	var eye_disc: MeshInstance3D = null
	var mat_outer: ShaderMaterial = null
	var mat_mid: ShaderMaterial = null
	var mat_inner: ShaderMaterial = null
	var phase: float = 0.0


var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _water_plane: MeshInstance3D = null
var _water_mat: ShaderMaterial = null
var _rain_rect: ColorRect = null
var _rain_mat: ShaderMaterial = null
var _moon_light: DirectionalLight3D = null
var _rain_ripples: RainRipples = null

var _base_rain_density: float = DEFAULT_RAIN_DENSITY
var _base_rain_slant_deg: float = DEFAULT_RAIN_SLANT_DEG
var _base_rain_opacity: float = DEFAULT_RAIN_OPACITY
var _base_rain_vignette: float = DEFAULT_RAIN_VIGNETTE
var _base_water_wave_speed: float = DEFAULT_WATER_WAVE_SPEED
var _base_moon_energy: float = DEFAULT_MOON_ENERGY
var _is_day_mode: bool = false

var _interval_sec: float = 16.0
var _max_floodgates: int = 1
var _stage: int = 1
var _event_index: int = 0
var _next_event_timer: float = 16.0
var _anim_time: float = 0.0

var _floodgates: Array[FloodgateInstance] = []
var _whirlpools: Array[WhirlpoolInstance] = []

var _squall_active: bool = false
var _squall_elapsed: float = 0.0
var _storm_intensity: float = 0.0
var _lightning_times: Array[float] = []
var _lightning_flash_timer: float = 0.0

var _ring_shader: Shader = null
var _vortex_shader: Shader = null
var _ring_torus: TorusMesh = null
var _vortex_torus_outer: TorusMesh = null
var _vortex_torus_mid: TorusMesh = null
var _vortex_torus_inner: TorusMesh = null
var _eye_disc_mesh: CylinderMesh = null
var _buoy_mesh: CylinderMesh = null
var _log_mesh: CylinderMesh = null
var _crate_mesh: BoxMesh = null
var _stripe_mesh: BoxMesh = null
var _post_mesh: CylinderMesh = null

var _mat_timber: StandardMaterial3D = null
var _mat_crate: StandardMaterial3D = null
var _mat_warning_amber: StandardMaterial3D = null
var _mat_post: StandardMaterial3D = null
var _mat_eye_dark: StandardMaterial3D = null


func _ready() -> void:
	_rng.randomize()
	_ensure_shared_resources()


## Stores references to scene environment nodes and captures their baseline shader/light values.
func setup_environment(
	water_plane: MeshInstance3D,
	rain_rect: ColorRect,
	moon_light: DirectionalLight3D,
	rain_ripples: RainRipples
) -> void:
	_water_plane = water_plane
	_rain_rect = rain_rect
	_moon_light = moon_light
	_rain_ripples = rain_ripples

	_water_mat = _extract_water_material(_water_plane)
	if _water_mat != null:
		var ws: Variant = _water_mat.get_shader_parameter("wave_speed")
		_base_water_wave_speed = float(ws) if ws != null else DEFAULT_WATER_WAVE_SPEED
	else:
		_base_water_wave_speed = DEFAULT_WATER_WAVE_SPEED

	_rain_mat = null
	if _rain_rect != null and _rain_rect.material is ShaderMaterial:
		_rain_mat = _rain_rect.material as ShaderMaterial
		var rd: Variant = _rain_mat.get_shader_parameter("density")
		var rs: Variant = _rain_mat.get_shader_parameter("slant_deg")
		var ro: Variant = _rain_mat.get_shader_parameter("global_opacity")
		var rv: Variant = _rain_mat.get_shader_parameter("vignette_strength")
		_base_rain_density = float(rd) if rd != null else DEFAULT_RAIN_DENSITY
		_base_rain_slant_deg = float(rs) if rs != null else DEFAULT_RAIN_SLANT_DEG
		_base_rain_opacity = float(ro) if ro != null else DEFAULT_RAIN_OPACITY
		_base_rain_vignette = float(rv) if rv != null else DEFAULT_RAIN_VIGNETTE
	else:
		_base_rain_density = DEFAULT_RAIN_DENSITY
		_base_rain_slant_deg = DEFAULT_RAIN_SLANT_DEG
		_base_rain_opacity = DEFAULT_RAIN_OPACITY
		_base_rain_vignette = DEFAULT_RAIN_VIGNETTE

	if _moon_light != null:
		_base_moon_energy = _moon_light.light_energy
	else:
		_base_moon_energy = DEFAULT_MOON_ENERGY


## Re-captures baseline water, rain, and directional light values after switching day/night mode.
func refresh_environment_baselines(is_day_mode: bool) -> void:
	_is_day_mode = is_day_mode
	_water_mat = _extract_water_material(_water_plane)
	if _water_mat != null:
		var ws: Variant = _water_mat.get_shader_parameter("wave_speed")
		_base_water_wave_speed = float(ws) if ws != null else DEFAULT_WATER_WAVE_SPEED
	else:
		_base_water_wave_speed = DEFAULT_WATER_WAVE_SPEED

	if _rain_rect != null and _rain_rect.material is ShaderMaterial:
		_rain_mat = _rain_rect.material as ShaderMaterial
		var rd: Variant = _rain_mat.get_shader_parameter("density")
		var rs: Variant = _rain_mat.get_shader_parameter("slant_deg")
		var ro: Variant = _rain_mat.get_shader_parameter("global_opacity")
		var rv: Variant = _rain_mat.get_shader_parameter("vignette_strength")
		_base_rain_density = float(rd) if rd != null else DEFAULT_RAIN_DENSITY
		_base_rain_slant_deg = float(rs) if rs != null else DEFAULT_RAIN_SLANT_DEG
		_base_rain_opacity = float(ro) if ro != null else DEFAULT_RAIN_OPACITY
		_base_rain_vignette = float(rv) if rv != null else DEFAULT_RAIN_VIGNETTE

	if _moon_light != null:
		_base_moon_energy = _moon_light.light_energy

	var flash_ratio: float = 0.0
	if _lightning_flash_timer > 0.0:
		var norm: float = _lightning_flash_timer / LIGHTNING_DECAY_SEC
		flash_ratio = norm * norm
	_apply_storm_environment(_storm_intensity, flash_ratio)


## Configures hazard pacing, floodgate cap, and stage index for a new stage.
func configure_stage(interval_sec: float, max_floodgates: int, stage: int) -> void:
	_interval_sec = maxf(6.0, interval_sec)
	_max_floodgates = clampi(max_floodgates, 1, 2)
	_stage = maxi(1, stage)
	_next_event_timer = _interval_sec


## Clears all active/telegraphed hazards, unblocks TownMap cells, and restores baseline atmosphere.
func reset_all() -> void:
	for gate: FloodgateInstance in _floodgates:
		if gate.root != null:
			remove_child(gate.root)
			gate.root.queue_free()
	_floodgates.clear()

	for wp: WhirlpoolInstance in _whirlpools:
		if wp.root != null:
			remove_child(wp.root)
			wp.root.queue_free()
	_whirlpools.clear()

	_squall_active = false
	_squall_elapsed = 0.0
	_storm_intensity = 0.0
	_lightning_times.clear()
	_lightning_flash_timer = 0.0
	_event_index = 0
	_next_event_timer = _interval_sec
	_anim_time = 0.0

	TownMap.clear_blocked_cells()
	_apply_storm_environment(0.0, 0.0)


## Updates hazard rotation timers, floodgate safety/blocking state, whirlpools, squalls, and visuals.
func update_hazards(
	delta: float,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i],
	frozen: bool
) -> void:
	_ensure_shared_resources()
	_anim_time += delta

	if not frozen:
		_next_event_timer -= delta
		if _next_event_timer <= 0.0:
			var kind: int = _event_index % 3
			_event_index = (_event_index + 1) % 3
			_next_event_timer = _interval_sec
			_start_event(kind, player_cell, hunter_cells, objective_cells)

		_update_floodgates(delta, player_cell, hunter_cells, objective_cells)
		_update_whirlpools(delta)
		_update_squall(delta)

	_animate_floodgates()
	_animate_whirlpools()


## Returns the player movement speed multiplier caused by active whirlpools (0.58 or 1.0).
func get_player_speed_scale(player_pos: Vector3) -> float:
	var radius_sq: float = WHIRLPOOL_SLOW_RADIUS_M * WHIRLPOOL_SLOW_RADIUS_M
	for wp: WhirlpoolInstance in _whirlpools:
		if not wp.is_active:
			continue
		var dx: float = player_pos.x - wp.world_pos.x
		var dz: float = player_pos.z - wp.world_pos.z
		if (dx * dx + dz * dz) < radius_sq:
			return WHIRLPOOL_SPEED_SCALE
	return 1.0


## Returns the normalized current squall storm intensity in [0.0, 1.0].
func get_storm_intensity() -> float:
	return _storm_intensity


## Immediately triggers a named hazard event ("floodgate", "whirlpool", or "squall") for testing.
func trigger_event_for_test(
	event_kind: String,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i]
) -> bool:
	_ensure_shared_resources()
	match event_kind.strip_edges().to_lower():
		"floodgate":
			return _start_floodgate_event(player_cell, hunter_cells, objective_cells)
		"whirlpool":
			return _start_whirlpool_event(player_cell, hunter_cells, objective_cells)
		"squall":
			return _start_squall_event()
		_:
			return false


func _start_event(
	kind: int,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i]
) -> void:
	match kind:
		EVENT_FLOODGATE:
			_start_floodgate_event(player_cell, hunter_cells, objective_cells)
		EVENT_WHIRLPOOL:
			_start_whirlpool_event(player_cell, hunter_cells, objective_cells)
		EVENT_SQUALL:
			_start_squall_event()


func _start_floodgate_event(
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i]
) -> bool:
	var existing_active_gates: int = _floodgates.size()
	var slots: int = maxi(0, _max_floodgates - existing_active_gates)
	if slots <= 0:
		# Allow replacing at least one if none already exist is covered above; here cap is full.
		return false

	var required_cells: Array[Vector2i] = _build_required_cells(player_cell, hunter_cells, objective_cells)
	var player_dists: Dictionary = TownMap.compute_bfs_distances(player_cell, true)
	var hunter_dist_maps: Array[Dictionary] = []
	for hc: Vector2i in hunter_cells:
		hunter_dist_maps.append(TownMap.compute_bfs_distances(hc, true))

	var reserved: Dictionary = {}
	for obj_cell: Vector2i in objective_cells:
		reserved[obj_cell] = true
	for gate: FloodgateInstance in _floodgates:
		reserved[gate.cell] = true
	for wp: WhirlpoolInstance in _whirlpools:
		reserved[wp.cell] = true
	for blocked_cell: Vector2i in TownMap.get_blocked_cells():
		reserved[blocked_cell] = true

	var candidates: Array[Vector2i] = []
	for key: Variant in player_dists.keys():
		var cell: Vector2i = key as Vector2i
		if reserved.has(cell):
			continue
		if int(player_dists[cell]) < FLOODGATE_MIN_PLAYER_DIST:
			continue
		if not _is_far_from_hunters(cell, hunter_dist_maps, FLOODGATE_MIN_HUNTER_DIST):
			continue
		candidates.append(cell)

	if candidates.is_empty():
		return false

	_shuffle_cells(candidates)

	var saved_active_blocked: Array[Vector2i] = _collect_active_floodgate_cells()
	var staged_blocked: Array[Vector2i] = saved_active_blocked.duplicate()
	var spawned_any: bool = false
	var spawned_count: int = 0

	for candidate: Vector2i in candidates:
		if spawned_count >= slots:
			break
		if not TownMap.can_block_cell_safely(candidate, required_cells):
			continue

		var gate: FloodgateInstance = _build_floodgate_node(candidate)
		_floodgates.append(gate)
		staged_blocked.append(candidate)
		# Temporarily stage so subsequent candidates in the same burst verify combined connectivity.
		TownMap.set_blocked_cells(staged_blocked)
		spawned_any = true
		spawned_count += 1

	# Restore only currently ACTIVE floodgates so telegraphed gates do not block boats early.
	_sync_blocked_cells(saved_active_blocked)

	if spawned_any:
		hazard_announced.emit("FLOODGATE CLOSING", COLOR_BANNER_FLOODGATE)
	return spawned_any


func _start_whirlpool_event(
	player_cell: Vector2i,
	_hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i]
) -> bool:
	var target_count: int = 1 if _stage <= 1 else 2
	var player_dists: Dictionary = TownMap.compute_bfs_distances(player_cell, true)

	var reserved: Dictionary = {}
	for obj_cell: Vector2i in objective_cells:
		reserved[obj_cell] = true
	for gate: FloodgateInstance in _floodgates:
		reserved[gate.cell] = true
	for wp: WhirlpoolInstance in _whirlpools:
		reserved[wp.cell] = true

	var intersections: Array[Vector2i] = []
	var fallback_cells: Array[Vector2i] = []

	for key: Variant in player_dists.keys():
		var cell: Vector2i = key as Vector2i
		if reserved.has(cell) or not TownMap.is_water(cell, true):
			continue
		if int(player_dists[cell]) < WHIRLPOOL_MIN_PLAYER_DIST:
			continue
		var water_neighbors: int = _count_water_neighbors(cell)
		if water_neighbors >= 3:
			intersections.append(cell)
		else:
			fallback_cells.append(cell)

	_shuffle_cells(intersections)
	_shuffle_cells(fallback_cells)

	var pool: Array[Vector2i] = []
	pool.append_array(intersections)
	pool.append_array(fallback_cells)
	if pool.is_empty():
		return false

	var spawned_count: int = 0
	for candidate: Vector2i in pool:
		if spawned_count >= target_count:
			break
		var too_close: bool = false
		for existing: WhirlpoolInstance in _whirlpools:
			if absi(candidate.x - existing.cell.x) + absi(candidate.y - existing.cell.y) < 3:
				too_close = true
				break
		if too_close:
			continue
		var wp: WhirlpoolInstance = _build_whirlpool_node(candidate)
		_whirlpools.append(wp)
		spawned_count += 1

	if spawned_count > 0:
		hazard_announced.emit("WHIRLPOOL VORTEX", COLOR_BANNER_WHIRLPOOL)
		return true
	return false


func _start_squall_event() -> bool:
	_squall_active = true
	_squall_elapsed = 0.0
	_lightning_times.clear()

	# Schedule 2 or 3 dramatic lightning flashes across the 9.0s squall.
	var flash_count: int = 3 if _rng.randf() < 0.65 else 2
	if flash_count == 2:
		_lightning_times.append(_rng.randf_range(1.6, 2.8))
		_lightning_times.append(_rng.randf_range(4.8, 6.6))
	else:
		_lightning_times.append(_rng.randf_range(1.3, 2.2))
		_lightning_times.append(_rng.randf_range(3.8, 4.9))
		_lightning_times.append(_rng.randf_range(6.2, 7.3))

	hazard_announced.emit("SQUALL INCOMING", COLOR_BANNER_SQUALL)
	return true


func _update_floodgates(
	delta: float,
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i]
) -> void:
	var required_cells: Array[Vector2i] = _build_required_cells(player_cell, hunter_cells, objective_cells)
	var changed_blocked: bool = false

	var idx: int = _floodgates.size() - 1
	while idx >= 0:
		var gate: FloodgateInstance = _floodgates[idx]
		gate.timer -= delta
		if not gate.is_active:
			if gate.timer <= 0.0:
				# Re-validate safety right before committing the barricade.
				if TownMap.can_block_cell_safely(gate.cell, required_cells):
					gate.is_active = true
					gate.timer = FLOODGATE_ACTIVE_SEC
					if gate.telegraph_group != null:
						gate.telegraph_group.visible = false
					if gate.barricade_group != null:
						gate.barricade_group.visible = true
					if gate.caution_ring != null:
						gate.caution_ring.visible = false
					if gate.warning_light != null:
						gate.warning_light.light_energy = 1.2
					changed_blocked = true
					# Immediately update TownMap so a simultaneous gate activation validates against this gate too.
					_sync_blocked_cells(_collect_active_floodgate_cells())
				else:
					_remove_floodgate_at(idx)
		else:
			if gate.timer <= 0.0:
				_remove_floodgate_at(idx)
				changed_blocked = true
		idx -= 1

	if changed_blocked:
		_sync_blocked_cells(_collect_active_floodgate_cells())


func _update_whirlpools(delta: float) -> void:
	var idx: int = _whirlpools.size() - 1
	while idx >= 0:
		var wp: WhirlpoolInstance = _whirlpools[idx]
		wp.timer -= delta
		if not wp.is_active:
			if wp.timer <= 0.0:
				wp.is_active = true
				wp.timer = WHIRLPOOL_ACTIVE_SEC
				if wp.eye_disc != null:
					wp.eye_disc.visible = true
		else:
			if wp.timer <= 0.0:
				if wp.root != null:
					remove_child(wp.root)
					wp.root.queue_free()
				_whirlpools.remove_at(idx)
		idx -= 1


func _update_squall(delta: float) -> void:
	if _lightning_flash_timer > 0.0:
		_lightning_flash_timer = maxf(0.0, _lightning_flash_timer - delta)

	if _squall_active:
		_squall_elapsed += delta
		var fade_in: float = smoothstep(0.0, 2.0, _squall_elapsed)
		var fade_out: float = 1.0 - smoothstep(SQUALL_DURATION_SEC - 2.6, SQUALL_DURATION_SEC, _squall_elapsed)
		_storm_intensity = clampf(minf(fade_in, fade_out), 0.0, 1.0)

		for i: int in range(_lightning_times.size() - 1, -1, -1):
			if _squall_elapsed >= _lightning_times[i]:
				_lightning_times.remove_at(i)
				_lightning_flash_timer = LIGHTNING_DECAY_SEC
				lightning_flashed.emit()

		if _squall_elapsed >= SQUALL_DURATION_SEC:
			_squall_active = false
			_storm_intensity = 0.0
			_lightning_times.clear()
	else:
		_storm_intensity = maxf(0.0, _storm_intensity - delta * 1.4)

	var flash_ratio: float = 0.0
	if _lightning_flash_timer > 0.0:
		var norm: float = _lightning_flash_timer / LIGHTNING_DECAY_SEC
		flash_ratio = norm * norm

	_apply_storm_environment(_storm_intensity, flash_ratio)


func _apply_storm_environment(intensity: float, flash_ratio: float) -> void:
	if _rain_mat != null:
		var target_density: float = 1.55 if _is_day_mode else 1.75
		var target_slant: float = 22.0 if _is_day_mode else 24.0
		var target_opacity: float = 0.44 if _is_day_mode else 0.56
		var target_vignette: float = 0.22 if _is_day_mode else 0.42
		_rain_mat.set_shader_parameter("density", lerpf(_base_rain_density, target_density, intensity))
		_rain_mat.set_shader_parameter("slant_deg", lerpf(_base_rain_slant_deg, target_slant, intensity))
		_rain_mat.set_shader_parameter("global_opacity", lerpf(_base_rain_opacity, target_opacity, intensity))
		_rain_mat.set_shader_parameter("vignette_strength", lerpf(_base_rain_vignette, target_vignette, intensity))

	if _water_mat != null:
		_water_mat.set_shader_parameter("wave_speed", lerpf(_base_water_wave_speed, 0.45, intensity))

	if _rain_ripples != null:
		_rain_ripples.set_storm_intensity(lerpf(1.0, 1.85, intensity))

	if _moon_light != null:
		if _is_day_mode:
			var clouded_energy: float = lerpf(_base_moon_energy, _base_moon_energy * 0.58, intensity)
			_moon_light.light_energy = lerpf(clouded_energy, 3.6, flash_ratio)
		else:
			_moon_light.light_energy = lerpf(_base_moon_energy, LIGHTNING_PEAK_ENERGY, flash_ratio)


func _animate_floodgates() -> void:
	for gate: FloodgateInstance in _floodgates:
		var t: float = _anim_time + gate.phase
		if not gate.is_active:
			var urgency: float = 1.0 - clampf(gate.timer / FLOODGATE_TELEGRAPH_SEC, 0.0, 1.0)
			var pulse_speed: float = lerpf(4.0, 14.0, urgency)
			var pulse: float = 0.5 + 0.5 * sin(t * pulse_speed)
			if gate.telegraph_group != null:
				gate.telegraph_group.position.y = sin(t * 3.5) * 0.03
			if gate.caution_ring != null and gate.caution_ring_mat != null:
				var ring_scale: float = lerpf(0.68, 0.96, pulse)
				gate.caution_ring.scale = Vector3(ring_scale, 0.04, ring_scale)
				gate.caution_ring_mat.set_shader_parameter("alpha_val", lerpf(0.32, 0.88, pulse))
			if gate.warning_light != null:
				gate.warning_light.light_energy = lerpf(1.0, 2.8, pulse)
		else:
			if gate.barricade_group != null:
				var sink_offset: float = 0.0
				if gate.timer < 1.5:
					sink_offset = -(1.0 - gate.timer / 1.5) * 0.16
				gate.barricade_group.position.y = sin(t * 2.1) * 0.032 + sink_offset
				gate.barricade_group.rotation.z = sin(t * 1.5) * 0.025


func _animate_whirlpools() -> void:
	for wp: WhirlpoolInstance in _whirlpools:
		var t: float = _anim_time + wp.phase
		if not wp.is_active:
			var progress: float = 1.0 - clampf(wp.timer / WHIRLPOOL_TELEGRAPH_SEC, 0.0, 1.0)
			var pulse: float = 0.45 + 0.55 * sin(t * 6.5)
			if wp.ring_outer != null:
				wp.ring_outer.rotation.y = t * 1.1
				var s_out: float = lerpf(0.65, 1.12, progress)
				wp.ring_outer.scale = Vector3(s_out, 0.03, s_out)
			if wp.ring_mid != null:
				wp.ring_mid.rotation.y = -t * 1.6
				var s_mid: float = lerpf(0.38, 0.72, progress)
				wp.ring_mid.scale = Vector3(s_mid, 0.03, s_mid)
			if wp.ring_inner != null:
				wp.ring_inner.rotation.y = t * 2.2
				var s_in: float = lerpf(0.18, 0.34, progress)
				wp.ring_inner.scale = Vector3(s_in, 0.03, s_in)
			if wp.mat_outer != null:
				wp.mat_outer.set_shader_parameter("alpha_val", (0.20 + 0.25 * progress) * pulse)
			if wp.mat_mid != null:
				wp.mat_mid.set_shader_parameter("alpha_val", (0.16 + 0.22 * progress) * pulse)
			if wp.mat_inner != null:
				wp.mat_inner.set_shader_parameter("alpha_val", 0.14 * pulse)
		else:
			var fade: float = clampf(wp.timer / 1.4, 0.0, 1.0)
			if wp.ring_outer != null:
				wp.ring_outer.rotation.y = t * 2.6
				var s_out_a: float = 1.18 + sin(t * 2.8) * 0.08
				wp.ring_outer.scale = Vector3(s_out_a, 0.035, s_out_a)
			if wp.ring_mid != null:
				wp.ring_mid.rotation.y = -t * 4.1
				var s_mid_a: float = 0.78 + sin(t * 3.7 + 1.2) * 0.06
				wp.ring_mid.scale = Vector3(s_mid_a, 0.035, s_mid_a)
			if wp.ring_inner != null:
				wp.ring_inner.rotation.y = t * 6.0
				var s_in_a: float = 0.42 + sin(t * 5.0 + 2.3) * 0.05
				wp.ring_inner.scale = Vector3(s_in_a, 0.035, s_in_a)
			if wp.mat_outer != null:
				wp.mat_outer.set_shader_parameter("alpha_val", 0.62 * fade)
			if wp.mat_mid != null:
				wp.mat_mid.set_shader_parameter("alpha_val", 0.74 * fade)
			if wp.mat_inner != null:
				wp.mat_inner.set_shader_parameter("alpha_val", 0.85 * fade)


func _build_floodgate_node(cell: Vector2i) -> FloodgateInstance:
	var gate: FloodgateInstance = FloodgateInstance.new()
	gate.cell = cell
	gate.is_active = false
	gate.timer = FLOODGATE_TELEGRAPH_SEC
	gate.phase = _rng.randf_range(0.0, TAU)

	var root: Node3D = Node3D.new()
	root.name = "Floodgate_%d_%d" % [cell.x, cell.y]
	root.position = TownMap.grid_to_world(cell, 0.0)
	add_child(root)
	gate.root = root

	# Telegraph amber corner buoys.
	var telegraph: Node3D = Node3D.new()
	telegraph.name = "TelegraphBuoys"
	root.add_child(telegraph)
	gate.telegraph_group = telegraph

	var corners: Array[Vector3] = [
		Vector3(-0.68, 0.14, -0.68),
		Vector3(0.68, 0.14, -0.68),
		Vector3(-0.68, 0.14, 0.68),
		Vector3(0.68, 0.14, 0.68),
	]
	for corner: Vector3 in corners:
		var buoy: MeshInstance3D = MeshInstance3D.new()
		buoy.mesh = _buoy_mesh
		buoy.material_override = _mat_warning_amber
		buoy.position = corner
		buoy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		telegraph.add_child(buoy)

	var caution_mat: ShaderMaterial = ShaderMaterial.new()
	caution_mat.shader = _ring_shader
	caution_mat.set_shader_parameter("ring_color", COLOR_BANNER_FLOODGATE)
	caution_mat.set_shader_parameter("alpha_val", 0.65)
	gate.caution_ring_mat = caution_mat

	var caution_ring: MeshInstance3D = MeshInstance3D.new()
	caution_ring.name = "CautionRing"
	caution_ring.mesh = _ring_torus
	caution_ring.material_override = caution_mat
	caution_ring.position = Vector3(0.0, 0.036, 0.0)
	caution_ring.scale = Vector3(0.75, 0.04, 0.75)
	caution_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(caution_ring)
	gate.caution_ring = caution_ring

	# Active floating timber log and crate barricade.
	var barricade: Node3D = Node3D.new()
	barricade.name = "TimberBarricade"
	barricade.visible = false
	root.add_child(barricade)
	gate.barricade_group = barricade

	# Orient logs across the canal narrow axis if possible.
	var open_x: bool = TownMap.is_water(cell + Vector2i.LEFT, false) or TownMap.is_water(cell + Vector2i.RIGHT, false)
	var open_z: bool = TownMap.is_water(cell + Vector2i.UP, false) or TownMap.is_water(cell + Vector2i.DOWN, false)
	if open_z and not open_x:
		barricade.rotation.y = PI * 0.5

	var log_offsets: Array[Vector3] = [
		Vector3(0.0, 0.12, -0.34),
		Vector3(0.0, 0.14, 0.02),
		Vector3(0.0, 0.11, 0.36),
	]
	for idx: int in range(log_offsets.size()):
		var log_node: MeshInstance3D = MeshInstance3D.new()
		log_node.mesh = _log_mesh
		log_node.material_override = _mat_timber
		log_node.position = log_offsets[idx]
		log_node.rotation = Vector3(PI * 0.5, 0.0, 0.05 if idx == 1 else -0.04)
		log_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		barricade.add_child(log_node)

	var crate_a: MeshInstance3D = MeshInstance3D.new()
	crate_a.mesh = _crate_mesh
	crate_a.material_override = _mat_crate
	crate_a.position = Vector3(-0.34, 0.24, 0.10)
	crate_a.rotation.y = 0.24
	crate_a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	barricade.add_child(crate_a)

	var crate_b: MeshInstance3D = MeshInstance3D.new()
	crate_b.mesh = _crate_mesh
	crate_b.material_override = _mat_crate
	crate_b.position = Vector3(0.36, 0.22, -0.14)
	crate_b.rotation.y = -0.32
	crate_b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	barricade.add_child(crate_b)

	var stripe: MeshInstance3D = MeshInstance3D.new()
	stripe.mesh = _stripe_mesh
	stripe.material_override = _mat_warning_amber
	stripe.position = Vector3(0.0, 0.28, 0.0)
	stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	barricade.add_child(stripe)

	for corner_pos: Vector3 in corners:
		var post: MeshInstance3D = MeshInstance3D.new()
		post.mesh = _post_mesh
		post.material_override = _mat_post
		post.position = Vector3(corner_pos.x, 0.24, corner_pos.z)
		post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		barricade.add_child(post)

	var light: OmniLight3D = OmniLight3D.new()
	light.position = Vector3(0.0, 0.56, 0.0)
	light.light_color = COLOR_BANNER_FLOODGATE
	light.light_energy = 1.9
	light.omni_range = 4.2
	light.omni_attenuation = 1.35
	light.shadow_enabled = false
	root.add_child(light)
	gate.warning_light = light

	return gate


func _build_whirlpool_node(cell: Vector2i) -> WhirlpoolInstance:
	var wp: WhirlpoolInstance = WhirlpoolInstance.new()
	wp.cell = cell
	wp.world_pos = TownMap.grid_to_world(cell, 0.0)
	wp.is_active = false
	wp.timer = WHIRLPOOL_TELEGRAPH_SEC
	wp.phase = _rng.randf_range(0.0, TAU)

	var root: Node3D = Node3D.new()
	root.name = "Whirlpool_%d_%d" % [cell.x, cell.y]
	root.position = wp.world_pos
	add_child(root)
	wp.root = root

	var eye: MeshInstance3D = MeshInstance3D.new()
	eye.mesh = _eye_disc_mesh
	eye.material_override = _mat_eye_dark
	eye.position = Vector3(0.0, 0.024, 0.0)
	eye.visible = false
	eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(eye)
	wp.eye_disc = eye

	wp.mat_outer = _create_vortex_material(Color(0.24, 0.62, 0.72, 1.0), 0.35, 3.0)
	wp.mat_mid = _create_vortex_material(Color(0.32, 0.80, 0.90, 1.0), 0.32, 4.0)
	wp.mat_inner = _create_vortex_material(Color(0.54, 0.94, 1.0, 1.0), 0.25, 3.0)

	var outer: MeshInstance3D = MeshInstance3D.new()
	outer.mesh = _vortex_torus_outer
	outer.material_override = wp.mat_outer
	outer.position = Vector3(0.0, 0.032, 0.0)
	outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(outer)
	wp.ring_outer = outer

	var mid: MeshInstance3D = MeshInstance3D.new()
	mid.mesh = _vortex_torus_mid
	mid.material_override = wp.mat_mid
	mid.position = Vector3(0.0, 0.038, 0.0)
	mid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mid)
	wp.ring_mid = mid

	var inner: MeshInstance3D = MeshInstance3D.new()
	inner.mesh = _vortex_torus_inner
	inner.material_override = wp.mat_inner
	inner.position = Vector3(0.0, 0.044, 0.0)
	inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(inner)
	wp.ring_inner = inner

	return wp


func _create_vortex_material(color: Color, alpha: float, lobes: float) -> ShaderMaterial:
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = _vortex_shader
	mat.set_shader_parameter("ring_color", color)
	mat.set_shader_parameter("alpha_val", alpha)
	mat.set_shader_parameter("lobes", lobes)
	return mat


func _remove_floodgate_at(idx: int) -> void:
	var gate: FloodgateInstance = _floodgates[idx]
	_floodgates.remove_at(idx)
	if gate.root != null:
		remove_child(gate.root)
		gate.root.queue_free()


func _collect_active_floodgate_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for gate: FloodgateInstance in _floodgates:
		if gate.is_active:
			cells.append(gate.cell)
	return cells


func _sync_blocked_cells(cells: Array[Vector2i]) -> void:
	if cells.is_empty():
		TownMap.clear_blocked_cells()
	else:
		TownMap.set_blocked_cells(cells)


func _build_required_cells(
	player_cell: Vector2i,
	hunter_cells: Array[Vector2i],
	objective_cells: Array[Vector2i]
) -> Array[Vector2i]:
	var req: Array[Vector2i] = [player_cell]
	for hc: Vector2i in hunter_cells:
		if not req.has(hc):
			req.append(hc)
	for oc: Vector2i in objective_cells:
		if not req.has(oc):
			req.append(oc)
	return req


func _is_far_from_hunters(
	cell: Vector2i,
	hunter_dist_maps: Array[Dictionary],
	min_steps: int
) -> bool:
	for dist_map: Dictionary in hunter_dist_maps:
		if dist_map.has(cell) and int(dist_map[cell]) < min_steps:
			return false
	return true


func _count_water_neighbors(cell: Vector2i) -> int:
	var count: int = 0
	for dir: Vector2i in TownMap.BFS_DIRECTIONS:
		if TownMap.is_water(cell + dir, true):
			count += 1
	return count


func _shuffle_cells(cells: Array[Vector2i]) -> void:
	for i: int in range(cells.size() - 1, 0, -1):
		var j: int = _rng.randi_range(0, i)
		var tmp: Vector2i = cells[i]
		cells[i] = cells[j]
		cells[j] = tmp


func _extract_water_material(water_plane: MeshInstance3D) -> ShaderMaterial:
	if water_plane == null:
		return null
	var override_mat: Material = water_plane.get_surface_override_material(0)
	if override_mat is ShaderMaterial:
		return override_mat as ShaderMaterial
	if water_plane.material_override is ShaderMaterial:
		return water_plane.material_override as ShaderMaterial
	if water_plane.mesh != null and water_plane.mesh.get_surface_count() > 0:
		var mesh_mat: Material = water_plane.mesh.surface_get_material(0)
		if mesh_mat is ShaderMaterial:
			return mesh_mat as ShaderMaterial
	return null


func _ensure_shared_resources() -> void:
	if _ring_shader != null:
		return

	_ring_shader = Shader.new()
	_ring_shader.code = """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float alpha_val : hint_range(0.0, 1.0) = 0.6;
uniform vec4 ring_color : source_color = vec4(1.0, 0.74, 0.33, 1.0);

void fragment() {
	ALBEDO = ring_color.rgb * alpha_val;
	ALPHA = alpha_val;
}
"""

	_vortex_shader = Shader.new()
	_vortex_shader.code = """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform float alpha_val : hint_range(0.0, 1.0) = 0.6;
uniform float lobes = 3.0;
uniform vec4 ring_color : source_color = vec4(0.32, 0.80, 0.90, 1.0);

void fragment() {
	float swirl = 0.48 + 0.52 * sin(UV.x * 6.2831853 * lobes);
	float a = clamp(alpha_val * smoothstep(0.18, 0.92, swirl), 0.0, 1.0);
	ALBEDO = ring_color.rgb * a;
	ALPHA = a;
}
"""

	_ring_torus = TorusMesh.new()
	_ring_torus.inner_radius = 0.84
	_ring_torus.outer_radius = 1.0
	_ring_torus.rings = 28
	_ring_torus.ring_segments = 6

	_vortex_torus_outer = TorusMesh.new()
	_vortex_torus_outer.inner_radius = 0.82
	_vortex_torus_outer.outer_radius = 1.0
	_vortex_torus_outer.rings = 32
	_vortex_torus_outer.ring_segments = 4

	_vortex_torus_mid = TorusMesh.new()
	_vortex_torus_mid.inner_radius = 0.76
	_vortex_torus_mid.outer_radius = 1.0
	_vortex_torus_mid.rings = 28
	_vortex_torus_mid.ring_segments = 4

	_vortex_torus_inner = TorusMesh.new()
	_vortex_torus_inner.inner_radius = 0.68
	_vortex_torus_inner.outer_radius = 1.0
	_vortex_torus_inner.rings = 24
	_vortex_torus_inner.ring_segments = 4

	_eye_disc_mesh = CylinderMesh.new()
	_eye_disc_mesh.top_radius = 0.34
	_eye_disc_mesh.bottom_radius = 0.34
	_eye_disc_mesh.height = 0.02
	_eye_disc_mesh.radial_segments = 18

	_buoy_mesh = CylinderMesh.new()
	_buoy_mesh.top_radius = 0.09
	_buoy_mesh.bottom_radius = 0.13
	_buoy_mesh.height = 0.24
	_buoy_mesh.radial_segments = 10

	_log_mesh = CylinderMesh.new()
	_log_mesh.top_radius = 0.13
	_log_mesh.bottom_radius = 0.14
	_log_mesh.height = 1.56
	_log_mesh.radial_segments = 10

	_crate_mesh = BoxMesh.new()
	_crate_mesh.size = Vector3(0.46, 0.36, 0.42)

	_stripe_mesh = BoxMesh.new()
	_stripe_mesh.size = Vector3(1.18, 0.08, 0.18)

	_post_mesh = CylinderMesh.new()
	_post_mesh.top_radius = 0.06
	_post_mesh.bottom_radius = 0.075
	_post_mesh.height = 0.48
	_post_mesh.radial_segments = 8

	_mat_timber = StandardMaterial3D.new()
	_mat_timber.albedo_color = Color("#2e241b")
	_mat_timber.roughness = 0.88

	_mat_crate = StandardMaterial3D.new()
	_mat_crate.albedo_color = Color("#4a3726")
	_mat_crate.roughness = 0.82

	_mat_warning_amber = StandardMaterial3D.new()
	_mat_warning_amber.albedo_color = COLOR_BANNER_FLOODGATE
	_mat_warning_amber.emission_enabled = true
	_mat_warning_amber.emission = COLOR_BANNER_FLOODGATE
	_mat_warning_amber.emission_energy_multiplier = 2.4
	_mat_warning_amber.roughness = 0.32

	_mat_post = StandardMaterial3D.new()
	_mat_post.albedo_color = Color("#1e232c")
	_mat_post.roughness = 0.72
	_mat_post.metallic = 0.35

	_mat_eye_dark = StandardMaterial3D.new()
	_mat_eye_dark.albedo_color = Color(0.02, 0.05, 0.09, 1.0)
	_mat_eye_dark.roughness = 0.25
	_mat_eye_dark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
