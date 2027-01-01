class_name DecoyFlare
extends Node3D
## Floating emergency decoy flare that burns brightly on the canal water, emits
## expanding surface rings and rising embers, and lures nearby hunter boats.

## Emitted once when the flare burns out and is about to be freed.
signal expired(flare: DecoyFlare)

const FADE_WINDOW_SEC: float = 0.8
const EMBER_COUNT: int = 8
const RING_COUNT: int = 2
const WATER_RING_Y: float = 0.04

## Grid cell occupied by this flare.
var grid_cell: Vector2i = Vector2i.ZERO
## BFS step radius within which hunters can detect and chase this flare.
var lure_radius_steps: int = 9
## Remaining burn duration in seconds.
var remaining_time: float = 4.5

var _burn_duration: float = 4.5
var _elapsed: float = 0.0
var _expired_emitted: bool = false
var _inspected_hunters: Dictionary = {}

var _visuals_built: bool = false
var _canister_pivot: Node3D = null
var _core_mesh: MeshInstance3D = null
var _core_material: StandardMaterial3D = null
var _flare_light: OmniLight3D = null
var _ring_meshes: Array[MeshInstance3D] = []
var _ring_materials: Array[StandardMaterial3D] = []
var _ring_phases: Array[float] = []
var _ember_meshes: Array[MeshInstance3D] = []
var _ember_materials: Array[StandardMaterial3D] = []
var _ember_phases: Array[float] = []
var _ember_angles: Array[float] = []
var _ember_speeds: Array[float] = []
var _ember_radii: Array[float] = []

var _base_light_energy: float = 6.2
var _base_core_emission: float = 7.5


func _ready() -> void:
	_ensure_visuals()


## Initializes the flare at the given grid cell and world position with a burn duration and lure radius.
func setup(cell: Vector2i, world_pos: Vector3, burn_duration: float, radius_steps: int = 9) -> void:
	grid_cell = cell
	lure_radius_steps = maxi(1, radius_steps)
	_burn_duration = maxf(0.1, burn_duration)
	remaining_time = _burn_duration
	_elapsed = 0.0
	_expired_emitted = false
	_inspected_hunters.clear()

	var target_pos: Vector3 = Vector3(world_pos.x, 0.0, world_pos.z)
	if is_inside_tree():
		global_position = target_pos
	else:
		position = target_pos

	_ensure_visuals()
	_update_visuals(1.0)


## Returns whether the hunter with the given instance ID has already inspected this flare.
func has_hunter_inspected(hunter_id: int) -> bool:
	return _inspected_hunters.has(hunter_id)


## Marks the hunter with the given instance ID as having inspected this flare.
func mark_hunter_inspected(hunter_id: int) -> void:
	_inspected_hunters[hunter_id] = true


## Returns the remaining burn lifetime as a normalized ratio in [0.0, 1.0].
func get_remaining_ratio() -> float:
	if _burn_duration <= 0.0:
		return 0.0
	return clampf(remaining_time / _burn_duration, 0.0, 1.0)


func _process(delta: float) -> void:
	if _expired_emitted:
		return

	_elapsed += delta
	remaining_time -= delta

	if remaining_time <= 0.0:
		remaining_time = 0.0
		_expired_emitted = true
		_update_visuals(0.0)
		expired.emit(self)
		queue_free()
		return

	var fade: float = 1.0
	if remaining_time < FADE_WINDOW_SEC:
		fade = clampf(remaining_time / FADE_WINDOW_SEC, 0.0, 1.0)

	_update_visuals(fade)


func _update_visuals(fade: float) -> void:
	if not _visuals_built:
		return

	# Gentle bobbing on the water surface.
	if _canister_pivot != null:
		_canister_pivot.position.y = sin(_elapsed * 3.8) * 0.025
		_canister_pivot.rotation.x = sin(_elapsed * 2.9) * 0.09
		_canister_pivot.rotation.z = cos(_elapsed * 2.4) * 0.08

	# Pulsing orange-crimson flare core.
	var flicker: float = 0.90 + sin(_elapsed * 19.3) * 0.10 + sin(_elapsed * 31.7) * 0.06
	var pulse_scale: float = (0.94 + sin(_elapsed * 14.0) * 0.10) * lerpf(0.35, 1.0, fade)
	if _core_mesh != null:
		_core_mesh.scale = Vector3.ONE * pulse_scale
	if _core_material != null:
		_core_material.emission_energy_multiplier = _base_core_emission * flicker * fade
		_core_material.albedo_color = Color(1.0, 0.42, 0.16, fade)

	# Flickering shadowless OmniLight3D.
	if _flare_light != null:
		_flare_light.light_energy = _base_light_energy * flicker * fade
		_flare_light.omni_range = lerpf(2.2, 8.8, fade)

	# Expanding emissive water ring ripples.
	for i: int in range(_ring_meshes.size()):
		var phase: float = fmod(_elapsed * 0.72 + _ring_phases[i], 1.0)
		var ring_scale: float = lerpf(0.28, 2.25, 1.0 - pow(1.0 - phase, 2.0))
		var ring: MeshInstance3D = _ring_meshes[i]
		ring.scale = Vector3(ring_scale, 1.0, ring_scale)
		var ring_alpha: float = pow(1.0 - phase, 1.65) * 0.72 * fade
		var ring_mat: StandardMaterial3D = _ring_materials[i]
		ring_mat.albedo_color = Color(1.0, 0.34, 0.14, ring_alpha)
		ring_mat.emission_energy_multiplier = 3.2 * ring_alpha

	# Rising ember sparks orbiting gently upward above the flare.
	for i: int in range(_ember_meshes.size()):
		var speed: float = _ember_speeds[i]
		var cycle: float = fmod(_elapsed * speed + _ember_phases[i], 1.0)
		var height: float = 0.24 + cycle * 1.45
		var angle: float = _ember_angles[i] + _elapsed * 1.9 + cycle * 2.2
		var radial: float = _ember_radii[i] * (0.35 + cycle * 1.15)
		var ember: MeshInstance3D = _ember_meshes[i]
		ember.position = Vector3(cos(angle) * radial, height, sin(angle) * radial)
		var ember_size: float = lerpf(1.0, 0.25, cycle) * fade
		ember.scale = Vector3.ONE * ember_size
		var ember_alpha: float = (1.0 - cycle) * fade
		var ember_mat: StandardMaterial3D = _ember_materials[i]
		ember_mat.albedo_color = Color(1.0, lerpf(0.75, 0.22, cycle), 0.12, ember_alpha)
		ember_mat.emission_energy_multiplier = 5.5 * ember_alpha


func _ensure_visuals() -> void:
	if _visuals_built:
		return
	_visuals_built = true

	_canister_pivot = Node3D.new()
	_canister_pivot.name = "CanisterPivot"
	add_child(_canister_pivot)

	# Dark floating metallic canister.
	var canister_mat: StandardMaterial3D = StandardMaterial3D.new()
	canister_mat.albedo_color = Color("#1d2026")
	canister_mat.metallic = 0.45
	canister_mat.roughness = 0.55

	var canister_mesh: CylinderMesh = CylinderMesh.new()
	canister_mesh.top_radius = 0.11
	canister_mesh.bottom_radius = 0.13
	canister_mesh.height = 0.24
	canister_mesh.radial_segments = 12
	var canister: MeshInstance3D = MeshInstance3D.new()
	canister.name = "CanisterBody"
	canister.mesh = canister_mesh
	canister.position = Vector3(0.0, 0.08, 0.0)
	canister.material_override = canister_mat
	canister.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_canister_pivot.add_child(canister)

	# Bright collar ring on top of the canister.
	var collar_mat: StandardMaterial3D = StandardMaterial3D.new()
	collar_mat.albedo_color = Color("#8f2412")
	collar_mat.roughness = 0.42
	collar_mat.emission_enabled = true
	collar_mat.emission = Color("#ff3b14")
	collar_mat.emission_energy_multiplier = 1.6

	var collar_mesh: CylinderMesh = CylinderMesh.new()
	collar_mesh.top_radius = 0.12
	collar_mesh.bottom_radius = 0.12
	collar_mesh.height = 0.05
	collar_mesh.radial_segments = 12
	var collar: MeshInstance3D = MeshInstance3D.new()
	collar.name = "CanisterCollar"
	collar.mesh = collar_mesh
	collar.position = Vector3(0.0, 0.19, 0.0)
	collar.material_override = collar_mat
	collar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_canister_pivot.add_child(collar)

	# Pulsing orange-crimson flare core.
	_core_material = StandardMaterial3D.new()
	_core_material.albedo_color = Color(1.0, 0.42, 0.16, 1.0)
	_core_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_core_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_core_material.emission_enabled = true
	_core_material.emission = Color("#ff4718")
	_core_material.emission_energy_multiplier = _base_core_emission

	var core_sphere: SphereMesh = SphereMesh.new()
	core_sphere.radius = 0.13
	core_sphere.height = 0.28
	core_sphere.radial_segments = 12
	core_sphere.rings = 8
	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "FlareCore"
	_core_mesh.mesh = core_sphere
	_core_mesh.position = Vector3(0.0, 0.29, 0.0)
	_core_mesh.material_override = _core_material
	_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_canister_pivot.add_child(_core_mesh)

	# Flickering shadowless OmniLight3D.
	_flare_light = OmniLight3D.new()
	_flare_light.name = "FlareLight"
	_flare_light.position = Vector3(0.0, 0.56, 0.0)
	_flare_light.light_color = Color("#ff5024")
	_flare_light.light_energy = _base_light_energy
	_flare_light.omni_range = 8.8
	_flare_light.omni_attenuation = 1.25
	_flare_light.shadow_enabled = false
	add_child(_flare_light)

	# Expanding emissive water ring ripples.
	for i: int in range(RING_COUNT):
		var ring_mat: StandardMaterial3D = StandardMaterial3D.new()
		ring_mat.albedo_color = Color(1.0, 0.34, 0.14, 0.65)
		ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ring_mat.emission_enabled = true
		ring_mat.emission = Color("#ff3a14")
		ring_mat.emission_energy_multiplier = 2.6
		ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		ring_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED

		var torus: TorusMesh = TorusMesh.new()
		torus.inner_radius = 0.44
		torus.outer_radius = 0.50
		torus.rings = 24
		torus.ring_segments = 6

		var ring_instance: MeshInstance3D = MeshInstance3D.new()
		ring_instance.name = "FlareRipple_%d" % i
		ring_instance.mesh = torus
		ring_instance.position = Vector3(0.0, WATER_RING_Y, 0.0)
		ring_instance.material_override = ring_mat
		ring_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ring_instance)

		_ring_meshes.append(ring_instance)
		_ring_materials.append(ring_mat)
		_ring_phases.append(float(i) / float(RING_COUNT))

	# Lightweight rising ember sparks.
	var ember_sphere: SphereMesh = SphereMesh.new()
	ember_sphere.radius = 0.036
	ember_sphere.height = 0.072
	ember_sphere.radial_segments = 6
	ember_sphere.rings = 4

	for i: int in range(EMBER_COUNT):
		var ember_mat: StandardMaterial3D = StandardMaterial3D.new()
		ember_mat.albedo_color = Color(1.0, 0.65, 0.18, 1.0)
		ember_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ember_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ember_mat.emission_enabled = true
		ember_mat.emission = Color("#ff8a24")
		ember_mat.emission_energy_multiplier = 4.5

		var ember_instance: MeshInstance3D = MeshInstance3D.new()
		ember_instance.name = "FlareEmber_%d" % i
		ember_instance.mesh = ember_sphere
		ember_instance.material_override = ember_mat
		ember_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(ember_instance)

		_ember_meshes.append(ember_instance)
		_ember_materials.append(ember_mat)
		_ember_phases.append(float(i) / float(EMBER_COUNT))
		_ember_angles.append(float(i) * (TAU / float(EMBER_COUNT)))
		_ember_speeds.append(0.85 + float(i % 3) * 0.22)
		_ember_radii.append(0.16 + float(i % 2) * 0.10)
