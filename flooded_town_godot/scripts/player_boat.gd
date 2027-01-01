class_name PlayerBoat
extends Node3D
## Player-controlled golden lantern skiff with smooth canal steering, input
## buffering, lane centering, throttle boost, decoy flares, lantern flicker,
## and twin wake ribbons.

## Emitted when the player deploys a decoy flare at their current canal position.
signal flare_requested(cell: Vector2i, world_pos: Vector3)
## Emitted when throttle boost transitions between active and inactive states.
signal boost_state_changed(active: bool)

const MODEL_PATH: String = "res://assets/models/player_boat.glb"
const TURN_BUFFER_TIME: float = 0.42
const TURN_SNAP_TOLERANCE: float = 0.42
const BOOST_FUEL_MAX: float = 100.0
const BOOST_DRAIN_PER_SEC: float = 48.0
const BOOST_REGEN_PER_SEC: float = 18.0
const BOOST_REGEN_DELAY: float = 0.55
const MIN_REIGNITE_FUEL: float = 15.0
const HAZARD_BOOST_FLOOR_SCALE: float = 0.92
const BOOST_PLANING_PITCH: float = 0.085
const BASE_PLANING_PITCH: float = 0.045
const BOOST_LANTERN_COLOR: Color = Color("#fff3cf")

@export var move_speed_tiles: float = 4.4
@export var boost_speed_tiles: float = 6.5
@export var turn_smoothing: float = 13.0
@export var lane_center_strength: float = 16.0
@export var light_color: Color = Color("#ffbe55")
@export var light_energy: float = 5.0
@export var light_range: float = 10.5

var _hull_pivot: Node3D = null
var _lantern_light: OmniLight3D = null
var _deck_fill_light: OmniLight3D = null
var _wake_trail: WakeTrail = null
var _base_wake_spread: float = 0.15
var _base_wake_half_width: float = 0.015
var _base_wake_alpha: float = 0.68

var _move_dir: Vector2i = Vector2i.ZERO
var _facing_dir: Vector2i = Vector2i.UP
var _target_yaw: float = 0.0
var _buffered_dir: Vector2i = Vector2i.ZERO
var _buffer_timer: float = 0.0
var _input_stack: Array[Vector2i] = []

var _has_scripted_dir: bool = false
var _scripted_dir: Vector2i = Vector2i.ZERO
var _scripted_boost: bool = false
var _frozen: bool = false
var _bob_time: float = 0.0
var _is_moving: bool = false
var _is_day_mode: bool = false

var _boost_fuel: float = BOOST_FUEL_MAX
var _boost_regen_timer: float = 0.0
var _boost_locked_out: bool = false
var _is_boosting: bool = false
var _boost_visual_blend: float = 0.0
var _hazard_speed_scale: float = 1.0

var _max_flare_charges: int = 2
var _flare_charges: int = 2
var _flare_recharge_duration: float = 16.0
var _flare_recharge_timer: float = 0.0


func _ready() -> void:
	_build_visuals()
	_build_lights()
	_build_wake_trail()
	reset_to_start()


## Resets the player boat to the active district's player start and resets steering, boost, hazards, and flares.
func reset_to_start() -> void:
	var start_cell: Vector2i = TownMap.get_active_district().player_start
	global_position = TownMap.grid_to_world(start_cell, 0.0)
	_move_dir = Vector2i.ZERO
	_facing_dir = Vector2i.UP
	_target_yaw = _dir_to_yaw(_facing_dir)
	rotation = Vector3(0.0, _target_yaw, 0.0)
	_buffered_dir = Vector2i.ZERO
	_buffer_timer = 0.0
	_input_stack.clear()
	_has_scripted_dir = false
	_scripted_dir = Vector2i.ZERO
	_scripted_boost = false
	_frozen = false
	_is_moving = false
	_bob_time = 0.0
	_boost_fuel = BOOST_FUEL_MAX
	_boost_regen_timer = 0.0
	_boost_locked_out = false
	_boost_visual_blend = 0.0
	_hazard_speed_scale = 1.0
	_flare_charges = _max_flare_charges
	_flare_recharge_timer = 0.0
	_set_boosting(false)
	if _hull_pivot != null:
		_hull_pivot.position = Vector3.ZERO
		_hull_pivot.rotation = Vector3.ZERO
	if _lantern_light != null:
		_lantern_light.light_color = light_color
		_lantern_light.light_energy = light_energy
	if _deck_fill_light != null:
		_deck_fill_light.light_energy = 0.80
	if _wake_trail != null:
		_wake_trail.lateral_spread = _base_wake_spread
		_wake_trail.line_base_half_width = _base_wake_half_width
		_wake_trail.wake_color.a = _base_wake_alpha
		_wake_trail.clear_trail()


## Configures maximum decoy flare capacity and recharge time in seconds.
func configure_abilities(max_flares: int, recharge_sec: float) -> void:
	_max_flare_charges = maxi(0, max_flares)
	_flare_recharge_duration = maxf(0.1, recharge_sec)
	_flare_charges = _max_flare_charges
	_flare_recharge_timer = 0.0


## Refills boost fuel to full, clears boost lockout, and restores all flare charges.
func refill_abilities() -> void:
	_boost_fuel = BOOST_FUEL_MAX
	_boost_regen_timer = 0.0
	_boost_locked_out = false
	_flare_charges = _max_flare_charges
	_flare_recharge_timer = 0.0


## Adds (or subtracts) boost fuel clamped within [0.0, 100.0] and lifts lockout if above reignite threshold.
func add_boost_fuel(amount: float) -> void:
	_boost_fuel = clampf(_boost_fuel + amount, 0.0, BOOST_FUEL_MAX)
	if _boost_locked_out and _boost_fuel >= MIN_REIGNITE_FUEL:
		_boost_locked_out = false
	if _boost_fuel <= 0.0:
		_boost_locked_out = true
		_set_boosting(false)


## Returns remaining throttle boost fuel as a normalized ratio in [0.0, 1.0].
func get_boost_fuel_ratio() -> float:
	return clampf(_boost_fuel / BOOST_FUEL_MAX, 0.0, 1.0)


## Returns true while throttle boost is actively engaged.
func is_boosting() -> bool:
	return _is_boosting


## Returns the current number of available decoy flare charges.
func get_flare_charges() -> int:
	return _flare_charges


## Returns the maximum decoy flare charge capacity.
func get_max_flare_charges() -> int:
	return _max_flare_charges


## Returns normalized recharge progress [0.0, 1.0] toward the next decoy flare charge.
func get_flare_recharge_progress() -> float:
	if _flare_charges >= _max_flare_charges or _flare_recharge_duration <= 0.0:
		return 0.0
	return clampf(_flare_recharge_timer / _flare_recharge_duration, 0.0, 1.0)


## Applies a multiplicative speed scale from water hazards (e.g., whirlpools or surge currents).
func set_hazard_speed_scale(scale: float) -> void:
	_hazard_speed_scale = clampf(scale, 0.2, 2.0)


## Enables or disables scripted throttle boost for automated verification.
func set_scripted_boost(active: bool) -> void:
	_scripted_boost = active


## Deploys a decoy flare if unfrozen and at least one charge is available.
func trigger_flare() -> bool:
	if _frozen or _flare_charges <= 0:
		return false
	_flare_charges -= 1
	flare_requested.emit(get_grid_cell(), global_position)
	return true


## Returns the cardinal grid direction the boat is currently facing.
func get_facing_dir() -> Vector2i:
	return _facing_dir


## Returns the cardinal grid direction the boat is currently moving, or Vector2i.ZERO if stopped.
func get_move_dir() -> Vector2i:
	return _move_dir


## Returns the grid cell currently occupied by the player boat.
func get_grid_cell() -> Vector2i:
	return TownMap.world_to_grid(global_position)


## Overrides keyboard steering with a scripted cardinal grid direction for automated tests.
func set_scripted_direction(dir: Vector2i) -> void:
	if dir == Vector2i.ZERO:
		clear_scripted_direction()
		return
	var cardinal: Vector2i = _to_cardinal(dir)
	_has_scripted_dir = true
	_scripted_dir = cardinal
	_buffered_dir = cardinal
	_buffer_timer = TURN_BUFFER_TIME


## Clears scripted steering so keyboard input resumes control.
func clear_scripted_direction() -> void:
	_has_scripted_dir = false
	_scripted_dir = Vector2i.ZERO


## Freezes or unfreezes boat movement while keeping gentle idle wave motion alive.
func set_frozen(frozen: bool) -> void:
	_frozen = frozen
	if frozen:
		_is_moving = false
		_move_dir = Vector2i.ZERO
		_set_boosting(false)


## Clears the player boat's trailing wake ribbons and bow splash ripples.
func clear_wake_trail() -> void:
	if _wake_trail != null:
		_wake_trail.clear_trail()


## Switches the boat lantern and deck fill lights between crisp daylight and nocturnal glow.
func set_day_mode(is_day: bool) -> void:
	_is_day_mode = is_day
	if _lantern_light != null:
		_lantern_light.shadow_enabled = not _is_day_mode


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event: InputEventKey = event as InputEventKey
	if key_event.echo:
		return

	if key_event.pressed and not _frozen:
		if (
			key_event.keycode == KEY_SHIFT
			or key_event.keycode == KEY_E
			or key_event.physical_keycode == KEY_SHIFT
			or key_event.physical_keycode == KEY_E
		):
			trigger_flare()
			return

	var dir: Vector2i = _key_to_dir(key_event.keycode)
	if dir == Vector2i.ZERO:
		dir = _key_to_dir(key_event.physical_keycode)
	if dir == Vector2i.ZERO:
		return

	if key_event.pressed:
		_input_stack.erase(dir)
		_input_stack.push_back(dir)
		_buffered_dir = dir
		_buffer_timer = TURN_BUFFER_TIME
	else:
		_input_stack.erase(dir)


func _physics_process(delta: float) -> void:
	_bob_time += delta

	if not _frozen:
		_update_flare_recharge(delta)
		_update_movement(delta)
	else:
		_set_boosting(false)

	# Smoothly blend boost visual feedback.
	var boost_target: float = 1.0 if _is_boosting else 0.0
	_boost_visual_blend = lerpf(_boost_visual_blend, boost_target, 1.0 - exp(-10.0 * delta))

	# Smoothly rotate hull toward current heading.
	rotation.y = lerp_angle(rotation.y, _target_yaw, 1.0 - exp(-turn_smoothing * delta))

	# Gentle wave bobbing and subtle planing pitch while underway (deeper while boosting).
	if _hull_pivot != null:
		var base_pitch: float = 0.0
		if _is_moving:
			base_pitch = lerpf(BASE_PLANING_PITCH, BOOST_PLANING_PITCH, _boost_visual_blend)
		var target_pitch: float = sin(_bob_time * 2.6) * 0.022 + base_pitch
		var target_roll: float = sin(_bob_time * 2.1 + 0.7) * 0.026
		_hull_pivot.position.y = sin(_bob_time * 3.1) * 0.018
		_hull_pivot.rotation.x = lerpf(_hull_pivot.rotation.x, target_pitch, 1.0 - exp(-8.0 * delta))
		_hull_pivot.rotation.z = lerpf(_hull_pivot.rotation.z, target_roll, 1.0 - exp(-8.0 * delta))

	# Warm lantern flicker that flares gently warmer-white during throttle boost without blowing out the hull.
	var light_day_scale: float = 0.28 if _is_day_mode else 1.0
	if _lantern_light != null:
		var flicker: float = 1.0 + sin(_bob_time * 7.3) * 0.03 + sin(_bob_time * 13.7) * 0.015
		var energy_mult: float = lerpf(1.0, 1.15, _boost_visual_blend)
		_lantern_light.light_energy = light_energy * energy_mult * flicker * light_day_scale
		_lantern_light.light_color = light_color.lerp(BOOST_LANTERN_COLOR, _boost_visual_blend * 0.35)
		_lantern_light.shadow_enabled = not _is_day_mode
	if _deck_fill_light != null:
		_deck_fill_light.light_energy = lerpf(0.80, 0.92, _boost_visual_blend) * light_day_scale

	# Widen and intensify the wake ribbons while boosting.
	if _wake_trail != null:
		_wake_trail.lateral_spread = lerpf(_base_wake_spread, _base_wake_spread * 1.7, _boost_visual_blend)
		_wake_trail.line_base_half_width = lerpf(
			_base_wake_half_width,
			_base_wake_half_width * 1.85,
			_boost_visual_blend
		)
		_wake_trail.wake_color.a = lerpf(_base_wake_alpha, 0.94, _boost_visual_blend)


func _update_flare_recharge(delta: float) -> void:
	if _flare_charges >= _max_flare_charges:
		_flare_recharge_timer = 0.0
		return
	_flare_recharge_timer += delta
	if _flare_recharge_timer >= _flare_recharge_duration:
		_flare_recharge_timer -= _flare_recharge_duration
		_flare_charges = mini(_flare_charges + 1, _max_flare_charges)
		if _flare_charges >= _max_flare_charges:
			_flare_recharge_timer = 0.0


func _update_boost_state(delta: float, is_actively_moving: bool) -> void:
	var wants_boost: bool = (_scripted_boost or Input.is_key_pressed(KEY_SPACE)) and is_actively_moving
	var can_boost: bool = not _boost_locked_out and _boost_fuel > 0.0

	if wants_boost and can_boost:
		_boost_fuel = maxf(0.0, _boost_fuel - BOOST_DRAIN_PER_SEC * delta)
		_boost_regen_timer = BOOST_REGEN_DELAY
		if _boost_fuel <= 0.0:
			_boost_locked_out = true
			_set_boosting(false)
		else:
			_set_boosting(true)
	else:
		_set_boosting(false)
		if _boost_regen_timer > 0.0:
			_boost_regen_timer = maxf(0.0, _boost_regen_timer - delta)
		elif _boost_fuel < BOOST_FUEL_MAX:
			_boost_fuel = minf(BOOST_FUEL_MAX, _boost_fuel + BOOST_REGEN_PER_SEC * delta)
			if _boost_locked_out and _boost_fuel >= MIN_REIGNITE_FUEL:
				_boost_locked_out = false


func _set_boosting(active: bool) -> void:
	if _is_boosting == active:
		return
	_is_boosting = active
	boost_state_changed.emit(_is_boosting)


func _compute_effective_speed_tiles() -> float:
	var speed_tiles: float = boost_speed_tiles if _is_boosting else move_speed_tiles
	var scale: float = _hazard_speed_scale
	if _is_boosting and _hazard_speed_scale < 1.0:
		scale = maxf(_hazard_speed_scale, HAZARD_BOOST_FLOOR_SCALE)
	return speed_tiles * scale


func _update_movement(delta: float) -> void:
	if _buffer_timer > 0.0:
		_buffer_timer -= delta
		if _buffer_timer <= 0.0:
			_buffered_dir = Vector2i.ZERO

	var desired_dir: Vector2i = _get_desired_direction()
	var cell: Vector2i = get_grid_cell()
	var center: Vector3 = TownMap.grid_to_world(cell, 0.0)
	var nominal_step_dist: float = _compute_effective_speed_tiles() * TownMap.TILE_SIZE * delta

	var offset_from_center: Vector3 = global_position - center
	offset_from_center.y = 0.0
	var dist_to_center: float = offset_from_center.length()

	# Allow immediate 180-degree reversal anywhere in a canal lane.
	if desired_dir != Vector2i.ZERO and _move_dir != Vector2i.ZERO and desired_dir == -_move_dir:
		_move_dir = desired_dir
		_facing_dir = _move_dir
		_target_yaw = _dir_to_yaw(_facing_dir)

	# Determine candidate turn direction from active input or recent buffer.
	var turn_candidate: Vector2i = desired_dir
	if turn_candidate == Vector2i.ZERO and _buffered_dir != Vector2i.ZERO:
		turn_candidate = _buffered_dir

	# Try starting from rest or turning cleanly at a cell intersection.
	if turn_candidate != Vector2i.ZERO and turn_candidate != _move_dir:
		var can_turn_into: bool = TownMap.is_water(cell + turn_candidate, true)
		if can_turn_into:
			if _move_dir == Vector2i.ZERO or _is_near_or_crossing_center(center, _move_dir, nominal_step_dist):
				# Gently align the perpendicular axis onto the new canal centerline.
				global_position.x = lerpf(global_position.x, center.x, 0.65)
				global_position.z = lerpf(global_position.z, center.z, 0.65)
				_move_dir = turn_candidate
				_facing_dir = _move_dir
				_target_yaw = _dir_to_yaw(_facing_dir)
				if turn_candidate == _buffered_dir:
					_buffered_dir = Vector2i.ZERO
					_buffer_timer = 0.0

	# If standing still and desired direction is blocked, remain moored at center.
	if _move_dir == Vector2i.ZERO:
		_is_moving = false
		_update_boost_state(delta, false)
		return

	# Decide whether to continue advancing along _move_dir.
	var continue_input: bool = desired_dir == _move_dir or (
		desired_dir != Vector2i.ZERO and not TownMap.is_water(cell + desired_dir, true)
	)
	if not continue_input:
		# Crisp stop keeps maze turns tight.
		_move_dir = Vector2i.ZERO
		_is_moving = false
		_update_boost_state(delta, false)
		return

	var move_vec: Vector3 = Vector3(float(_move_dir.x), 0.0, float(_move_dir.y))
	var next_cell: Vector2i = cell + _move_dir
	var next_is_water: bool = TownMap.is_water(next_cell, true)

	# Determine boost state before advancing so boost speed applies crisply on the same frame.
	var current_signed: float = (global_position - center).dot(move_vec)
	var blocked_at_center: bool = not next_is_water and current_signed >= -0.001
	_update_boost_state(delta, not blocked_at_center)

	var speed_mps: float = _compute_effective_speed_tiles() * TownMap.TILE_SIZE
	var step_dist: float = speed_mps * delta

	# Move along the active canal axis.
	var prev_signed: float = current_signed
	var next_pos: Vector3 = global_position + move_vec * step_dist
	var next_signed: float = (next_pos - center).dot(move_vec)

	if not next_is_water and next_signed >= 0.0:
		# Stop crisply at the cell center before hitting a building wall or floodgate debris.
		global_position.x = center.x
		global_position.z = center.z
		_is_moving = false
		if dist_to_center < 0.02 and desired_dir == _move_dir:
			_move_dir = Vector2i.ZERO
		return

	# If we are crossing the cell center and a buffered perpendicular turn is valid, pivot now.
	if prev_signed <= 0.0 and next_signed >= 0.0 and turn_candidate != Vector2i.ZERO and turn_candidate != _move_dir:
		if TownMap.is_water(cell + turn_candidate, true):
			var overshoot: float = next_signed
			var new_vec: Vector3 = Vector3(float(turn_candidate.x), 0.0, float(turn_candidate.y))
			global_position.x = center.x + new_vec.x * overshoot
			global_position.z = center.z + new_vec.z * overshoot
			_move_dir = turn_candidate
			_facing_dir = _move_dir
			_target_yaw = _dir_to_yaw(_facing_dir)
			_buffered_dir = Vector2i.ZERO
			_buffer_timer = 0.0
			_is_moving = true
			return

	global_position.x = next_pos.x
	global_position.z = next_pos.z

	# Automatic lane centering on the perpendicular axis keeps narrow alleys effortless.
	var center_blend: float = 1.0 - exp(-lane_center_strength * delta)
	if _move_dir.x != 0:
		global_position.z = lerpf(global_position.z, center.z, center_blend)
	else:
		global_position.x = lerpf(global_position.x, center.x, center_blend)

	_is_moving = true


func _is_near_or_crossing_center(center: Vector3, heading: Vector2i, step_dist: float) -> bool:
	var heading_vec: Vector3 = Vector3(float(heading.x), 0.0, float(heading.y))
	var signed_along: float = (global_position - center).dot(heading_vec)
	var tolerance: float = maxf(TURN_SNAP_TOLERANCE, step_dist * 1.4)
	return absf(signed_along) <= tolerance or (signed_along < 0.0 and signed_along + step_dist >= 0.0)


func _get_desired_direction() -> Vector2i:
	if _has_scripted_dir:
		return _scripted_dir

	# Prune stale keys from stack in case focus shifted while a key was held.
	for i: int in range(_input_stack.size() - 1, -1, -1):
		if not _is_dir_currently_held(_input_stack[i]):
			_input_stack.remove_at(i)

	if not _input_stack.is_empty():
		return _input_stack[_input_stack.size() - 1]

	# Fallback direct polling if an input event was consumed elsewhere.
	if _is_dir_currently_held(Vector2i.UP):
		return Vector2i.UP
	if _is_dir_currently_held(Vector2i.DOWN):
		return Vector2i.DOWN
	if _is_dir_currently_held(Vector2i.LEFT):
		return Vector2i.LEFT
	if _is_dir_currently_held(Vector2i.RIGHT):
		return Vector2i.RIGHT
	return Vector2i.ZERO


func _is_dir_currently_held(dir: Vector2i) -> bool:
	match dir:
		Vector2i.UP:
			return Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP)
		Vector2i.DOWN:
			return Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN)
		Vector2i.LEFT:
			return Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT)
		Vector2i.RIGHT:
			return Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT)
		_:
			return false


func _key_to_dir(key: Key) -> Vector2i:
	match key:
		KEY_W, KEY_UP:
			return Vector2i.UP
		KEY_S, KEY_DOWN:
			return Vector2i.DOWN
		KEY_A, KEY_LEFT:
			return Vector2i.LEFT
		KEY_D, KEY_RIGHT:
			return Vector2i.RIGHT
		_:
			return Vector2i.ZERO


func _to_cardinal(dir: Vector2i) -> Vector2i:
	if absi(dir.x) >= absi(dir.y):
		return Vector2i(1 if dir.x > 0 else -1, 0)
	return Vector2i(0, 1 if dir.y > 0 else -1)


func _dir_to_yaw(dir: Vector2i) -> float:
	# Boats face Godot -Z.
	return atan2(-float(dir.x), -float(dir.y))


func _build_visuals() -> void:
	_hull_pivot = Node3D.new()
	_hull_pivot.name = "HullPivot"
	add_child(_hull_pivot)

	if ResourceLoader.exists(MODEL_PATH):
		var packed: PackedScene = load(MODEL_PATH) as PackedScene
		if packed != null:
			var model_instance: Node = packed.instantiate()
			model_instance.name = "PlayerBoatModel"
			_hull_pivot.add_child(model_instance)
			_disable_shadow_casting_recursive(_hull_pivot)
			return

	_build_fallback_mesh()
	_disable_shadow_casting_recursive(_hull_pivot)


func _disable_shadow_casting_recursive(node: Node) -> void:
	if node is GeometryInstance3D:
		(node as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child: Node in node.get_children():
		_disable_shadow_casting_recursive(child)


func _build_fallback_mesh() -> void:
	var hull_mat: StandardMaterial3D = StandardMaterial3D.new()
	hull_mat.albedo_color = Color("#c87d2e")
	hull_mat.roughness = 0.65

	var hull_mesh: BoxMesh = BoxMesh.new()
	hull_mesh.size = Vector3(0.62, 0.28, 1.25)
	var hull: MeshInstance3D = MeshInstance3D.new()
	hull.mesh = hull_mesh
	hull.position = Vector3(0.0, 0.14, 0.0)
	hull.material_override = hull_mat
	_hull_pivot.add_child(hull)

	var dome_mat: StandardMaterial3D = StandardMaterial3D.new()
	dome_mat.albedo_color = Color("#ffd970")
	dome_mat.emission_enabled = true
	dome_mat.emission = Color("#ffc44d")
	dome_mat.emission_energy_multiplier = 3.2

	var dome_mesh: SphereMesh = SphereMesh.new()
	dome_mesh.radius = 0.18
	dome_mesh.height = 0.30
	var dome: MeshInstance3D = MeshInstance3D.new()
	dome.mesh = dome_mesh
	dome.position = Vector3(0.0, 0.34, -0.05)
	dome.material_override = dome_mat
	_hull_pivot.add_child(dome)


func _build_lights() -> void:
	_lantern_light = OmniLight3D.new()
	_lantern_light.name = "LanternLight"
	_lantern_light.position = Vector3(0.0, 0.55, -0.04)
	_lantern_light.light_color = light_color
	_lantern_light.light_energy = light_energy
	_lantern_light.omni_range = light_range
	_lantern_light.omni_attenuation = 1.12
	_lantern_light.shadow_enabled = true
	_lantern_light.shadow_bias = 0.03
	_lantern_light.shadow_normal_bias = 1.15
	_lantern_light.shadow_blur = 1.1
	add_child(_lantern_light)

	_deck_fill_light = OmniLight3D.new()
	_deck_fill_light.name = "DeckWarmGlow"
	_deck_fill_light.position = Vector3(0.0, 0.42, -0.18)
	_deck_fill_light.light_color = Color("#ffd87d")
	_deck_fill_light.light_energy = 0.80
	_deck_fill_light.omni_range = 2.6
	_deck_fill_light.omni_attenuation = 1.4
	_deck_fill_light.shadow_enabled = false
	add_child(_deck_fill_light)


func _build_wake_trail() -> void:
	_wake_trail = WakeTrail.new()
	_wake_trail.name = "PlayerWakeTrail"
	_wake_trail.bow_offset_z = -0.70
	_wake_trail.lateral_spread = _base_wake_spread
	_wake_trail.line_base_half_width = _base_wake_half_width
	_wake_trail.wake_color = Color(0.97, 0.99, 1.0, _base_wake_alpha)
	add_child(_wake_trail)
	_wake_trail.setup(self, 0.66, 0.24)
