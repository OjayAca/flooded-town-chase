extends Node3D
## Main scene coordinator integrating menu flow, district live-previews,
## multi-hunter AI orchestration, Rescue Beacons & Extraction, dynamic hazards,
## decoy flares, boost/graze scoring, procedural audio, BFS overlay, and CLI tests.

## High-level game flow states controlling simulation, input, and HUD visibility.
enum GameState {
	MENU,
	PLAYING,
	PAUSED,
	STAGE_CLEAR,
	CAUGHT,
}

const CATCH_DISTANCE_M: float = 0.95
const GRAZE_DISTANCE_M: float = 2.65
const GRAZE_COOLDOWN_SEC: float = 4.0
const GRAZE_BOOST_REWARD: float = 15.0
const BEACON_BOOST_REWARD: float = 35.0
const THREAT_MAX_DIST_M: float = 20.0
const DEBUG_OVERLAY_Y: float = 0.045
const FLARE_LURE_RADIUS_STEPS: int = 9
const STAGE_CLEAR_DURATION_SEC: float = 1.8
const TOAST_DURATION_SEC: float = 2.8
const TOAST_FADE_SEC: float = 0.45
const MID_STAGE_REINFORCE_BEACONS: int = 2
const MID_STAGE_REINFORCE_TIME_SEC: float = 22.0
const REINFORCE_MIN_BFS_STEPS: int = 7

const HUNTER_SCRIPT: GDScript = preload("res://scripts/hunter_boat.gd")

const COLOR_EMERALD: Color = Color("#2ef2a4")
const COLOR_AMBER: Color = Color("#ffbe55")
const COLOR_CYAN: Color = Color("#45eeff")
const COLOR_VIOLET: Color = Color("#b838ff")
const COLOR_FLARE_ORANGE: Color = Color("#ff6836")
const COLOR_DANGER: Color = Color("#ff5a45")
const COLOR_SLATE_DIM: Color = Color(0.62, 0.74, 0.90, 0.80)

var _state: GameState = GameState.MENU
var _difficulty_id: String = GameConfig.DEFAULT_DIFFICULTY
var _selected_district_id: String = TownMap.DEFAULT_DISTRICT
var _tour_mode: bool = false
var _time_of_day: String = GameConfig.DEFAULT_TIME_OF_DAY
var _night_light_transform: Transform3D = Transform3D.IDENTITY
var _day_light_transform: Transform3D = Transform3D.IDENTITY

var _stage: int = 1
var _score: int = 0
var _beacons_rescued_total: int = 0
var _survival_time: float = 0.0
var _stage_elapsed: float = 0.0
var _stage_clear_timer: float = 0.0
var _mid_stage_reinforced: bool = false
var _best_record: GameConfig.BestRecord = GameConfig.BestRecord.new()

var _player: PlayerBoat = null
var _primary_hunter: HunterBoat = null
var _hunters_root: Node3D = null
var _flares_root: Node3D = null
var _town_builder: TownBuilder = null
var _rain_ripples: RainRipples = null
var _world_env: WorldEnvironment = null
var _water_plane: MeshInstance3D = null
var _rain_rect: ColorRect = null
var _moon_light: DirectionalLight3D = null
var _objective_mgr: ObjectiveManager = null
var _hazard_mgr: HazardManager = null
var _ambient_audio: AmbientAudio = null
var _debug_overlay: Node3D = null
var _camera: Camera3D = null

var _hunters: Array[HunterBoat] = []
var _active_flares: Array[DecoyFlare] = []
var _graze_cooldowns: Dictionary = {}

# Top HUD nodes
var _top_hud: Control = null
var _stage_label: Label = null
var _timer_label: Label = null
var _score_label: Label = null
var _combo_label: Label = null
var _combo_bar: ProgressBar = null
var _objective_panel: PanelContainer = null
var _objective_label: Label = null
var _toast_panel: PanelContainer = null
var _toast_label: Label = null
var _mode_badge_label: Label = null

# Bottom-left tactical HUD nodes
var _tactical_panel: PanelContainer = null
var _boost_bar: ProgressBar = null
var _flare_slots_hbox: HBoxContainer = null
var _flare_recharge_bar: ProgressBar = null
var _flare_slot_panels: Array[Panel] = []
var _flare_slot_active_style: StyleBoxFlat = null
var _flare_slot_empty_style: StyleBoxFlat = null

# Overlay panel nodes
var _menu_panel: PanelContainer = null
var _btn_diff_calm: Button = null
var _btn_diff_storm: Button = null
var _btn_diff_abyssal: Button = null
var _diff_desc_label: Label = null
var _btn_dist_classic: Button = null
var _btn_dist_harbor: Button = null
var _btn_dist_market: Button = null
var _btn_dist_tour: Button = null
var _btn_time_night: Button = null
var _btn_time_day: Button = null
var _best_record_label: Label = null
var _launch_button: Button = null

var _pause_panel: PanelContainer = null
var _btn_pause_resume: Button = null
var _btn_pause_restart: Button = null
var _btn_pause_time: Button = null
var _btn_pause_menu: Button = null
var _btn_pause_quit: Button = null

var _stage_clear_panel: PanelContainer = null
var _stage_clear_title: Label = null
var _stage_clear_bonus: Label = null
var _stage_clear_next: Label = null

var _caught_panel: PanelContainer = null
var _new_best_badge: PanelContainer = null
var _caught_score_value: Label = null
var _caught_stage_value: Label = null
var _caught_beacons_value: Label = null
var _caught_survival_value: Label = null
var _caught_best_value: Label = null
var _btn_caught_retry: Button = null
var _btn_caught_menu: Button = null
var _btn_caught_bfs: Button = null

# Dynamic UI StyleBoxes
var _btn_active_style: StyleBoxFlat = null
var _btn_inactive_style: StyleBoxFlat = null
var _btn_launch_normal_style: StyleBoxFlat = null
var _btn_launch_hover_style: StyleBoxFlat = null
var _toast_style: StyleBoxFlat = null
var _objective_pill_style: StyleBoxFlat = null
var _boost_fill_style: StyleBoxFlat = null
var _combo_fill_style: StyleBoxFlat = null

# Toast & HUD pulse state
var _toast_timer: float = 0.0
var _hud_pulse_time: float = 0.0

# BFS debug overlay state
var _debug_wave_mesh_inst: MeshInstance3D = null
var _debug_wave_mesh: ImmediateMesh = null
var _debug_path_mesh_inst: MeshInstance3D = null
var _debug_path_mesh: ImmediateMesh = null
var _debug_blocked_mesh_inst: MeshInstance3D = null
var _debug_blocked_mesh: ImmediateMesh = null
var _debug_bfs_visible: bool = false
var _debug_refresh_accum: float = 0.0
var _last_debug_signature: String = ""

var _running_verification: bool = false


func _ready() -> void:
	_cache_nodes()
	_create_ui_styles()
	_setup_debug_overlay()
	_connect_gameplay_signals()
	_connect_ui_signals()

	if _hazard_mgr != null:
		_hazard_mgr.setup_environment(_water_plane, _rain_rect, _moon_light, _rain_ripples)

	if _moon_light != null:
		_night_light_transform = _moon_light.transform
		_day_light_transform = Transform3D(
			Basis.from_euler(Vector3(deg_to_rad(-52.0), deg_to_rad(-34.0), 0.0)),
			_moon_light.transform.origin
		)

	_best_record = GameConfig.load_best_record(_difficulty_id)

	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	for arg: String in user_args:
		if arg == "--verify-bfs-only":
			_running_verification = true
			_apply_time_of_day("night", false)
			_run_bfs_verification_and_quit()
			return
		if arg == "--verify-gameplay-systems":
			_running_verification = true
			_apply_time_of_day("night", false)
			_run_gameplay_systems_verification_and_quit()
			return
		if arg.begins_with("--verify-screenshots="):
			var out_dir: String = arg.substr("--verify-screenshots=".length()).strip_edges()
			out_dir = out_dir.trim_prefix("\"").trim_suffix("\"")
			_running_verification = true
			_apply_time_of_day("night", false)
			_run_screenshot_verification(out_dir)
			return

	_apply_time_of_day(GameConfig.load_time_of_day(), false)
	_enter_menu()


func _unhandled_input(event: InputEvent) -> void:
	if _running_verification or not (event is InputEventKey):
		return
	var key_event: InputEventKey = event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return

	match key_event.keycode:
		KEY_ESCAPE:
			get_tree().quit()
		KEY_TAB:
			_toggle_debug_overlay()
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if _state == GameState.MENU:
				_start_new_run()
		KEY_P:
			if _state == GameState.PLAYING:
				_set_paused(true)
			elif _state == GameState.PAUSED:
				_set_paused(false)
		KEY_M:
			if _state == GameState.PAUSED or _state == GameState.CAUGHT:
				_enter_menu()
		KEY_L:
			var next_mode: String = "night" if _is_day_mode() else "day"
			_apply_time_of_day(next_mode, true)
			if _state == GameState.PLAYING:
				_show_toast(
					"DAYLIGHT MODE" if _is_day_mode() else "NIGHT MODE",
					COLOR_AMBER if _is_day_mode() else COLOR_CYAN
				)
		KEY_R:
			if _state != GameState.MENU:
				_start_new_run()


func _process(delta: float) -> void:
	_hud_pulse_time += delta
	_update_toast(delta)

	if _player == null or _primary_hunter == null:
		return

	match _state:
		GameState.MENU:
			_process_menu(delta)
		GameState.PLAYING:
			_process_playing(delta)
		GameState.PAUSED:
			_update_hud()
		GameState.STAGE_CLEAR:
			_process_stage_clear(delta)
		GameState.CAUGHT:
			_update_hud()

	if _debug_bfs_visible:
		_debug_refresh_accum += delta
		var sig: String = _build_debug_signature()
		if sig != _last_debug_signature or _debug_refresh_accum >= 0.35:
			_rebuild_debug_overlay()
			_debug_refresh_accum = 0.0


func _process_menu(delta: float) -> void:
	if _objective_mgr != null:
		_objective_mgr.update_objectives(delta, _player.global_position, _player.get_grid_cell(), [], true)
	if _hazard_mgr != null:
		_hazard_mgr.update_hazards(delta, _player.get_grid_cell(), [], [], true)
	if _ambient_audio != null:
		_ambient_audio.set_threat_level(0.08)
		_ambient_audio.set_storm_intensity(0.0)
		_ambient_audio.set_boost_intensity(0.0)


func _process_playing(delta: float) -> void:
	_survival_time += delta
	_stage_elapsed += delta
	_prune_invalid_flares()
	_tick_graze_cooldowns(delta)

	var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
	var player_cell: Vector2i = _player.get_grid_cell()
	var player_pos: Vector3 = _player.global_position
	var player_dir: Vector2i = _player.get_move_dir()
	if player_dir == Vector2i.ZERO:
		player_dir = _player.get_facing_dir()

	# Collect active hunter cells before objective and hazard updates.
	var hunter_cells: Array[Vector2i] = _collect_hunter_cells()
	var obj_cells: Array[Vector2i] = []
	if _objective_mgr != null:
		_objective_mgr.update_objectives(delta, player_pos, player_cell, hunter_cells, false)
		obj_cells = _objective_mgr.get_active_objective_cells()

	# Check mid-stage reinforcement on Storm Surge Stage 1.
	if (
		_stage == 1
		and preset.mid_stage1_reinforce
		and not _mid_stage_reinforced
		and _objective_mgr != null
	):
		var collected: int = _objective_mgr.get_collected_count()
		if collected >= MID_STAGE_REINFORCE_BEACONS or _stage_elapsed >= MID_STAGE_REINFORCE_TIME_SEC:
			_trigger_mid_stage_reinforcement(preset, player_cell)
			hunter_cells = _collect_hunter_cells()

	# Hazards & environmental modulation.
	if _hazard_mgr != null:
		_hazard_mgr.update_hazards(delta, player_cell, hunter_cells, obj_cells, false)
		_player.set_hazard_speed_scale(_hazard_mgr.get_player_speed_scale(player_pos))
		if _ambient_audio != null:
			_ambient_audio.set_storm_intensity(_hazard_mgr.get_storm_intensity())

	if _ambient_audio != null:
		_ambient_audio.set_boost_intensity(1.0 if _player.is_boosting() else 0.0)

	# Multi-hunter AI orchestration, threat tracking, graze reward, and catch detection.
	var base_hunter_tiles: float = _primary_hunter.move_speed_tiles
	var effective_speed: float = GameConfig.compute_hunter_speed(base_hunter_tiles, preset, _stage, _stage_elapsed)
	var min_hunter_dist: float = 9999.0
	var caught: bool = false

	for idx: int in range(_hunters.size()):
		var hunter: HunterBoat = _hunters[idx]
		if hunter == null or not is_instance_valid(hunter):
			continue

		hunter.set_effective_speed(effective_speed)
		var sibling_cells: Array[Vector2i] = _collect_sibling_hunter_cells(idx)
		hunter.set_hunt_context(player_cell, player_dir, obj_cells, _active_flares, sibling_cells)

		var h_cell: Vector2i = hunter.get_grid_cell()
		var h_dist: float = hunter.get_distance_to_world(player_pos)
		if h_dist < min_hunter_dist:
			min_hunter_dist = h_dist

		if h_cell == player_cell or h_dist < CATCH_DISTANCE_M:
			caught = true
			break

		if h_dist < GRAZE_DISTANCE_M and not _is_hunter_at_flare(h_cell):
			_try_award_graze(hunter)

	if _ambient_audio != null:
		var threat: float = 1.0 - clampf(min_hunter_dist / THREAT_MAX_DIST_M, 0.0, 1.0)
		_ambient_audio.set_threat_level(threat)

	if caught:
		_trigger_caught()

	_update_hud()


func _process_stage_clear(delta: float) -> void:
	_stage_clear_timer -= delta
	if _objective_mgr != null:
		_objective_mgr.update_objectives(delta, _player.global_position, _player.get_grid_cell(), [], true)
	if _hazard_mgr != null:
		_hazard_mgr.update_hazards(delta, _player.get_grid_cell(), [], [], true)
	_update_hud()

	if _stage_clear_timer <= 0.0:
		_advance_to_next_stage()


func _enter_menu() -> void:
	_state = GameState.MENU
	_stage = 1
	_score = 0
	_beacons_rescued_total = 0
	_survival_time = 0.0
	_stage_elapsed = 0.0
	_mid_stage_reinforced = false
	_graze_cooldowns.clear()
	_clear_flares()
	_clear_extra_hunters()
	TownMap.clear_blocked_cells()

	var target_district: String = TownMap.DEFAULT_DISTRICT if _tour_mode else _selected_district_id
	_apply_district_if_changed(target_district)

	if _objective_mgr != null:
		_objective_mgr.reset_all()
	if _hazard_mgr != null:
		_hazard_mgr.reset_all()

	_player.reset_to_start()
	_player.set_frozen(true)
	_primary_hunter.configure_role(HunterBoat.HunterRole.CHASER, TownMap.get_active_district().hunter_spawns[0])
	_primary_hunter.reset_to_start()
	_primary_hunter.set_frozen(true)
	_hunters = [_primary_hunter]

	if _ambient_audio != null:
		_ambient_audio.set_threat_level(0.08)
		_ambient_audio.set_storm_intensity(0.0)
		_ambient_audio.set_boost_intensity(0.0)

	_best_record = GameConfig.load_best_record(_difficulty_id)
	_hide_toast()
	_sync_menu_ui()
	_set_overlay_visibility()
	if _debug_bfs_visible:
		_rebuild_debug_overlay()


func _start_new_run() -> void:
	_state = GameState.PLAYING
	_stage = 1
	_score = 0
	_beacons_rescued_total = 0
	_survival_time = 0.0
	_stage_elapsed = 0.0
	_stage_clear_timer = 0.0
	_mid_stage_reinforced = false
	_graze_cooldowns.clear()
	_hide_toast()

	var start_district: String = TownMap.DEFAULT_DISTRICT if _tour_mode else _selected_district_id
	_apply_district_if_changed(start_district)

	var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
	_player.configure_abilities(preset.max_flares, preset.flare_recharge_sec)
	_player.reset_to_start()
	_player.set_frozen(false)
	_rebuild_flare_slot_widgets(preset.max_flares)

	_clear_flares()
	if _hazard_mgr != null:
		_hazard_mgr.reset_all()
		_hazard_mgr.configure_stage(preset.hazard_interval_sec, preset.max_simultaneous_floodgates, _stage)

	_spawn_stage_hunters(preset, _stage, false)

	if _objective_mgr != null:
		var quota: int = GameConfig.get_beacon_quota(preset, _stage)
		_objective_mgr.start_stage(_stage, quota, preset.combo_window_sec, _player.get_grid_cell(), _collect_hunter_cells())

	if _ambient_audio != null:
		_ambient_audio.set_threat_level(0.1)
		_ambient_audio.set_storm_intensity(0.0)
		_ambient_audio.set_boost_intensity(0.0)

	_set_overlay_visibility()
	_update_hud()
	if _debug_bfs_visible:
		_rebuild_debug_overlay()


func _advance_to_next_stage() -> void:
	_stage += 1
	_stage_elapsed = 0.0
	_mid_stage_reinforced = false
	_graze_cooldowns.clear()
	_clear_flares()

	if _tour_mode:
		var next_id: String = TownMap.get_next_district_id(TownMap.get_active_district_id())
		_apply_district_if_changed(next_id)

	var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
	_player.reset_to_start()
	_player.refill_abilities()
	_player.set_frozen(false)

	if _hazard_mgr != null:
		_hazard_mgr.reset_all()
		_hazard_mgr.configure_stage(preset.hazard_interval_sec, preset.max_simultaneous_floodgates, _stage)

	_spawn_stage_hunters(preset, _stage, false)

	if _objective_mgr != null:
		var quota: int = GameConfig.get_beacon_quota(preset, _stage)
		_objective_mgr.start_stage(_stage, quota, preset.combo_window_sec, _player.get_grid_cell(), _collect_hunter_cells())

	_state = GameState.PLAYING
	_set_overlay_visibility()
	var district_name: String = TownMap.get_active_district().display_name
	_show_toast("STAGE %d  •  %s" % [_stage, district_name.to_upper()], COLOR_EMERALD)
	_update_hud()
	if _debug_bfs_visible:
		_rebuild_debug_overlay()


func _set_paused(paused: bool) -> void:
	if _state != GameState.PLAYING and _state != GameState.PAUSED:
		return
	_state = GameState.PAUSED if paused else GameState.PLAYING
	if _player != null:
		_player.set_frozen(paused)
	for hunter: HunterBoat in _hunters:
		if hunter != null and is_instance_valid(hunter):
			hunter.set_frozen(paused)
	if _ambient_audio != null and paused:
		_ambient_audio.set_boost_intensity(0.0)
	_set_overlay_visibility()


func _trigger_caught() -> void:
	if _state == GameState.CAUGHT:
		return
	_state = GameState.CAUGHT

	var is_new_best: bool = GameConfig.save_best_record(_difficulty_id, _score, _stage, _survival_time)
	_best_record = GameConfig.load_best_record(_difficulty_id)

	if _player != null:
		_player.set_frozen(true)
	for hunter: HunterBoat in _hunters:
		if hunter != null and is_instance_valid(hunter):
			hunter.set_frozen(true)

	if _ambient_audio != null:
		_ambient_audio.set_threat_level(1.0)
		_ambient_audio.set_boost_intensity(0.0)
		_ambient_audio.play_caught_alarm()

	_hide_toast()

	if _new_best_badge != null:
		_new_best_badge.visible = is_new_best
	if _caught_score_value != null:
		_caught_score_value.text = "%d" % _score
	if _caught_stage_value != null:
		_caught_stage_value.text = "%d" % _stage
	if _caught_beacons_value != null:
		_caught_beacons_value.text = "%d" % _beacons_rescued_total
	if _caught_survival_value != null:
		_caught_survival_value.text = "%.1fs" % _survival_time
	if _caught_best_value != null:
		_caught_best_value.text = "%d  (Stage %d • %.1fs)" % [
			_best_record.score,
			maxi(1, _best_record.stage) if _best_record.stage > 0 else 0,
			_best_record.survival_sec,
		]

	_set_overlay_visibility()


func _apply_district_if_changed(district_id: String) -> void:
	var changed: bool = TownMap.get_active_district_id() != district_id
	TownMap.set_active_district(district_id)
	if changed:
		if _town_builder != null:
			_town_builder.rebuild_town()
		if _rain_ripples != null:
			_rain_ripples.refresh_water_cells()


func _preview_district_on_menu(district_id: String, is_tour: bool) -> void:
	_tour_mode = is_tour
	_selected_district_id = district_id
	var preview_id: String = TownMap.DEFAULT_DISTRICT if is_tour else district_id
	_apply_district_if_changed(preview_id)
	_player.reset_to_start()
	_player.set_frozen(true)
	_primary_hunter.configure_role(HunterBoat.HunterRole.CHASER, TownMap.get_active_district().hunter_spawns[0])
	_primary_hunter.reset_to_start()
	_primary_hunter.set_frozen(true)
	_sync_menu_ui()
	if _debug_bfs_visible:
		_rebuild_debug_overlay()


func _select_difficulty(difficulty_id: String) -> void:
	_difficulty_id = difficulty_id
	_best_record = GameConfig.load_best_record(_difficulty_id)
	_sync_menu_ui()


func _spawn_stage_hunters(
	preset: GameConfig.DifficultyPreset,
	stage: int,
	mid_stage_triggered: bool
) -> void:
	_clear_extra_hunters()
	var roles: Array[int] = GameConfig.get_stage_hunter_roles(preset, stage, mid_stage_triggered)
	var spawns: Array[Vector2i] = TownMap.get_active_district().hunter_spawns
	var effective_speed: float = GameConfig.compute_hunter_speed(_primary_hunter.move_speed_tiles, preset, stage, _stage_elapsed)

	_hunters.clear()
	for i: int in range(roles.size()):
		var role_enum: HunterBoat.HunterRole = roles[i] as HunterBoat.HunterRole
		var spawn_cell: Vector2i = spawns[i % spawns.size()]
		var hunter_node: HunterBoat = _primary_hunter
		if i > 0:
			hunter_node = _create_extra_hunter("Hunter_%d_%s" % [i, _role_id_to_short(role_enum)])
		hunter_node.configure_role(role_enum, spawn_cell)
		hunter_node.set_effective_speed(effective_speed)
		hunter_node.reset_to_start()
		hunter_node.set_frozen(false)
		_hunters.append(hunter_node)


func _trigger_mid_stage_reinforcement(
	preset: GameConfig.DifficultyPreset,
	player_cell: Vector2i
) -> void:
	_mid_stage_reinforced = true
	var roles: Array[int] = GameConfig.get_stage_hunter_roles(preset, _stage, true)
	if roles.size() <= _hunters.size():
		return

	var new_role: HunterBoat.HunterRole = roles[_hunters.size()] as HunterBoat.HunterRole
	var spawn_cell: Vector2i = _pick_distant_hunter_spawn(player_cell)
	var extra_hunter: HunterBoat = _create_extra_hunter("Hunter_Reinforce_%s" % _role_id_to_short(new_role))
	var effective_speed: float = GameConfig.compute_hunter_speed(_primary_hunter.move_speed_tiles, preset, _stage, _stage_elapsed)
	extra_hunter.configure_role(new_role, spawn_cell)
	extra_hunter.set_effective_speed(effective_speed)
	extra_hunter.reset_to_start()
	extra_hunter.set_frozen(false)
	_hunters.append(extra_hunter)

	_show_toast("%s ENTERED THE CANALS!" % extra_hunter.get_role_name(), extra_hunter.get_role_color())


func _create_extra_hunter(node_name: String) -> HunterBoat:
	var hunter: HunterBoat = HUNTER_SCRIPT.new() as HunterBoat
	hunter.name = node_name
	if _hunters_root != null:
		_hunters_root.add_child(hunter)
	else:
		add_child(hunter)
	hunter.set_day_mode(_is_day_mode())
	return hunter


func _pick_distant_hunter_spawn(player_cell: Vector2i) -> Vector2i:
	var spawns: Array[Vector2i] = TownMap.get_active_district().hunter_spawns
	var dists: Dictionary = TownMap.compute_bfs_distances(player_cell, true)
	var occupied: Array[Vector2i] = _collect_hunter_cells()

	var best_cell: Vector2i = spawns[spawns.size() - 1]
	var best_dist: int = -1
	var qualified: Array[Vector2i] = []

	for candidate: Vector2i in spawns:
		if not dists.has(candidate):
			continue
		var d: int = int(dists[candidate])
		if d > best_dist and not occupied.has(candidate):
			best_dist = d
			best_cell = candidate
		if d >= REINFORCE_MIN_BFS_STEPS and not occupied.has(candidate):
			qualified.append(candidate)

	if not qualified.is_empty():
		return qualified[0]
	return best_cell


func _clear_extra_hunters() -> void:
	if _hunters_root != null:
		for child: Node in _hunters_root.get_children():
			_hunters_root.remove_child(child)
			child.queue_free()
	_hunters.clear()
	if _primary_hunter != null:
		_hunters.append(_primary_hunter)


func _clear_flares() -> void:
	_active_flares.clear()
	if _flares_root != null:
		for child: Node in _flares_root.get_children():
			_flares_root.remove_child(child)
			child.queue_free()


func _prune_invalid_flares() -> void:
	var idx: int = _active_flares.size() - 1
	while idx >= 0:
		var flare: DecoyFlare = _active_flares[idx]
		if flare == null or not is_instance_valid(flare) or flare.remaining_time <= 0.0:
			_active_flares.remove_at(idx)
		idx -= 1


func _collect_hunter_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for hunter: HunterBoat in _hunters:
		if hunter != null and is_instance_valid(hunter):
			cells.append(hunter.get_grid_cell())
	return cells


func _collect_sibling_hunter_cells(skip_index: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for i: int in range(_hunters.size()):
		if i == skip_index:
			continue
		var sibling: HunterBoat = _hunters[i]
		if sibling == null or not is_instance_valid(sibling):
			continue
		var sc: Vector2i = sibling.get_grid_cell()
		if not cells.has(sc):
			cells.append(sc)
		var planned: Array[Vector2i] = sibling.get_planned_path()
		if planned.size() >= 2:
			var next_c: Vector2i = planned[1]
			if not cells.has(next_c):
				cells.append(next_c)
	return cells


func _is_hunter_at_flare(hunter_cell: Vector2i) -> bool:
	for flare: DecoyFlare in _active_flares:
		if flare != null and is_instance_valid(flare) and flare.grid_cell == hunter_cell:
			return true
	return false


func _tick_graze_cooldowns(delta: float) -> void:
	var expired_keys: Array[int] = []
	for key: Variant in _graze_cooldowns.keys():
		var h_id: int = int(key)
		var remaining: float = float(_graze_cooldowns[key]) - delta
		if remaining <= 0.0:
			expired_keys.append(h_id)
		else:
			_graze_cooldowns[key] = remaining
	for h_id: int in expired_keys:
		_graze_cooldowns.erase(h_id)


func _try_award_graze(hunter: HunterBoat) -> void:
	var h_id: int = hunter.get_instance_id()
	if _graze_cooldowns.has(h_id):
		return
	_graze_cooldowns[h_id] = GRAZE_COOLDOWN_SEC
	var combo_mult: int = maxi(1, _objective_mgr.get_combo() if _objective_mgr != null else 1)
	var bonus: int = 50 * combo_mult
	_score += bonus
	if _player != null:
		_player.add_boost_fuel(GRAZE_BOOST_REWARD)
	if _ambient_audio != null:
		_ambient_audio.play_graze_whoosh()
	_show_toast("CLOSE CALL  +%d" % bonus, COLOR_AMBER)


func _on_flare_requested(cell: Vector2i, world_pos: Vector3) -> void:
	if _state != GameState.PLAYING and not _running_verification:
		return
	var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
	var flare: DecoyFlare = _spawn_decoy_flare(cell, world_pos, preset.flare_burn_sec, FLARE_LURE_RADIUS_STEPS)
	if flare != null and _ambient_audio != null:
		_ambient_audio.play_flare_pop()


func _spawn_decoy_flare(
	cell: Vector2i,
	world_pos: Vector3,
	burn_duration: float,
	lure_steps: int
) -> DecoyFlare:
	var flare: DecoyFlare = DecoyFlare.new()
	if _flares_root != null:
		_flares_root.add_child(flare)
	else:
		add_child(flare)
	flare.setup(cell, world_pos, burn_duration, lure_steps)
	flare.expired.connect(_on_flare_expired)
	_active_flares.append(flare)
	return flare


func _on_flare_expired(flare: DecoyFlare) -> void:
	_active_flares.erase(flare)


func _on_boost_state_changed(active: bool) -> void:
	if _ambient_audio != null:
		_ambient_audio.set_boost_intensity(1.0 if active else 0.0)


func _on_beacon_collected(
	score_delta: int,
	combo: int,
	_collected: int,
	_quota: int,
	_world_pos: Vector3
) -> void:
	_score += score_delta
	_beacons_rescued_total += 1
	if _player != null:
		_player.add_boost_fuel(BEACON_BOOST_REWARD)
	if _ambient_audio != null:
		_ambient_audio.play_beacon_chime(combo)
	_show_toast("+%d   COMBO x%d" % [score_delta, combo], COLOR_CYAN)


func _on_extraction_opened(_dock_cell: Vector2i) -> void:
	if _ambient_audio != null:
		_ambient_audio.play_extraction_horn()
	_show_toast("EXTRACTION DOCK OPEN!", COLOR_EMERALD)


func _on_extraction_reached() -> void:
	if _state != GameState.PLAYING:
		return
	_state = GameState.STAGE_CLEAR
	_stage_clear_timer = STAGE_CLEAR_DURATION_SEC
	var bonus: int = 300 * _stage
	_score += bonus

	if _player != null:
		_player.set_frozen(true)
	for hunter: HunterBoat in _hunters:
		if hunter != null and is_instance_valid(hunter):
			hunter.set_frozen(true)

	if _ambient_audio != null:
		_ambient_audio.set_boost_intensity(0.0)
		_ambient_audio.play_stage_clear()

	var next_district_name: String = TownMap.get_active_district().display_name
	if _tour_mode:
		var next_id: String = TownMap.get_next_district_id(TownMap.get_active_district_id())
		next_district_name = TownMap.get_district(next_id).display_name

	if _stage_clear_title != null:
		_stage_clear_title.text = "STAGE %d CLEARED" % _stage
	if _stage_clear_bonus != null:
		_stage_clear_bonus.text = "+%d BONUS" % bonus
	if _stage_clear_next != null:
		_stage_clear_next.text = "Next: Stage %d  •  %s" % [_stage + 1, next_district_name]

	_set_overlay_visibility()
	_update_hud()


func _on_combo_changed(combo: int, time_ratio: float) -> void:
	if _combo_label != null:
		if combo > 0:
			_combo_label.text = "COMBO x%d" % combo
			_combo_label.add_theme_color_override("font_color", COLOR_AMBER if combo >= 3 else COLOR_CYAN)
		else:
			_combo_label.text = "COMBO —"
			_combo_label.add_theme_color_override("font_color", COLOR_SLATE_DIM)
	if _combo_bar != null:
		_combo_bar.value = time_ratio
	if _combo_fill_style != null:
		_combo_fill_style.bg_color = COLOR_AMBER if combo >= 3 else COLOR_CYAN


func _on_hazard_announced(banner_text: String, accent_color: Color) -> void:
	_show_toast(banner_text, accent_color)


func _on_lightning_flashed() -> void:
	if _ambient_audio != null:
		_ambient_audio.play_thunder()


func _show_toast(text: String, accent: Color) -> void:
	if _toast_panel == null or _toast_label == null:
		return
	_toast_label.text = text
	_toast_label.add_theme_color_override("font_color", accent.lightened(0.28))
	if _toast_style != null:
		_toast_style.border_color = Color(accent.r, accent.g, accent.b, 0.85)
	_toast_panel.modulate = Color(1.0, 1.0, 1.0, 1.0)
	_toast_panel.visible = true
	_toast_timer = TOAST_DURATION_SEC


func _hide_toast() -> void:
	_toast_timer = 0.0
	if _toast_panel != null:
		_toast_panel.visible = false
		_toast_panel.modulate = Color(1.0, 1.0, 1.0, 1.0)


func _update_toast(delta: float) -> void:
	if _toast_timer <= 0.0 or _toast_panel == null:
		return
	_toast_timer -= delta
	if _toast_timer <= 0.0:
		_hide_toast()
	elif _toast_timer < TOAST_FADE_SEC:
		_toast_panel.modulate.a = clampf(_toast_timer / TOAST_FADE_SEC, 0.0, 1.0)


func _set_overlay_visibility() -> void:
	var in_menu: bool = _state == GameState.MENU
	if _menu_panel != null:
		_menu_panel.visible = in_menu
	if _top_hud != null:
		_top_hud.visible = not in_menu
	if _tactical_panel != null:
		_tactical_panel.visible = not in_menu
	if _pause_panel != null:
		_pause_panel.visible = _state == GameState.PAUSED
	if _stage_clear_panel != null:
		_stage_clear_panel.visible = _state == GameState.STAGE_CLEAR
	if _caught_panel != null:
		_caught_panel.visible = _state == GameState.CAUGHT


func _sync_menu_ui() -> void:
	var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
	if _diff_desc_label != null:
		_diff_desc_label.text = preset.subtitle

	_apply_toggle_button_style(_btn_diff_calm, _difficulty_id == "calm")
	_apply_toggle_button_style(_btn_diff_storm, _difficulty_id == "storm")
	_apply_toggle_button_style(_btn_diff_abyssal, _difficulty_id == "abyssal")

	_apply_toggle_button_style(_btn_dist_classic, not _tour_mode and _selected_district_id == "classic")
	_apply_toggle_button_style(_btn_dist_harbor, not _tour_mode and _selected_district_id == "harbor")
	_apply_toggle_button_style(_btn_dist_market, not _tour_mode and _selected_district_id == "market")
	_apply_toggle_button_style(_btn_dist_tour, _tour_mode)

	_apply_toggle_button_style(_btn_time_night, not _is_day_mode())
	_apply_toggle_button_style(_btn_time_day, _is_day_mode())

	if _btn_pause_time != null:
		_btn_pause_time.text = "Lighting: %s  (L)" % ("Day" if _is_day_mode() else "Night")

	if _best_record_label != null:
		var stage_str: String = "%d" % _best_record.stage if _best_record.stage > 0 else "—"
		_best_record_label.text = "BEST RECORD (%s)  •  Score %d  •  Stage %s  •  %.1fs" % [
			preset.display_name.to_upper(),
			_best_record.score,
			stage_str,
			_best_record.survival_sec,
		]


func _apply_toggle_button_style(btn: Button, selected: bool) -> void:
	if btn == null:
		return
	var style: StyleBoxFlat = _btn_active_style if selected else _btn_inactive_style
	btn.add_theme_stylebox_override("normal", style)
	btn.add_theme_stylebox_override("hover", style)
	btn.add_theme_stylebox_override("pressed", style)
	btn.add_theme_color_override("font_color", Color(1.0, 0.90, 0.56, 1.0) if selected else Color(0.80, 0.88, 0.96, 0.88))


func _rebuild_flare_slot_widgets(max_flares: int) -> void:
	if _flare_slots_hbox == null:
		return
	for child: Node in _flare_slots_hbox.get_children():
		_flare_slots_hbox.remove_child(child)
		child.queue_free()
	_flare_slot_panels.clear()

	for _i: int in range(maxi(0, max_flares)):
		var slot: Panel = Panel.new()
		slot.custom_minimum_size = Vector2(28, 12)
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_theme_stylebox_override("panel", _flare_slot_active_style)
		_flare_slots_hbox.add_child(slot)
		_flare_slot_panels.append(slot)


func _update_hud() -> void:
	if _stage_label != null:
		_stage_label.text = "STAGE %d" % _stage
	if _timer_label != null:
		_timer_label.text = "%.1fs" % _survival_time
	if _score_label != null:
		_score_label.text = "%d" % _score

	if _objective_mgr != null and _objective_label != null:
		if _objective_mgr.is_extraction_open():
			var pulse: float = 0.72 + 0.28 * sin(_hud_pulse_time * 6.5)
			_objective_label.text = "EXTRACTION OPEN"
			_objective_label.add_theme_color_override("font_color", Color(COLOR_EMERALD.r, COLOR_EMERALD.g, COLOR_EMERALD.b, pulse))
			if _objective_pill_style != null:
				_objective_pill_style.border_color = Color(COLOR_EMERALD.r, COLOR_EMERALD.g, COLOR_EMERALD.b, 0.85)
		else:
			_objective_label.text = "BEACONS  %d / %d" % [_objective_mgr.get_collected_count(), _objective_mgr.get_quota()]
			_objective_label.add_theme_color_override("font_color", Color(0.88, 0.96, 1.0, 0.98))
			if _objective_pill_style != null:
				_objective_pill_style.border_color = Color(0.32, 0.76, 0.92, 0.48)

	if _mode_badge_label != null:
		var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
		var dist_name: String = TownMap.get_active_district().display_name.to_upper()
		var tour_tag: String = " (TOUR)" if _tour_mode else ""
		var tod_tag: String = "DAY" if _is_day_mode() else "NIGHT"
		_mode_badge_label.text = "%s  •  %s%s  •  %s" % [preset.display_name.to_upper(), dist_name, tour_tag, tod_tag]

	if _player != null:
		if _boost_bar != null:
			_boost_bar.value = _player.get_boost_fuel_ratio()
		if _boost_fill_style != null:
			_boost_fill_style.bg_color = Color(1.0, 0.90, 0.50, 1.0) if _player.is_boosting() else COLOR_AMBER
		var charges: int = _player.get_flare_charges()
		var max_charges: int = _player.get_max_flare_charges()
		if _flare_slot_panels.size() != max_charges:
			_rebuild_flare_slot_widgets(max_charges)
		for i: int in range(_flare_slot_panels.size()):
			var slot: Panel = _flare_slot_panels[i]
			slot.add_theme_stylebox_override("panel", _flare_slot_active_style if i < charges else _flare_slot_empty_style)
		if _flare_recharge_bar != null:
			_flare_recharge_bar.value = _player.get_flare_recharge_progress()


func _setup_debug_overlay() -> void:
	if _debug_overlay == null:
		return

	var overlay_mat: StandardMaterial3D = StandardMaterial3D.new()
	overlay_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	overlay_mat.vertex_color_use_as_albedo = true
	overlay_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	overlay_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	overlay_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED

	_debug_wave_mesh = ImmediateMesh.new()
	_debug_wave_mesh_inst = MeshInstance3D.new()
	_debug_wave_mesh_inst.name = "BFSFloodWave"
	_debug_wave_mesh_inst.mesh = _debug_wave_mesh
	_debug_wave_mesh_inst.material_override = overlay_mat
	_debug_wave_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_debug_overlay.add_child(_debug_wave_mesh_inst)

	_debug_blocked_mesh = ImmediateMesh.new()
	_debug_blocked_mesh_inst = MeshInstance3D.new()
	_debug_blocked_mesh_inst.name = "BlockedHazardCells"
	_debug_blocked_mesh_inst.mesh = _debug_blocked_mesh
	_debug_blocked_mesh_inst.material_override = overlay_mat
	_debug_blocked_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_debug_overlay.add_child(_debug_blocked_mesh_inst)

	_debug_path_mesh = ImmediateMesh.new()
	_debug_path_mesh_inst = MeshInstance3D.new()
	_debug_path_mesh_inst.name = "HunterPursuitDots"
	_debug_path_mesh_inst.mesh = _debug_path_mesh
	_debug_path_mesh_inst.material_override = overlay_mat
	_debug_path_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_debug_overlay.add_child(_debug_path_mesh_inst)

	_debug_overlay.visible = false


func _toggle_debug_overlay() -> void:
	_debug_bfs_visible = not _debug_bfs_visible
	if _debug_overlay != null:
		_debug_overlay.visible = _debug_bfs_visible
	if _debug_bfs_visible:
		_rebuild_debug_overlay()


func _build_debug_signature() -> String:
	var parts: Array[String] = [TownMap.get_active_district_id()]
	if _player != null:
		var pc: Vector2i = _player.get_grid_cell()
		parts.append("P:%d,%d" % [pc.x, pc.y])
	for h: HunterBoat in _hunters:
		if h != null and is_instance_valid(h):
			var hc: Vector2i = h.get_grid_cell()
			parts.append("H:%d,%d,%d" % [int(h.get_role()), hc.x, hc.y])
	for bc: Vector2i in TownMap.get_blocked_cells():
		parts.append("B:%d,%d" % [bc.x, bc.y])
	return "|".join(parts)


func _rebuild_debug_overlay() -> void:
	if _debug_wave_mesh == null or _debug_path_mesh == null or _debug_blocked_mesh == null or _player == null:
		return

	_last_debug_signature = _build_debug_signature()
	_debug_wave_mesh.clear_surfaces()
	_debug_path_mesh.clear_surfaces()
	_debug_blocked_mesh.clear_surfaces()

	var player_cell: Vector2i = _player.get_grid_cell()
	var came_from: Dictionary = TownMap.flood_bfs_navigable(player_cell)
	if came_from.is_empty():
		came_from = TownMap.flood_bfs(player_cell)
	var keys: Array = came_from.keys()
	var total: int = maxi(1, keys.size())
	var half_tile: float = TownMap.TILE_SIZE * 0.44

	if not keys.is_empty():
		_debug_wave_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for i: int in range(keys.size()):
			var cell: Vector2i = keys[i] as Vector2i
			var center: Vector3 = TownMap.grid_to_world(cell, DEBUG_OVERLAY_Y)
			var g_val: float = maxf(0.24, 0.78 - (float(i) / float(total)) * 0.56)
			var tile_col: Color = Color(0.08, g_val, 0.72, 0.30)
			_add_quad(_debug_wave_mesh, center, half_tile, tile_col)
		_debug_wave_mesh.surface_end()

	# Translucent amber quads on all dynamically blocked hazard cells.
	var blocked_cells: Array[Vector2i] = TownMap.get_blocked_cells()
	if not blocked_cells.is_empty():
		var blocked_col: Color = Color(1.0, 0.66, 0.16, 0.48)
		_debug_blocked_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for b_cell: Vector2i in blocked_cells:
			var b_center: Vector3 = TownMap.grid_to_world(b_cell, DEBUG_OVERLAY_Y + 0.01)
			_add_quad(_debug_blocked_mesh, b_center, half_tile, blocked_col)
		_debug_blocked_mesh.surface_end()

	# Distinct color-coded pursuit dots for every active hunter.
	var has_dots: bool = false
	for hunter: HunterBoat in _hunters:
		if hunter == null or not is_instance_valid(hunter):
			continue
		var path: Array[Vector2i] = hunter.get_planned_path()
		if path.is_empty():
			path = TownMap.trace_path(hunter.get_grid_cell(), came_from)
		if not path.is_empty():
			has_dots = true
			break

	if has_dots:
		const SEGMENTS: int = 12
		_debug_path_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for h_idx: int in range(_hunters.size()):
			var hunter: HunterBoat = _hunters[h_idx]
			if hunter == null or not is_instance_valid(hunter):
				continue
			var path: Array[Vector2i] = hunter.get_planned_path()
			if path.is_empty():
				path = TownMap.trace_path(hunter.get_grid_cell(), came_from)
			if path.is_empty():
				continue
			var role_col: Color = hunter.get_role_color()
			var dot_col: Color = Color(role_col.r, role_col.g, role_col.b, 0.88)
			var dot_radius: float = maxf(0.16, 0.24 - float(h_idx) * 0.025)
			var dot_y: float = DEBUG_OVERLAY_Y + 0.018 + float(h_idx) * 0.004
			for cell: Vector2i in path:
				var center: Vector3 = TownMap.grid_to_world(cell, dot_y)
				for s: int in range(SEGMENTS):
					var a0: float = (float(s) / float(SEGMENTS)) * TAU
					var a1: float = (float(s + 1) / float(SEGMENTS)) * TAU
					_debug_path_mesh.surface_set_color(dot_col)
					_debug_path_mesh.surface_add_vertex(center)
					_debug_path_mesh.surface_set_color(dot_col)
					_debug_path_mesh.surface_add_vertex(center + Vector3(cos(a0) * dot_radius, 0.0, sin(a0) * dot_radius))
					_debug_path_mesh.surface_set_color(dot_col)
					_debug_path_mesh.surface_add_vertex(center + Vector3(cos(a1) * dot_radius, 0.0, sin(a1) * dot_radius))
		_debug_path_mesh.surface_end()


func _add_quad(mesh: ImmediateMesh, center: Vector3, half_size: float, color: Color) -> void:
	var p0: Vector3 = center + Vector3(-half_size, 0.0, -half_size)
	var p1: Vector3 = center + Vector3(half_size, 0.0, -half_size)
	var p2: Vector3 = center + Vector3(half_size, 0.0, half_size)
	var p3: Vector3 = center + Vector3(-half_size, 0.0, half_size)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(p0)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(p1)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(p2)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(p0)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(p2)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(p3)


func _role_id_to_short(role: HunterBoat.HunterRole) -> String:
	match role:
		HunterBoat.HunterRole.INTERCEPTOR:
			return "Interceptor"
		HunterBoat.HunterRole.STALKER:
			return "Stalker"
		_:
			return "Chaser"


func _cache_nodes() -> void:
	_player = get_node_or_null("PlayerBoat") as PlayerBoat
	_primary_hunter = get_node_or_null("HunterBoat") as HunterBoat
	_hunters_root = get_node_or_null("Hunters") as Node3D
	_flares_root = get_node_or_null("Flares") as Node3D
	_town_builder = get_node_or_null("TownBuilder") as TownBuilder
	_rain_ripples = get_node_or_null("RainRipples") as RainRipples
	_world_env = get_node_or_null("WorldEnvironment") as WorldEnvironment
	_water_plane = get_node_or_null("WaterPlane") as MeshInstance3D
	_rain_rect = get_node_or_null("RainCanvas/RainRect") as ColorRect
	_moon_light = get_node_or_null("MoonLight") as DirectionalLight3D
	_objective_mgr = get_node_or_null("ObjectiveManager") as ObjectiveManager
	_hazard_mgr = get_node_or_null("HazardManager") as HazardManager
	_ambient_audio = get_node_or_null("AmbientAudio") as AmbientAudio
	_debug_overlay = get_node_or_null("DebugOverlay3D") as Node3D
	_camera = get_node_or_null("Camera3D") as Camera3D

	_top_hud = get_node_or_null("HUDCanvas/TopHUD") as Control
	_stage_label = get_node_or_null("HUDCanvas/TopHUD/TopLeftPanel/TopLeftVBox/StageTimerRow/StageLabel") as Label
	_timer_label = get_node_or_null("HUDCanvas/TopHUD/TopLeftPanel/TopLeftVBox/StageTimerRow/TimerLabel") as Label
	_score_label = get_node_or_null("HUDCanvas/TopHUD/TopLeftPanel/TopLeftVBox/ScoreLabel") as Label
	_combo_label = get_node_or_null("HUDCanvas/TopHUD/TopLeftPanel/TopLeftVBox/ComboRow/ComboLabel") as Label
	_combo_bar = get_node_or_null("HUDCanvas/TopHUD/TopLeftPanel/TopLeftVBox/ComboRow/ComboBar") as ProgressBar
	_objective_panel = get_node_or_null("HUDCanvas/TopHUD/TopCenterVBox/ObjectivePanel") as PanelContainer
	_objective_label = get_node_or_null("HUDCanvas/TopHUD/TopCenterVBox/ObjectivePanel/ObjectiveLabel") as Label
	_toast_panel = get_node_or_null("HUDCanvas/TopHUD/TopCenterVBox/ToastPanel") as PanelContainer
	_toast_label = get_node_or_null("HUDCanvas/TopHUD/TopCenterVBox/ToastPanel/ToastLabel") as Label
	_mode_badge_label = get_node_or_null("HUDCanvas/TopHUD/TopRightPanel/TopRightVBox/ModeBadgeLabel") as Label

	_tactical_panel = get_node_or_null("HUDCanvas/TacticalPanel") as PanelContainer
	_boost_bar = get_node_or_null("HUDCanvas/TacticalPanel/TacticalVBox/BoostBar") as ProgressBar
	_flare_slots_hbox = get_node_or_null("HUDCanvas/TacticalPanel/TacticalVBox/FlareHeader/FlareSlotsHBox") as HBoxContainer
	_flare_recharge_bar = get_node_or_null("HUDCanvas/TacticalPanel/TacticalVBox/FlareRechargeBar") as ProgressBar

	_menu_panel = get_node_or_null("HUDCanvas/MenuPanel") as PanelContainer
	_btn_diff_calm = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DifficultyRow/BtnDiffCalm") as Button
	_btn_diff_storm = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DifficultyRow/BtnDiffStorm") as Button
	_btn_diff_abyssal = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DifficultyRow/BtnDiffAbyssal") as Button
	_diff_desc_label = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DifficultyDescLabel") as Label
	_btn_dist_classic = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DistrictRow/BtnDistClassic") as Button
	_btn_dist_harbor = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DistrictRow/BtnDistHarbor") as Button
	_btn_dist_market = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DistrictRow/BtnDistMarket") as Button
	_btn_dist_tour = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/DistrictRow/BtnDistTour") as Button
	_btn_time_night = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/TimeOfDayRow/BtnTimeNight") as Button
	_btn_time_day = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/TimeOfDayRow/BtnTimeDay") as Button
	_best_record_label = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/BestRecordPanel/BestRecordLabel") as Label
	_launch_button = get_node_or_null("HUDCanvas/MenuPanel/MenuVBox/LaunchButton") as Button

	_pause_panel = get_node_or_null("HUDCanvas/PausePanel") as PanelContainer
	_btn_pause_resume = get_node_or_null("HUDCanvas/PausePanel/PauseVBox/BtnPauseResume") as Button
	_btn_pause_restart = get_node_or_null("HUDCanvas/PausePanel/PauseVBox/BtnPauseRestart") as Button
	_btn_pause_time = get_node_or_null("HUDCanvas/PausePanel/PauseVBox/BtnPauseTime") as Button
	_btn_pause_menu = get_node_or_null("HUDCanvas/PausePanel/PauseVBox/BtnPauseMenu") as Button
	_btn_pause_quit = get_node_or_null("HUDCanvas/PausePanel/PauseVBox/BtnPauseQuit") as Button

	_stage_clear_panel = get_node_or_null("HUDCanvas/StageClearPanel") as PanelContainer
	_stage_clear_title = get_node_or_null("HUDCanvas/StageClearPanel/StageClearVBox/StageClearTitle") as Label
	_stage_clear_bonus = get_node_or_null("HUDCanvas/StageClearPanel/StageClearVBox/StageClearBonus") as Label
	_stage_clear_next = get_node_or_null("HUDCanvas/StageClearPanel/StageClearVBox/StageClearNext") as Label

	_caught_panel = get_node_or_null("HUDCanvas/CaughtPanel") as PanelContainer
	_new_best_badge = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/NewBestBadge") as PanelContainer
	_caught_score_value = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtStatsPanel/CaughtStatsGrid/CaughtScoreValue") as Label
	_caught_stage_value = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtStatsPanel/CaughtStatsGrid/CaughtStageValue") as Label
	_caught_beacons_value = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtStatsPanel/CaughtStatsGrid/CaughtBeaconsValue") as Label
	_caught_survival_value = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtStatsPanel/CaughtStatsGrid/CaughtSurvivalValue") as Label
	_caught_best_value = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtStatsPanel/CaughtStatsGrid/CaughtBestValue") as Label
	_btn_caught_retry = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtButtonsRow/BtnCaughtRetry") as Button
	_btn_caught_menu = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtButtonsRow/BtnCaughtMenu") as Button
	_btn_caught_bfs = get_node_or_null("HUDCanvas/CaughtPanel/CaughtVBox/CaughtButtonsRow/BtnCaughtBFS") as Button


func _create_ui_styles() -> void:
	_btn_active_style = StyleBoxFlat.new()
	_btn_active_style.bg_color = Color(0.14, 0.24, 0.38, 0.96)
	_btn_active_style.border_color = Color(1.0, 0.78, 0.34, 0.92)
	_btn_active_style.set_border_width_all(2)
	_btn_active_style.set_corner_radius_all(6)

	_btn_inactive_style = StyleBoxFlat.new()
	_btn_inactive_style.bg_color = Color(0.055, 0.095, 0.165, 0.85)
	_btn_inactive_style.border_color = Color(0.36, 0.50, 0.68, 0.38)
	_btn_inactive_style.set_border_width_all(1)
	_btn_inactive_style.set_corner_radius_all(6)

	_btn_launch_normal_style = StyleBoxFlat.new()
	_btn_launch_normal_style.bg_color = Color(0.86, 0.58, 0.16, 0.96)
	_btn_launch_normal_style.border_color = Color(1.0, 0.84, 0.44, 0.96)
	_btn_launch_normal_style.set_border_width_all(1)
	_btn_launch_normal_style.set_corner_radius_all(8)
	_btn_launch_normal_style.shadow_color = Color(1.0, 0.68, 0.18, 0.35)
	_btn_launch_normal_style.shadow_size = 10

	_btn_launch_hover_style = _btn_launch_normal_style.duplicate() as StyleBoxFlat
	_btn_launch_hover_style.bg_color = Color(0.96, 0.68, 0.22, 1.0)

	if _launch_button != null:
		_launch_button.add_theme_stylebox_override("normal", _btn_launch_normal_style)
		_launch_button.add_theme_stylebox_override("hover", _btn_launch_hover_style)
		_launch_button.add_theme_stylebox_override("pressed", _btn_launch_normal_style)
		_launch_button.add_theme_color_override("font_color", Color(0.05, 0.06, 0.09, 1.0))

	_flare_slot_active_style = StyleBoxFlat.new()
	_flare_slot_active_style.bg_color = COLOR_FLARE_ORANGE
	_flare_slot_active_style.border_color = Color(1.0, 0.78, 0.52, 0.95)
	_flare_slot_active_style.set_border_width_all(1)
	_flare_slot_active_style.set_corner_radius_all(4)

	_flare_slot_empty_style = StyleBoxFlat.new()
	_flare_slot_empty_style.bg_color = Color(0.10, 0.13, 0.20, 0.72)
	_flare_slot_empty_style.border_color = Color(0.36, 0.44, 0.56, 0.40)
	_flare_slot_empty_style.set_border_width_all(1)
	_flare_slot_empty_style.set_corner_radius_all(4)

	if _toast_panel != null:
		var base_toast: StyleBox = _toast_panel.get_theme_stylebox("panel")
		if base_toast is StyleBoxFlat:
			_toast_style = (base_toast as StyleBoxFlat).duplicate() as StyleBoxFlat
			_toast_panel.add_theme_stylebox_override("panel", _toast_style)

	if _objective_panel != null:
		var base_pill: StyleBox = _objective_panel.get_theme_stylebox("panel")
		if base_pill is StyleBoxFlat:
			_objective_pill_style = (base_pill as StyleBoxFlat).duplicate() as StyleBoxFlat
			_objective_panel.add_theme_stylebox_override("panel", _objective_pill_style)

	if _boost_bar != null:
		var base_boost: StyleBox = _boost_bar.get_theme_stylebox("fill")
		if base_boost is StyleBoxFlat:
			_boost_fill_style = (base_boost as StyleBoxFlat).duplicate() as StyleBoxFlat
			_boost_bar.add_theme_stylebox_override("fill", _boost_fill_style)

	if _combo_bar != null:
		var base_combo: StyleBox = _combo_bar.get_theme_stylebox("fill")
		if base_combo is StyleBoxFlat:
			_combo_fill_style = (base_combo as StyleBoxFlat).duplicate() as StyleBoxFlat
			_combo_bar.add_theme_stylebox_override("fill", _combo_fill_style)


func _connect_gameplay_signals() -> void:
	if _player != null:
		_player.flare_requested.connect(_on_flare_requested)
		_player.boost_state_changed.connect(_on_boost_state_changed)
	if _objective_mgr != null:
		_objective_mgr.beacon_collected.connect(_on_beacon_collected)
		_objective_mgr.extraction_opened.connect(_on_extraction_opened)
		_objective_mgr.extraction_reached.connect(_on_extraction_reached)
		_objective_mgr.combo_changed.connect(_on_combo_changed)
	if _hazard_mgr != null:
		_hazard_mgr.hazard_announced.connect(_on_hazard_announced)
		_hazard_mgr.lightning_flashed.connect(_on_lightning_flashed)


func _connect_ui_signals() -> void:
	if _btn_diff_calm != null:
		_btn_diff_calm.pressed.connect(func() -> void: _select_difficulty("calm"))
	if _btn_diff_storm != null:
		_btn_diff_storm.pressed.connect(func() -> void: _select_difficulty("storm"))
	if _btn_diff_abyssal != null:
		_btn_diff_abyssal.pressed.connect(func() -> void: _select_difficulty("abyssal"))

	if _btn_dist_classic != null:
		_btn_dist_classic.pressed.connect(func() -> void: _preview_district_on_menu("classic", false))
	if _btn_dist_harbor != null:
		_btn_dist_harbor.pressed.connect(func() -> void: _preview_district_on_menu("harbor", false))
	if _btn_dist_market != null:
		_btn_dist_market.pressed.connect(func() -> void: _preview_district_on_menu("market", false))
	if _btn_dist_tour != null:
		_btn_dist_tour.pressed.connect(func() -> void: _preview_district_on_menu(TownMap.DEFAULT_DISTRICT, true))

	if _btn_time_night != null:
		_btn_time_night.pressed.connect(func() -> void: _apply_time_of_day("night", true))
	if _btn_time_day != null:
		_btn_time_day.pressed.connect(func() -> void: _apply_time_of_day("day", true))

	if _launch_button != null:
		_launch_button.pressed.connect(_start_new_run)

	if _btn_pause_resume != null:
		_btn_pause_resume.pressed.connect(func() -> void: _set_paused(false))
	if _btn_pause_restart != null:
		_btn_pause_restart.pressed.connect(_start_new_run)
	if _btn_pause_time != null:
		_btn_pause_time.pressed.connect(func() -> void:
			_apply_time_of_day("night" if _is_day_mode() else "day", true)
		)
	if _btn_pause_menu != null:
		_btn_pause_menu.pressed.connect(_enter_menu)
	if _btn_pause_quit != null:
		_btn_pause_quit.pressed.connect(func() -> void: get_tree().quit())

	if _btn_caught_retry != null:
		_btn_caught_retry.pressed.connect(_start_new_run)
	if _btn_caught_menu != null:
		_btn_caught_menu.pressed.connect(_enter_menu)
	if _btn_caught_bfs != null:
		_btn_caught_bfs.pressed.connect(_toggle_debug_overlay)


func _is_day_mode() -> bool:
	return _time_of_day == "day"


func _apply_time_of_day(mode: String, persist: bool = true) -> void:
	var normalized: String = mode.strip_edges().to_lower()
	if not GameConfig.TIME_OF_DAY_IDS.has(normalized):
		normalized = GameConfig.DEFAULT_TIME_OF_DAY
	_time_of_day = normalized
	var is_day: bool = _is_day_mode()
	if persist:
		GameConfig.save_time_of_day(normalized)

	if _world_env != null and _world_env.environment != null:
		var env: Environment = _world_env.environment
		if is_day:
			env.background_color = Color(0.46, 0.64, 0.80, 1.0)
			env.ambient_light_color = Color(0.76, 0.85, 0.96, 1.0)
			env.ambient_light_energy = 1.15
			env.tonemap_exposure = 1.02
			env.glow_intensity = 0.22
			env.glow_strength = 0.62
			env.glow_bloom = 0.04
			env.glow_hdr_threshold = 1.18
		else:
			env.background_color = Color(0.035, 0.06, 0.11, 1.0)
			env.ambient_light_color = Color(0.28, 0.35, 0.45, 1.0)
			env.ambient_light_energy = 0.80
			env.tonemap_exposure = 1.08
			env.glow_intensity = 0.48
			env.glow_strength = 0.90
			env.glow_bloom = 0.10
			env.glow_hdr_threshold = 0.96

	if _moon_light != null:
		if is_day:
			_moon_light.transform = _day_light_transform
			_moon_light.light_color = Color(1.0, 0.96, 0.88, 1.0)
			_moon_light.light_energy = 1.48
			_moon_light.shadow_opacity = 0.50
			_moon_light.shadow_blur = 1.3
		else:
			_moon_light.transform = _night_light_transform
			_moon_light.light_color = Color(0.70, 0.78, 0.92, 1.0)
			_moon_light.light_energy = 0.88
			_moon_light.shadow_opacity = 0.42
			_moon_light.shadow_blur = 1.8

	if _water_plane != null:
		var water_mat: Material = _water_plane.get_surface_override_material(0)
		if water_mat is ShaderMaterial:
			var wm: ShaderMaterial = water_mat as ShaderMaterial
			if is_day:
				wm.set_shader_parameter("deep_color", Color(0.08, 0.28, 0.42, 1.0))
				wm.set_shader_parameter("shallow_color", Color(0.16, 0.42, 0.56, 1.0))
				wm.set_shader_parameter("caustic_color", Color(0.36, 0.62, 0.76, 1.0))
				wm.set_shader_parameter("caustic_intensity", 0.30)
			else:
				wm.set_shader_parameter("deep_color", Color(0.094, 0.188, 0.302, 1.0))
				wm.set_shader_parameter("shallow_color", Color(0.176, 0.318, 0.471, 1.0))
				wm.set_shader_parameter("caustic_color", Color(0.290, 0.451, 0.612, 1.0))
				wm.set_shader_parameter("caustic_intensity", 0.62)

	if _rain_rect != null and _rain_rect.material is ShaderMaterial:
		var rm: ShaderMaterial = _rain_rect.material as ShaderMaterial
		if is_day:
			rm.set_shader_parameter("rain_color", Color(0.86, 0.93, 1.0, 1.0))
			rm.set_shader_parameter("density", 0.62)
			rm.set_shader_parameter("slant_deg", 9.0)
			rm.set_shader_parameter("global_opacity", 0.13)
			rm.set_shader_parameter("vignette_strength", 0.04)
		else:
			rm.set_shader_parameter("rain_color", Color(0.76, 0.85, 0.96, 1.0))
			rm.set_shader_parameter("density", 1.05)
			rm.set_shader_parameter("slant_deg", 12.0)
			rm.set_shader_parameter("global_opacity", 0.38)
			rm.set_shader_parameter("vignette_strength", 0.22)

	if _town_builder != null:
		_town_builder.set_day_mode(is_day)
	if _player != null:
		_player.set_day_mode(is_day)
	for hunter: HunterBoat in _hunters:
		if hunter != null and is_instance_valid(hunter):
			hunter.set_day_mode(is_day)
	if _primary_hunter != null and is_instance_valid(_primary_hunter) and not _hunters.has(_primary_hunter):
		_primary_hunter.set_day_mode(is_day)
	if _hazard_mgr != null:
		_hazard_mgr.refresh_environment_baselines(is_day)

	_sync_menu_ui()
	_update_hud()


# ---------------------------------------------------------------------------
# CLI Verification Hooks
# ---------------------------------------------------------------------------

func _run_bfs_verification_and_quit() -> void:
	TownMap.set_active_district("classic")
	TownMap.clear_blocked_cells()
	var came_from: Dictionary = TownMap.flood_bfs(TownMap.PLAYER_START)
	var path: Array[Vector2i] = TownMap.trace_path(TownMap.HUNTER_START, came_from)
	var steps: int = maxi(0, path.size() - 1)
	var water_count: int = TownMap.get_water_cells().size()
	print("VERIFY_BFS_STEPS=%d" % steps)
	print("VERIFY_WATER_COUNT=%d" % water_count)
	get_tree().quit(0)


func _run_gameplay_systems_verification_and_quit() -> void:
	var passed: int = 0
	var failures: Array[String] = []

	# 1. All 3 districts structural & connectivity validation.
	for d_id: String in TownMap.DISTRICT_IDS:
		TownMap.set_active_district(d_id)
		TownMap.clear_blocked_cells()
		var d: TownMap.DistrictDef = TownMap.get_active_district()
		var ok: bool = true
		if d.rows.size() != TownMap.GRID_HEIGHT:
			failures.append("District %s row count %d != %d" % [d_id, d.rows.size(), TownMap.GRID_HEIGHT])
			ok = false
		for ry: int in range(d.rows.size()):
			if d.rows[ry].length() != TownMap.GRID_WIDTH:
				failures.append("District %s row %d len %d != %d" % [d_id, ry, d.rows[ry].length(), TownMap.GRID_WIDTH])
				ok = false
			if ry == 0 or ry == TownMap.GRID_HEIGHT - 1:
				for cx: int in range(d.rows[ry].length()):
					if d.rows[ry][cx] != "#":
						failures.append("District %s open perimeter at (%d,%d)" % [d_id, cx, ry])
						ok = false
			else:
				if d.rows[ry][0] != "#" or d.rows[ry][TownMap.GRID_WIDTH - 1] != "#":
					failures.append("District %s open side perimeter row %d" % [d_id, ry])
					ok = false
		if not TownMap.is_water(d.player_start, false):
			failures.append("District %s player_start not water" % d_id)
			ok = false
		var dist_map: Dictionary = TownMap.compute_bfs_distances(d.player_start, false)
		var all_water: Array[Vector2i] = TownMap.get_water_cells(false)
		if dist_map.size() != all_water.size():
			failures.append("District %s disconnected water: reachable=%d total=%d" % [d_id, dist_map.size(), all_water.size()])
			ok = false
		for hs: Vector2i in d.hunter_spawns:
			if not TownMap.is_water(hs, false):
				failures.append("District %s hunter spawn %s not water" % [d_id, str(hs)])
				ok = false
			elif not dist_map.has(hs) or int(dist_map[hs]) < 6:
				failures.append("District %s hunter spawn %s too close (<6 BFS)" % [d_id, str(hs)])
				ok = false
		if ok:
			passed += 1

	# 2. Floodgate safe blocking validation on classic quarter.
	TownMap.set_active_district("classic")
	TownMap.clear_blocked_cells()
	var req_cells: Array[Vector2i] = [TownMap.PLAYER_START, TownMap.HUNTER_START]
	var found_bridge: bool = false
	var found_loop: bool = false
	var sample_loop_cell: Vector2i = Vector2i(-1, -1)
	for cell: Vector2i in TownMap.get_water_cells(false):
		if req_cells.has(cell):
			continue
		if TownMap.can_block_cell_safely(cell, req_cells):
			if not found_loop:
				found_loop = true
				sample_loop_cell = cell
		else:
			found_bridge = true
		if found_bridge and found_loop:
			break
	if found_bridge and found_loop:
		TownMap.set_blocked_cells([sample_loop_cell])
		var nav_bfs: Dictionary = TownMap.flood_bfs_navigable(TownMap.PLAYER_START)
		if not nav_bfs.has(sample_loop_cell) and not TownMap.is_water(sample_loop_cell, true):
			passed += 1
		else:
			failures.append("Floodgate blocked cell remained navigable in flood_bfs_navigable")
		TownMap.clear_blocked_cells()
	else:
		failures.append("can_block_cell_safely failed to find both bridge (%s) and loop (%s)" % [str(found_bridge), str(found_loop)])

	# 3. All 3 hunter roles return valid navigable steps and redirect toward nearby DecoyFlare.
	TownMap.set_active_district("classic")
	TownMap.clear_blocked_cells()
	var no_flares: Array[DecoyFlare] = []
	var empty_cells: Array[Vector2i] = []
	var roles_ok: bool = true
	for role_val: int in [HunterBoat.HunterRole.CHASER, HunterBoat.HunterRole.INTERCEPTOR, HunterBoat.HunterRole.STALKER]:
		var th: HunterBoat = _create_extra_hunter("VerifyHunter_%d" % role_val)
		th.configure_role(role_val as HunterBoat.HunterRole, Vector2i(1, 5))
		th.reset_to_start()
		th.set_frozen(true)
		th.set_hunt_context(Vector2i(10, 5), Vector2i.RIGHT, [Vector2i(10, 7)], no_flares, empty_cells)
		var step_normal: Vector2i = th.compute_next_step_for_test()
		if not TownMap.is_water(step_normal, true):
			failures.append("Hunter role %d returned invalid normal step %s" % [role_val, str(step_normal)])
			roles_ok = false
		# Place flare in opposite direction from player to confirm redirection toward flare.
		var side_flare: DecoyFlare = _spawn_decoy_flare(Vector2i(1, 7), TownMap.grid_to_world(Vector2i(1, 7), 0.0), 5.0, 9)
		var side_flare_arr: Array[DecoyFlare] = [side_flare]
		th.set_hunt_context(Vector2i(22, 1), Vector2i.RIGHT, [Vector2i(22, 1)], side_flare_arr, empty_cells)
		var dist_before: int = int(TownMap.compute_bfs_distances(Vector2i(1, 5), true)[side_flare.grid_cell])
		var step_lured: Vector2i = th.compute_next_step_for_test()
		var dist_after: int = int(TownMap.compute_bfs_distances(step_lured, true)[side_flare.grid_cell])
		if not TownMap.is_water(step_lured, true) or dist_after >= dist_before:
			failures.append("Hunter role %d failed to redirect toward flare (before=%d after=%d step=%s)" % [role_val, dist_before, dist_after, str(step_lured)])
			roles_ok = false
		_active_flares.erase(side_flare)
		if side_flare.get_parent() != null:
			side_flare.get_parent().remove_child(side_flare)
		side_flare.queue_free()
		if th.get_parent() != null:
			th.get_parent().remove_child(th)
		th.queue_free()
	_clear_flares()
	if roles_ok:
		passed += 1

	# 4. GameConfig presets speed escalation, caps, beacon quota, and role escalation.
	var p_calm: GameConfig.DifficultyPreset = GameConfig.get_preset("calm")
	var p_storm: GameConfig.DifficultyPreset = GameConfig.get_preset("storm")
	var p_abyssal: GameConfig.DifficultyPreset = GameConfig.get_preset("abyssal")
	var s_calm: float = GameConfig.compute_hunter_speed(3.1, p_calm, 1, 0.0)
	var s_storm: float = GameConfig.compute_hunter_speed(3.1, p_storm, 1, 0.0)
	var s_abyssal: float = GameConfig.compute_hunter_speed(3.1, p_abyssal, 1, 0.0)
	var s_cap: float = GameConfig.compute_hunter_speed(3.1, p_abyssal, 20, 999.0)
	var cfg_ok: bool = (
		s_calm < s_storm
		and s_storm < s_abyssal
		and is_equal_approx(s_cap, p_abyssal.max_hunter_speed_tiles)
		and GameConfig.get_beacon_quota(p_storm, 1) == 4
		and GameConfig.get_beacon_quota(p_storm, 10) == p_storm.max_beacon_quota
		and GameConfig.get_stage_hunter_roles(p_storm, 1, false).size() == 1
		and GameConfig.get_stage_hunter_roles(p_storm, 1, true).size() == 2
		and GameConfig.get_stage_hunter_roles(p_abyssal, 1, false).size() == 2
		and GameConfig.get_stage_hunter_roles(p_abyssal, 3, false).size() == 4
	)
	if cfg_ok:
		passed += 1
	else:
		failures.append("GameConfig preset scaling/cap/roster assertion failed")

	# 5. PlayerBoat boost fuel drain, reignite lockout, regen, add_boost_fuel, and flare charges/recharge.
	TownMap.set_active_district("classic")
	TownMap.clear_blocked_cells()
	_player.configure_abilities(2, 1.0)
	_player.reset_to_start()
	_player.set_frozen(false)
	var f0: float = _player.get_boost_fuel_ratio()
	# Steer continuously in open water: UP (10,5)->(10,1) [4 tiles], LEFT (10,1)->(3,1) [7 tiles], RIGHT (3,1)->(10,1) [7 tiles].
	_player.set_scripted_direction(Vector2i.UP)
	_player.set_scripted_boost(true)
	for _i: int in range(12):
		_player._physics_process(0.05)
	_player.set_scripted_direction(Vector2i.LEFT)
	for _i: int in range(18):
		_player._physics_process(0.05)
	_player.set_scripted_direction(Vector2i.RIGHT)
	for _i: int in range(16):
		_player._physics_process(0.05)
	var f_drained: float = _player.get_boost_fuel_ratio()
	var locked_out_boost_blocked: bool = not _player.is_boosting()
	_player.set_scripted_boost(false)
	for _i: int in range(30):
		_player._physics_process(0.05)
	var f_regen: float = _player.get_boost_fuel_ratio()
	_player.add_boost_fuel(100.0)
	var f_full: float = _player.get_boost_fuel_ratio()
	var fl1: bool = _player.trigger_flare()
	var fl2: bool = _player.trigger_flare()
	var fl3: bool = _player.trigger_flare()
	for _i: int in range(12):
		_player._physics_process(0.1)
	var fl_recharged: int = _player.get_flare_charges()
	_clear_flares()
	_player.reset_to_start()
	if (
		is_equal_approx(f0, 1.0)
		and f_drained <= 0.05
		and locked_out_boost_blocked
		and f_regen > f_drained
		and is_equal_approx(f_full, 1.0)
		and fl1 and fl2 and not fl3
		and fl_recharged >= 1
	):
		passed += 1
	else:
		failures.append("PlayerBoat ability check failed (f0=%.2f drained=%.2f lockout=%s regen=%.2f fl=%s/%s/%s rech=%d)" % [f0, f_drained, str(locked_out_boost_blocked), f_regen, str(fl1), str(fl2), str(fl3), fl_recharged])

	# 6. ObjectiveManager pickup, combo progression, extraction open & reached.
	var obj_test_state: Dictionary = {"score_sum": 0, "max_combo": 0, "opened": false, "reached": false}
	var cb_beacon: Callable = func(delta_s: int, combo_v: int, _c: int, _q: int, _wp: Vector3) -> void:
		obj_test_state["score_sum"] = int(obj_test_state["score_sum"]) + delta_s
		obj_test_state["max_combo"] = maxi(int(obj_test_state["max_combo"]), combo_v)
	var cb_open: Callable = func(_dc: Vector2i) -> void: obj_test_state["opened"] = true
	var cb_reach: Callable = func() -> void: obj_test_state["reached"] = true
	_objective_mgr.beacon_collected.connect(cb_beacon)
	_objective_mgr.extraction_opened.connect(cb_open)
	_objective_mgr.extraction_reached.connect(cb_reach)
	_objective_mgr.start_stage(1, 2, 10.0, TownMap.PLAYER_START, [TownMap.HUNTER_START])
	var safety_iter: int = 0
	while not _objective_mgr.is_extraction_open() and safety_iter < 6:
		var objs: Array[Vector2i] = _objective_mgr.get_active_objective_cells()
		if objs.is_empty():
			break
		var target_cell: Vector2i = objs[0]
		_objective_mgr.update_objectives(0.05, TownMap.grid_to_world(target_cell, 0.0), target_cell, [TownMap.HUNTER_START], false)
		safety_iter += 1
	var dock_cell: Vector2i = _objective_mgr.get_extraction_cell()
	if _objective_mgr.is_extraction_open() and TownMap.is_water(dock_cell, true):
		_objective_mgr.update_objectives(0.05, TownMap.grid_to_world(dock_cell, 0.0), dock_cell, [TownMap.HUNTER_START], false)
	_objective_mgr.beacon_collected.disconnect(cb_beacon)
	_objective_mgr.extraction_opened.disconnect(cb_open)
	_objective_mgr.extraction_reached.disconnect(cb_reach)
	_objective_mgr.reset_all()
	if (
		int(obj_test_state["score_sum"]) == 300
		and int(obj_test_state["max_combo"]) == 2
		and bool(obj_test_state["opened"])
		and bool(obj_test_state["reached"])
	):
		passed += 1
	else:
		failures.append("ObjectiveManager test failed: %s" % str(obj_test_state))

	# 7. HazardManager trigger_event_for_test for floodgate, whirlpool, squall & reset_all.
	TownMap.set_active_district("classic")
	TownMap.clear_blocked_cells()
	_hazard_mgr.configure_stage(16.0, 1, 1)
	_hazard_mgr.reset_all()
	var ok_fg: bool = _hazard_mgr.trigger_event_for_test("floodgate", TownMap.PLAYER_START, [TownMap.HUNTER_START], [Vector2i(10, 7)])
	var ok_wp: bool = _hazard_mgr.trigger_event_for_test("whirlpool", TownMap.PLAYER_START, [TownMap.HUNTER_START], [Vector2i(10, 7)])
	var ok_sq: bool = _hazard_mgr.trigger_event_for_test("squall", TownMap.PLAYER_START, [TownMap.HUNTER_START], [Vector2i(10, 7)])
	_hazard_mgr.update_hazards(0.5, TownMap.PLAYER_START, [TownMap.HUNTER_START], [Vector2i(10, 7)], false)
	var storm_up: bool = _hazard_mgr.get_storm_intensity() > 0.0
	_hazard_mgr.reset_all()
	var cleared_ok: bool = TownMap.get_blocked_cells().is_empty() and is_equal_approx(_hazard_mgr.get_storm_intensity(), 0.0)
	if ok_fg and ok_wp and ok_sq and storm_up and cleared_ok:
		passed += 1
	else:
		failures.append("HazardManager test failed (fg=%s wp=%s sq=%s storm=%s cleared=%s)" % [str(ok_fg), str(ok_wp), str(ok_sq), str(storm_up), str(cleared_ok)])

	# 8. Day / Night lighting toggle updates environment, directional light, shaders, and HazardManager baselines cleanly.
	_apply_time_of_day("day", false)
	var day_env_ok: bool = (
		_is_day_mode()
		and _world_env != null
		and _world_env.environment != null
		and _world_env.environment.ambient_light_energy > 1.0
		and _moon_light != null
		and _moon_light.light_energy > 1.3
	)
	var day_rain_ok: bool = false
	if _rain_rect != null and _rain_rect.material is ShaderMaterial:
		day_rain_ok = float((_rain_rect.material as ShaderMaterial).get_shader_parameter("global_opacity")) < 0.20
	var day_water_ok: bool = false
	if _water_plane != null and _water_plane.get_surface_override_material(0) is ShaderMaterial:
		var day_deep: Color = (_water_plane.get_surface_override_material(0) as ShaderMaterial).get_shader_parameter("deep_color") as Color
		day_water_ok = day_deep.g > 0.25
	_apply_time_of_day("night", false)
	var night_restored_ok: bool = (
		not _is_day_mode()
		and _moon_light != null
		and is_equal_approx(_moon_light.light_energy, 0.88)
	)
	if day_env_ok and day_rain_ok and day_water_ok and night_restored_ok:
		passed += 1
	else:
		failures.append("Day/Night toggle check failed (env=%s rain=%s water=%s night=%s)" % [str(day_env_ok), str(day_rain_ok), str(day_water_ok), str(night_restored_ok)])

	if failures.is_empty():
		print("VERIFY_GAMEPLAY_PASSED=%d" % passed)
		get_tree().quit(0)
	else:
		for msg: String in failures:
			push_error("VERIFY_GAMEPLAY_FAIL: " + msg)
			print("VERIFY_GAMEPLAY_FAIL: " + msg)
		print("VERIFY_GAMEPLAY_PASSED=%d" % passed)
		get_tree().quit(1)


func _run_screenshot_verification(out_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)

	# 0. Launch Menu over live nocturnal Classic Quarter backdrop.
	_enter_menu()
	await _wait_frames(10)
	await _save_screenshot(out_dir.path_join("shot_00_menu.png"))

	# 1. Active Stage 1 chase (Storm Surge) with boost, decoy flare, 2nd Interceptor, beacons, and floodgate.
	_difficulty_id = "storm"
	_tour_mode = false
	_selected_district_id = "classic"
	_start_new_run()
	await _wait_frames(6)

	var preset: GameConfig.DifficultyPreset = GameConfig.get_preset(_difficulty_id)
	if _hazard_mgr != null:
		_hazard_mgr.trigger_event_for_test("floodgate", _player.get_grid_cell(), _collect_hunter_cells(), _objective_mgr.get_active_objective_cells())
	_trigger_mid_stage_reinforcement(preset, _player.get_grid_cell())
	# Reposition extra interceptor into visible canal lane for the showcase frame.
	if _hunters.size() >= 2:
		_hunters[1].place_at_world(TownMap.grid_to_world(Vector2i(14, 5), 0.0), Vector2i.LEFT)
	# Deploy a live decoy flare via the player boat so both world visuals and HUD flare slots reflect it.
	if _player != null:
		_player.trigger_flare()
		_player.set_scripted_direction(Vector2i.UP)
		_player.set_scripted_boost(true)
	await _wait_sim_seconds(0.82)
	if _player != null:
		_player.set_scripted_direction(Vector2i.LEFT)
	await _wait_sim_seconds(0.55)
	_show_toast("INTERCEPTOR ENTERED THE CANALS!", COLOR_VIOLET)
	await _wait_frames(4)
	await _save_screenshot(out_dir.path_join("shot_01_chase.png"))

	# 2. Close-up shot inspecting boats, twin wakes, flare/beacon lighting, and reflections.
	var orig_cam_pos: Vector3 = Vector3.ZERO
	var orig_cam_size: float = 25.1
	if _camera != null and _player != null:
		orig_cam_pos = _camera.global_position
		orig_cam_size = _camera.size
		var focus: Vector3 = _player.global_position + Vector3(0.8, 0.0, 0.6)
		var cam_fwd: Vector3 = -_camera.global_transform.basis.z
		if absf(cam_fwd.y) > 0.001:
			var t_hit: float = (focus.y - orig_cam_pos.y) / cam_fwd.y
			_camera.global_position = focus - cam_fwd * t_hit
		else:
			_camera.global_position = Vector3(focus.x, orig_cam_pos.y, focus.z)
		_camera.size = 13.0
		await _wait_frames(5)
		await _save_screenshot(out_dir.path_join("shot_02_close.png"))
		_camera.global_position = orig_cam_pos
		_camera.size = orig_cam_size
	else:
		await _save_screenshot(out_dir.path_join("shot_02_close.png"))

	# 3. Caught summary panel with populated stats.
	_score = 1250
	_stage = 2
	_beacons_rescued_total = 6
	_survival_time = 47.3
	if _player != null:
		_player.clear_scripted_direction()
		_player.set_scripted_boost(false)
	if _primary_hunter != null and _player != null:
		_primary_hunter.place_at_world(_player.global_position + Vector3(-1.15, 0.0, 0.0), Vector2i.RIGHT)
	_trigger_caught()
	await _wait_frames(5)
	await _save_screenshot(out_dir.path_join("shot_03_caught.png"))

	# 4. Day mode Launch Menu over sunlit Classic Quarter backdrop.
	_apply_time_of_day("day", false)
	_enter_menu()
	await _wait_frames(8)
	await _save_screenshot(out_dir.path_join("shot_04_day_menu.png"))

	# 5. Day mode active chase with two hunters, beacons, flare, floodgate, and daylight HUD.
	_difficulty_id = "storm"
	_tour_mode = false
	_selected_district_id = "classic"
	_start_new_run()
	await _wait_frames(6)
	if _hazard_mgr != null:
		_hazard_mgr.trigger_event_for_test("floodgate", _player.get_grid_cell(), _collect_hunter_cells(), _objective_mgr.get_active_objective_cells())
	_trigger_mid_stage_reinforcement(preset, _player.get_grid_cell())
	if _hunters.size() >= 2:
		_hunters[1].place_at_world(TownMap.grid_to_world(Vector2i(14, 5), 0.0), Vector2i.LEFT)
	if _player != null:
		_player.trigger_flare()
		_player.set_scripted_direction(Vector2i.UP)
		_player.set_scripted_boost(true)
	await _wait_sim_seconds(0.82)
	if _player != null:
		_player.set_scripted_direction(Vector2i.LEFT)
	await _wait_sim_seconds(0.55)
	await _wait_frames(4)
	await _save_screenshot(out_dir.path_join("shot_05_day_chase.png"))

	print("VERIFY_SCREENSHOTS_DONE")
	get_tree().quit(0)


func _wait_frames(count: int) -> void:
	for _i: int in range(count):
		await get_tree().process_frame


func _wait_sim_seconds(duration: float) -> void:
	var elapsed: float = 0.0
	while elapsed < duration:
		await get_tree().physics_frame
		elapsed += get_physics_process_delta_time()


func _save_screenshot(full_path: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	if image == null:
		push_error("Failed to capture viewport image for: " + full_path)
		return
	var err: Error = image.save_png(full_path)
	if err != OK:
		push_error("Failed to save screenshot '%s' (err=%d)" % [full_path, err])
