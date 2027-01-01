class_name WakeTrail
extends Node3D
## Generates crisp twin white V-shaped trailing wake ribbons and expanding bow
## splash rings in world space behind a moving boat.

## Single timestamped centerline sample along the boat's travelled path.
class WakeSample:
	var position: Vector3 = Vector3.ZERO
	var right: Vector3 = Vector3.RIGHT
	var age: float = 0.0


## Single expanding circular bow splash ripple emitted ahead of the bow.
class BowRipple:
	var center: Vector3 = Vector3.ZERO
	var age: float = 0.0
	var max_age: float = 0.72
	var start_radius: float = 0.14
	var end_radius: float = 0.62


@export var trail_lifetime: float = 1.45
@export var min_sample_spacing: float = 0.05
@export var line_base_half_width: float = 0.015
@export var line_end_half_width: float = 0.022
@export var lateral_spread: float = 0.16
@export var wake_y: float = 0.032
@export var bow_offset_z: float = -0.68
@export var ripple_y: float = 0.034
@export var ripple_interval: float = 0.24
@export var wake_color: Color = Color(0.95, 0.98, 1.0, 0.68)
@export var halo_color: Color = Color(0.76, 0.88, 1.0, 0.14)
@export var ripple_color: Color = Color(0.92, 0.97, 1.0, 0.42)

var _owner_boat: Node3D = null
var _stern_offset_z: float = 0.62
var _half_width: float = 0.24
var _samples: Array[WakeSample] = []
var _ripples: Array[BowRipple] = []
var _ripple_timer: float = 0.0
var _last_owner_pos: Vector3 = Vector3.ZERO
var _has_last_pos: bool = false

var _ribbon_mesh_instance: MeshInstance3D = null
var _ribbon_mesh: ImmediateMesh = null
var _ribbon_material: StandardMaterial3D = null

var _halo_mesh_instance: MeshInstance3D = null
var _halo_mesh: ImmediateMesh = null
var _halo_material: StandardMaterial3D = null

var _ripple_mesh_instance: MeshInstance3D = null
var _ripple_mesh: ImmediateMesh = null
var _ripple_material: StandardMaterial3D = null


func _ready() -> void:
	# Render in pure world coordinates so existing trails stay anchored when the boat turns.
	top_level = true
	global_transform = Transform3D.IDENTITY
	_ensure_meshes()


## Initializes the wake trail to follow the given boat's stern and emit bow ripples.
func setup(owner_boat: Node3D, stern_offset_z: float, half_width: float) -> void:
	_owner_boat = owner_boat
	_stern_offset_z = stern_offset_z
	_half_width = half_width
	top_level = true
	global_transform = Transform3D.IDENTITY
	_ensure_meshes()
	clear_trail()


## Immediately clears all wake ribbon samples and bow splash ripples.
func clear_trail() -> void:
	_samples.clear()
	_ripples.clear()
	_ripple_timer = 0.0
	_has_last_pos = false
	if _ribbon_mesh != null:
		_ribbon_mesh.clear_surfaces()
	if _halo_mesh != null:
		_halo_mesh.clear_surfaces()
	if _ripple_mesh != null:
		_ripple_mesh.clear_surfaces()


func _process(delta: float) -> void:
	if _owner_boat == null or not is_instance_valid(_owner_boat):
		return

	_ensure_meshes()
	global_transform = Transform3D.IDENTITY

	# Age existing ribbon samples and prune expired entries.
	var i: int = _samples.size() - 1
	while i >= 0:
		_samples[i].age += delta
		if _samples[i].age >= trail_lifetime:
			_samples.remove_at(i)
		i -= 1

	# Compute current stern center & lateral axis in world space (boat forward is -Z).
	var boat_basis: Basis = _owner_boat.global_transform.basis.orthonormalized()
	var right_vec: Vector3 = boat_basis.x
	right_vec.y = 0.0
	if right_vec.length_squared() < 0.0001:
		right_vec = Vector3.RIGHT
	else:
		right_vec = right_vec.normalized()

	var back_vec: Vector3 = boat_basis.z
	back_vec.y = 0.0
	if back_vec.length_squared() < 0.0001:
		back_vec = Vector3.BACK
	else:
		back_vec = back_vec.normalized()

	var boat_pos: Vector3 = _owner_boat.global_position
	var stern_pos: Vector3 = boat_pos + back_vec * _stern_offset_z
	stern_pos.y = wake_y

	var moved_dist: float = 0.0
	if _has_last_pos:
		var flat_delta: Vector3 = boat_pos - _last_owner_pos
		flat_delta.y = 0.0
		moved_dist = flat_delta.length()
	_last_owner_pos = boat_pos
	_has_last_pos = true

	var is_moving: bool = moved_dist > 0.003

	if is_moving:
		if _samples.is_empty():
			_push_sample(stern_pos, right_vec)
		else:
			var dist_from_last: float = stern_pos.distance_to(_samples[0].position)
			if dist_from_last >= min_sample_spacing:
				_push_sample(stern_pos, right_vec)
			else:
				# Keep the leading anchor glued right at the stern for zero visual gap.
				_samples[0].position = stern_pos
				_samples[0].right = right_vec
				_samples[0].age = 0.0

		_ripple_timer += delta
		if _ripple_timer >= ripple_interval:
			_ripple_timer = 0.0
			var bow_pos: Vector3 = boat_pos + back_vec * bow_offset_z
			bow_pos.y = ripple_y
			var ripple: BowRipple = BowRipple.new()
			ripple.center = bow_pos
			ripple.max_age = 0.62
			ripple.start_radius = 0.09
			ripple.end_radius = 0.44
			_ripples.append(ripple)
	else:
		_ripple_timer = minf(_ripple_timer, ripple_interval * 0.65)

	# Age expanding bow splash ripples.
	var r: int = _ripples.size() - 1
	while r >= 0:
		_ripples[r].age += delta
		if _ripples[r].age >= _ripples[r].max_age:
			_ripples.remove_at(r)
		r -= 1

	_rebuild_ribbon_meshes()
	_rebuild_ripple_mesh()


func _push_sample(pos: Vector3, right_vec: Vector3) -> void:
	var sample: WakeSample = WakeSample.new()
	sample.position = pos
	sample.right = right_vec
	sample.age = 0.0
	_samples.push_front(sample)
	if _samples.size() > 160:
		_samples.resize(160)


func _ensure_meshes() -> void:
	if _ribbon_mesh_instance == null:
		_ribbon_mesh = ImmediateMesh.new()
		_ribbon_material = _make_unshaded_alpha_material()
		_ribbon_mesh_instance = MeshInstance3D.new()
		_ribbon_mesh_instance.name = "WakeCoreRibbons"
		_ribbon_mesh_instance.mesh = _ribbon_mesh
		_ribbon_mesh_instance.material_override = _ribbon_material
		_ribbon_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_ribbon_mesh_instance)

	if _halo_mesh_instance == null:
		_halo_mesh = ImmediateMesh.new()
		_halo_material = _make_unshaded_alpha_material()
		_halo_mesh_instance = MeshInstance3D.new()
		_halo_mesh_instance.name = "WakeSoftHalos"
		_halo_mesh_instance.mesh = _halo_mesh
		_halo_mesh_instance.material_override = _halo_material
		_halo_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_halo_mesh_instance)

	if _ripple_mesh_instance == null:
		_ripple_mesh = ImmediateMesh.new()
		_ripple_material = _make_unshaded_alpha_material()
		_ripple_mesh_instance = MeshInstance3D.new()
		_ripple_mesh_instance.name = "BowRipples"
		_ripple_mesh_instance.mesh = _ripple_mesh
		_ripple_mesh_instance.material_override = _ripple_material
		_ripple_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_ripple_mesh_instance)


func _make_unshaded_alpha_material() -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return mat


func _rebuild_ribbon_meshes() -> void:
	_ribbon_mesh.clear_surfaces()
	_halo_mesh.clear_surfaces()
	if _samples.size() < 2:
		return

	# Draw soft outer halos slightly underneath, then crisp twin white core lines on top.
	_build_side_ribbon(_halo_mesh, -1.0, wake_y - 0.002, 2.35, halo_color)
	_build_side_ribbon(_halo_mesh, 1.0, wake_y - 0.002, 2.35, halo_color)
	_build_side_ribbon(_ribbon_mesh, -1.0, wake_y, 1.0, wake_color)
	_build_side_ribbon(_ribbon_mesh, 1.0, wake_y, 1.0, wake_color)


func _build_side_ribbon(
	mesh: ImmediateMesh,
	side_sign: float,
	height_y: float,
	width_multiplier: float,
	base_color: Color
) -> void:
	var count: int = _samples.size()
	if count < 2:
		return

	# Build smoothed centerline positions and blended lateral normals to avoid pinching on sharp turns.
	var smooth_pos: Array[Vector3] = []
	var smooth_right: Array[Vector3] = []
	smooth_pos.resize(count)
	smooth_right.resize(count)
	for i: int in range(count):
		smooth_pos[i] = _samples[i].position
		smooth_right[i] = _samples[i].right

	# Two light Laplacian passes keep the stern anchor pinned while rounding 90-degree canal corners.
	for _pass_idx: int in range(3):
		var next_pos: Array[Vector3] = smooth_pos.duplicate()
		var next_right: Array[Vector3] = smooth_right.duplicate()
		for i: int in range(1, count - 1):
			next_pos[i] = smooth_pos[i - 1] * 0.25 + smooth_pos[i] * 0.5 + smooth_pos[i + 1] * 0.25
			var blended_r: Vector3 = smooth_right[i - 1] * 0.25 + smooth_right[i] * 0.5 + smooth_right[i + 1] * 0.25
			blended_r.y = 0.0
			if blended_r.length_squared() > 0.0001:
				next_right[i] = blended_r.normalized()
		smooth_pos = next_pos
		smooth_right = next_right

	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i: int in range(count):
		var sample: WakeSample = _samples[i]
		var t: float = clampf(sample.age / trail_lifetime, 0.0, 1.0)

		# Derive the local perpendicular from the smoothed curve tangent when available.
		var right_vec: Vector3 = smooth_right[i]
		if count >= 2:
			var prev_idx: int = maxi(0, i - 1)
			var next_idx: int = mini(count - 1, i + 1)
			var tangent: Vector3 = smooth_pos[prev_idx] - smooth_pos[next_idx]
			tangent.y = 0.0
			if tangent.length_squared() > 0.0001:
				var curve_right: Vector3 = Vector3(-tangent.z, 0.0, tangent.x).normalized()
				if curve_right.dot(smooth_right[i]) < 0.0:
					curve_right = -curve_right
				right_vec = curve_right.lerp(smooth_right[i], 0.28).normalized()

		var lateral: float = _half_width + lateral_spread * pow(t, 0.85)
		var center: Vector3 = smooth_pos[i] + right_vec * (side_sign * lateral)
		center.y = height_y

		var half_stroke: float = lerpf(line_base_half_width, line_end_half_width, t) * width_multiplier
		# Smooth soft fade-in right behind the stern and graceful exponential fade-out.
		var head_fade: float = clampf(float(i) / 1.5, 0.35, 1.0)
		var alpha: float = base_color.a * head_fade * pow(1.0 - t, 1.45)
		var vertex_col: Color = Color(base_color.r, base_color.g, base_color.b, alpha)

		var inner_pt: Vector3 = center - right_vec * half_stroke
		var outer_pt: Vector3 = center + right_vec * half_stroke
		mesh.surface_set_color(vertex_col)
		mesh.surface_add_vertex(inner_pt)
		mesh.surface_set_color(vertex_col)
		mesh.surface_add_vertex(outer_pt)
	mesh.surface_end()


func _rebuild_ripple_mesh() -> void:
	_ripple_mesh.clear_surfaces()
	if _ripples.is_empty():
		return

	const SEGMENTS: int = 20
	for ripple: BowRipple in _ripples:
		var t: float = clampf(ripple.age / ripple.max_age, 0.0, 1.0)
		var radius: float = lerpf(ripple.start_radius, ripple.end_radius, 1.0 - pow(1.0 - t, 2.0))
		var ring_half_width: float = lerpf(0.014, 0.007, t)
		var alpha: float = ripple_color.a * pow(1.0 - t, 1.5)
		var col: Color = Color(ripple_color.r, ripple_color.g, ripple_color.b, alpha)

		_ripple_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		for s: int in range(SEGMENTS + 1):
			var angle: float = (float(s) / float(SEGMENTS)) * TAU
			var dir: Vector3 = Vector3(cos(angle), 0.0, sin(angle))
			var inner_pt: Vector3 = ripple.center + dir * maxf(0.01, radius - ring_half_width)
			var outer_pt: Vector3 = ripple.center + dir * (radius + ring_half_width)
			_ripple_mesh.surface_set_color(col)
			_ripple_mesh.surface_add_vertex(inner_pt)
			_ripple_mesh.surface_set_color(col)
			_ripple_mesh.surface_add_vertex(outer_pt)
		_ripple_mesh.surface_end()
