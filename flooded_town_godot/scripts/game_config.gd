class_name GameConfig
extends RefCounted
## Difficulty presets, progression scaling formulas, hunter role escalation,
## and persistent best-record storage for Flooded Town Chase.

## Path used by ConfigFile to persist per-difficulty best runs.
const HIGHSCORES_PATH: String = "user://highscores.cfg"

## Ordered list of valid difficulty preset identifiers.
const DIFFICULTY_IDS: Array[String] = ["calm", "storm", "abyssal"]
## Default difficulty preset identifier used on launch or invalid input.
const DEFAULT_DIFFICULTY: String = "storm"

## Ordered list of valid time-of-day lighting modes.
const TIME_OF_DAY_IDS: Array[String] = ["night", "day"]
## Default time-of-day lighting mode used on launch or invalid input.
const DEFAULT_TIME_OF_DAY: String = "night"
const SETTINGS_SECTION: String = "settings"

## Hunter AI role identifier: direct shortest-path pursuer.
const ROLE_CHASER: int = 0
## Hunter AI role identifier: predictive path interceptor.
const ROLE_INTERCEPTOR: int = 1
## Hunter AI role identifier: flanking/ambush stalker.
const ROLE_STALKER: int = 2

## Base role escalation order mapped onto stage hunter counts.
const ROLE_ESCALATION: Array[int] = [
	ROLE_CHASER,
	ROLE_INTERCEPTOR,
	ROLE_STALKER,
	ROLE_INTERCEPTOR,
]


## Tuning parameters defining a single difficulty tier.
class DifficultyPreset extends RefCounted:
	var id: String = ""
	var display_name: String = ""
	var subtitle: String = ""
	var hunter_speed_scale: float = 1.0
	var stage_speed_ramp: float = 0.06
	var intra_stage_ramp: float = 0.008
	var max_hunter_speed_tiles: float = 5.15
	var start_hunters: int = 1
	var mid_stage1_reinforce: bool = true
	var max_hunters: int = 3
	var base_beacon_quota: int = 4
	var max_beacon_quota: int = 8
	var combo_window_sec: float = 10.0
	var max_flares: int = 2
	var flare_recharge_sec: float = 16.0
	var flare_burn_sec: float = 4.5
	var hazard_interval_sec: float = 16.0
	var max_simultaneous_floodgates: int = 1

	## Constructs a populated DifficultyPreset instance.
	func _init(
		p_id: String,
		p_display_name: String,
		p_subtitle: String,
		p_hunter_speed_scale: float,
		p_stage_speed_ramp: float,
		p_intra_stage_ramp: float,
		p_max_hunter_speed_tiles: float,
		p_start_hunters: int,
		p_mid_stage1_reinforce: bool,
		p_max_hunters: int,
		p_base_beacon_quota: int,
		p_max_beacon_quota: int,
		p_combo_window_sec: float,
		p_max_flares: int,
		p_flare_recharge_sec: float,
		p_flare_burn_sec: float,
		p_hazard_interval_sec: float,
		p_max_simultaneous_floodgates: int
	) -> void:
		id = p_id
		display_name = p_display_name
		subtitle = p_subtitle
		hunter_speed_scale = p_hunter_speed_scale
		stage_speed_ramp = p_stage_speed_ramp
		intra_stage_ramp = p_intra_stage_ramp
		max_hunter_speed_tiles = p_max_hunter_speed_tiles
		start_hunters = p_start_hunters
		mid_stage1_reinforce = p_mid_stage1_reinforce
		max_hunters = p_max_hunters
		base_beacon_quota = p_base_beacon_quota
		max_beacon_quota = p_max_beacon_quota
		combo_window_sec = p_combo_window_sec
		max_flares = p_max_flares
		flare_recharge_sec = p_flare_recharge_sec
		flare_burn_sec = p_flare_burn_sec
		hazard_interval_sec = p_hazard_interval_sec
		max_simultaneous_floodgates = p_max_simultaneous_floodgates


## Persisted personal best metrics for a single difficulty tier.
class BestRecord extends RefCounted:
	var score: int = 0
	var stage: int = 0
	var survival_sec: float = 0.0


static var _presets_cache: Dictionary = {}


## Lazily builds and returns the cached dictionary of DifficultyPreset definitions.
static func _get_presets() -> Dictionary:
	if not _presets_cache.is_empty():
		return _presets_cache

	_presets_cache = {
		"calm": DifficultyPreset.new(
			"calm",
			"Calm Tide",
			"Generous flares and steady pursuit for learning the canals.",
			0.86,
			0.04,
			0.004,
			4.75,
			1,
			false,
			3,
			4,
			8,
			12.0,
			3,
			14.0,
			5.0,
			22.0,
			1
		),
		"storm": DifficultyPreset.new(
			"storm",
			"Storm Surge",
			"Rising waters, mid-stage reinforcement, and balanced tension.",
			1.00,
			0.06,
			0.008,
			5.15,
			1,
			true,
			3,
			4,
			8,
			10.0,
			2,
			16.0,
			4.5,
			16.0,
			1
		),
		"abyssal": DifficultyPreset.new(
			"abyssal",
			"Abyssal Night",
			"Relentless dual hunters, twin floodgates, and scarce light.",
			1.12,
			0.08,
			0.012,
			5.55,
			2,
			false,
			4,
			5,
			9,
			8.5,
			2,
			20.0,
			3.5,
			12.0,
			2
		),
	}
	return _presets_cache


## Returns the DifficultyPreset for `difficulty_id`, falling back to `DEFAULT_DIFFICULTY`.
static func get_preset(difficulty_id: String) -> DifficultyPreset:
	var presets: Dictionary = _get_presets()
	if presets.has(difficulty_id):
		return presets[difficulty_id] as DifficultyPreset
	return presets[DEFAULT_DIFFICULTY] as DifficultyPreset


## Computes the required beacon quota for `stage` under `preset`, clamped to `max_beacon_quota`.
static func get_beacon_quota(preset: DifficultyPreset, stage: int) -> int:
	var safe_stage: int = maxi(stage, 1)
	var quota: int = preset.base_beacon_quota + safe_stage - 1
	return clampi(quota, preset.base_beacon_quota, preset.max_beacon_quota)


## Computes hunter speed in tiles/sec for the given base speed, preset, stage, and elapsed stage time.
## Never exceeds `preset.max_hunter_speed_tiles`.
static func compute_hunter_speed(
	base_tiles: float,
	preset: DifficultyPreset,
	stage: int,
	stage_elapsed: float
) -> float:
	var stage_index: int = maxi(stage - 1, 0)
	var elapsed: float = maxf(stage_elapsed, 0.0)
	var multiplier: float = (
		preset.hunter_speed_scale
		+ float(stage_index) * preset.stage_speed_ramp
		+ elapsed * preset.intra_stage_ramp
	)
	return minf(base_tiles * multiplier, preset.max_hunter_speed_tiles)


## Returns the ordered array of hunter role ints (`0=CHASER, 1=INTERCEPTOR, 2=STALKER`)
## active for `stage` under `preset`, respecting reinforcement and hunter caps.
static func get_stage_hunter_roles(
	preset: DifficultyPreset,
	stage: int,
	mid_stage_triggered: bool
) -> Array[int]:
	var safe_stage: int = maxi(stage, 1)
	var count: int = preset.start_hunters
	if safe_stage == 1:
		if preset.mid_stage1_reinforce and mid_stage_triggered:
			count += 1
	else:
		count += safe_stage - 1

	count = clampi(count, 1, maxi(preset.max_hunters, 1))
	var roles: Array[int] = []
	for i: int in range(count):
		var role_id: int = ROLE_ESCALATION[i % ROLE_ESCALATION.size()]
		roles.append(role_id)
	return roles


## Loads the persisted BestRecord for `difficulty_id` from `user://highscores.cfg`.
## Returns a zeroed BestRecord when no record exists yet.
static func load_best_record(difficulty_id: String) -> BestRecord:
	var record: BestRecord = BestRecord.new()
	var section: String = get_preset(difficulty_id).id
	var config: ConfigFile = ConfigFile.new()
	var err: Error = config.load(HIGHSCORES_PATH)
	if err != OK:
		return record

	record.score = int(config.get_value(section, "score", 0))
	record.stage = int(config.get_value(section, "stage", 0))
	record.survival_sec = float(config.get_value(section, "survival_sec", 0.0))
	return record


## Persists any improved score, stage, or survival time for `difficulty_id` to `user://highscores.cfg`.
## Returns true if at least one new best metric was recorded.
static func save_best_record(
	difficulty_id: String,
	score: int,
	stage: int,
	survival_sec: float
) -> bool:
	var section: String = get_preset(difficulty_id).id
	var config: ConfigFile = ConfigFile.new()
	var load_err: Error = config.load(HIGHSCORES_PATH)
	if load_err != OK and load_err != ERR_FILE_NOT_FOUND:
		# Start clean if the existing file is unreadable/corrupted.
		config = ConfigFile.new()

	var best_score: int = int(config.get_value(section, "score", 0))
	var best_stage: int = int(config.get_value(section, "stage", 0))
	var best_survival: float = float(config.get_value(section, "survival_sec", 0.0))

	var is_new_best: bool = false
	if score > best_score:
		config.set_value(section, "score", score)
		is_new_best = true
	if stage > best_stage:
		config.set_value(section, "stage", stage)
		is_new_best = true
	if survival_sec > best_survival + 0.01:
		config.set_value(section, "survival_sec", survival_sec)
		is_new_best = true

	if is_new_best:
		var save_err: Error = config.save(HIGHSCORES_PATH)
		if save_err != OK:
			push_warning("GameConfig: failed to save highscores to %s (err=%d)" % [HIGHSCORES_PATH, save_err])
	return is_new_best


## Loads the persisted time-of-day lighting mode ("night" or "day") from `user://highscores.cfg`.
## Defaults to `DEFAULT_TIME_OF_DAY` when unset or invalid.
static func load_time_of_day() -> String:
	var config: ConfigFile = ConfigFile.new()
	var err: Error = config.load(HIGHSCORES_PATH)
	if err != OK:
		return DEFAULT_TIME_OF_DAY

	var raw_mode: String = str(config.get_value(SETTINGS_SECTION, "time_of_day", DEFAULT_TIME_OF_DAY)).strip_edges().to_lower()
	if TIME_OF_DAY_IDS.has(raw_mode):
		return raw_mode
	return DEFAULT_TIME_OF_DAY


## Persists the selected time-of-day lighting mode ("night" or "day") to `user://highscores.cfg`.
static func save_time_of_day(mode: String) -> void:
	var normalized: String = mode.strip_edges().to_lower()
	if not TIME_OF_DAY_IDS.has(normalized):
		normalized = DEFAULT_TIME_OF_DAY

	var config: ConfigFile = ConfigFile.new()
	var load_err: Error = config.load(HIGHSCORES_PATH)
	if load_err != OK and load_err != ERR_FILE_NOT_FOUND:
		config = ConfigFile.new()

	config.set_value(SETTINGS_SECTION, "time_of_day", normalized)
	var save_err: Error = config.save(HIGHSCORES_PATH)
	if save_err != OK:
		push_warning("GameConfig: failed to save time_of_day to %s (err=%d)" % [HIGHSCORES_PATH, save_err])
