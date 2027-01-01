class_name AmbientAudio
extends Node
## Synthesizes procedural stormy rain ambience, proximity-reactive tension drone,
## engine boost hum, and lightweight nautical one-shot sound effects using
## AudioStreamGenerator with zero external audio assets.

const MIX_RATE: float = 22050.0
const BUFFER_LENGTH_SEC: float = 0.25
const MAX_ACTIVE_VOICES: int = 12

const VOICE_BEACON_CHIME: int = 0
const VOICE_EXTRACTION_HORN: int = 1
const VOICE_FLARE_POP: int = 2
const VOICE_THUNDER: int = 3
const VOICE_GRAZE_WHOOSH: int = 4
const VOICE_STAGE_CLEAR: int = 5
const VOICE_CAUGHT_ALARM: int = 6

const PENTATONIC_RATIOS: Array[float] = [1.0, 1.122462, 1.259921, 1.498307, 1.681793]


## Lightweight state container for one active procedural sound effect voice.
class OneShotVoice:
	var kind: int = VOICE_BEACON_CHIME
	var age: float = 0.0
	var duration: float = 0.5
	var phase_a: float = 0.0
	var phase_b: float = 0.0
	var phase_c: float = 0.0
	var phase_d: float = 0.0
	var lp_state: float = 0.0
	var hp_state: float = 0.0
	var freq_base: float = 440.0
	var gain: float = 0.3


@export var master_volume_db: float = -4.0

var _enabled: bool = false
var _player: AudioStreamPlayer = null
var _playback: AudioStreamGeneratorPlayback = null

var _target_threat: float = 0.0
var _threat: float = 0.0
var _target_storm: float = 0.0
var _storm: float = 0.0
var _target_boost: float = 0.0
var _boost: float = 0.0

var _rain_lp_l: float = 0.0
var _rain_lp_r: float = 0.0
var _rain_hp_prev_l: float = 0.0
var _rain_hp_prev_r: float = 0.0
var _wind_phase: float = 0.0
var _wind_low_lp: float = 0.0
var _drone_phase_a: float = 0.0
var _drone_phase_b: float = 0.0
var _heartbeat_phase: float = 0.0
var _boost_phase_a: float = 0.0
var _boost_phase_b: float = 0.0
var _boost_lp: float = 0.0
var _voices: Array[OneShotVoice] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	if _is_audio_unavailable():
		return

	_rng.seed = 90210
	var generator: AudioStreamGenerator = AudioStreamGenerator.new()
	generator.mix_rate = MIX_RATE
	generator.buffer_length = BUFFER_LENGTH_SEC

	_player = AudioStreamPlayer.new()
	_player.name = "ProceduralStormPlayer"
	_player.stream = generator
	_player.volume_db = master_volume_db
	add_child(_player)
	_player.play()

	var playback_generic: AudioStreamPlayback = _player.get_stream_playback()
	if playback_generic is AudioStreamGeneratorPlayback:
		_playback = playback_generic as AudioStreamGeneratorPlayback
		_enabled = true
		_fill_buffer()


## Sets normalized proximity threat intensity in [0.0, 1.0] to drive drone and heartbeat.
func set_threat_level(level: float) -> void:
	_target_threat = clampf(level, 0.0, 1.0)


## Sets normalized storm squall intensity in [0.0, 1.0] to modulate rain loudness and wind swell.
func set_storm_intensity(level: float) -> void:
	_target_storm = clampf(level, 0.0, 1.0)


## Sets normalized boat boost intensity in [0.0, 1.0] to drive the outboard engine surge hum.
func set_boost_intensity(level: float) -> void:
	_target_boost = clampf(level, 0.0, 1.0)


## Plays a bright pentatonic chime whose pitch rises with the active combo (1..5).
func play_beacon_chime(combo: int) -> void:
	if not _enabled:
		return
	var step_idx: int = clampi(combo - 1, 0, PENTATONIC_RATIOS.size() - 1)
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_BEACON_CHIME
	voice.duration = 0.68
	voice.freq_base = 523.25 * PENTATONIC_RATIOS[step_idx]
	voice.gain = 0.32
	_enqueue_voice(voice)


## Plays a resonant low harbor foghorn with an upper fifth harmonic swell.
func play_extraction_horn() -> void:
	if not _enabled:
		return
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_EXTRACTION_HORN
	voice.duration = 2.15
	voice.freq_base = 73.42
	voice.gain = 0.38
	_enqueue_voice(voice)


## Plays a crisp flare ignition pop followed by a decaying magnesium sizzle.
func play_flare_pop() -> void:
	if not _enabled:
		return
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_FLARE_POP
	voice.duration = 0.72
	voice.freq_base = 220.0
	voice.gain = 0.36
	_enqueue_voice(voice)


## Plays a rolling low-pass filtered thunderclap rumble.
func play_thunder() -> void:
	if not _enabled:
		return
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_THUNDER
	voice.duration = 2.65
	voice.freq_base = 90.0
	voice.gain = 0.50
	_enqueue_voice(voice)


## Plays a brief upward water/air whoosh for a close graze dodge.
func play_graze_whoosh() -> void:
	if not _enabled:
		return
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_GRAZE_WHOOSH
	voice.duration = 0.42
	voice.freq_base = 1.0
	voice.gain = 0.30
	_enqueue_voice(voice)


## Plays an uplifting ascending nautical chime chord on stage clear.
func play_stage_clear() -> void:
	if not _enabled:
		return
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_STAGE_CLEAR
	voice.duration = 1.75
	voice.freq_base = 523.25
	voice.gain = 0.30
	_enqueue_voice(voice)


## Plays a tense dissonant low brass chord and thud when caught by a hunter.
func play_caught_alarm() -> void:
	if not _enabled:
		return
	var voice: OneShotVoice = OneShotVoice.new()
	voice.kind = VOICE_CAUGHT_ALARM
	voice.duration = 1.55
	voice.freq_base = 69.30
	voice.gain = 0.42
	_enqueue_voice(voice)


func _process(delta: float) -> void:
	if not _enabled or _playback == null:
		return

	var smooth: float = 1.0 - exp(-4.0 * delta)
	_threat = lerpf(_threat, _target_threat, smooth)
	_storm = lerpf(_storm, _target_storm, 1.0 - exp(-2.5 * delta))
	_boost = lerpf(_boost, _target_boost, 1.0 - exp(-8.0 * delta))
	_fill_buffer()


func _enqueue_voice(voice: OneShotVoice) -> void:
	if _voices.size() >= MAX_ACTIVE_VOICES:
		_voices.remove_at(0)
	_voices.append(voice)


func _fill_buffer() -> void:
	var frames_available: int = _playback.get_frames_available()
	if frames_available <= 0:
		return

	var inv_rate: float = 1.0 / MIX_RATE
	for _i: int in range(frames_available):
		var wind_rate: float = lerpf(0.17, 0.34, _storm)
		_wind_phase += wind_rate * inv_rate
		if _wind_phase >= 1.0:
			_wind_phase -= 1.0
		var swell_depth: float = lerpf(0.22, 0.36, _storm)
		var wind_swell: float = (1.0 - swell_depth) + swell_depth * sin(_wind_phase * TAU)

		# Soft stereo filtered rain noise scaled by storm intensity.
		var raw_l: float = _rng.randf_range(-1.0, 1.0)
		var raw_r: float = _rng.randf_range(-1.0, 1.0)
		var rain_lp_coeff: float = lerpf(0.20, 0.28, _storm)
		_rain_lp_l += rain_lp_coeff * (raw_l - _rain_lp_l)
		_rain_lp_r += (rain_lp_coeff - 0.02) * (raw_r - _rain_lp_r)
		var band_l: float = _rain_lp_l - _rain_hp_prev_l * 0.62
		var band_r: float = _rain_lp_r - _rain_hp_prev_r * 0.60
		_rain_hp_prev_l = _rain_lp_l
		_rain_hp_prev_r = _rain_lp_r

		var rain_gain: float = lerpf(0.16, 0.33, _storm) * wind_swell
		var sample_l: float = band_l * rain_gain
		var sample_r: float = band_r * rain_gain

		# Low rushing wind swell bed during storm squalls.
		if _storm > 0.01:
			_wind_low_lp += 0.045 * ((raw_l + raw_r) * 0.5 - _wind_low_lp)
			var wind_bed: float = _wind_low_lp * _storm * 0.24 * (0.65 + 0.35 * wind_swell)
			sample_l += wind_bed
			sample_r += wind_bed * 0.92

		# Low brooding detuned tension drone scaled by threat level.
		_drone_phase_a += 52.0 * inv_rate
		_drone_phase_b += 55.4 * inv_rate
		if _drone_phase_a >= 1.0:
			_drone_phase_a -= 1.0
		if _drone_phase_b >= 1.0:
			_drone_phase_b -= 1.0
		var drone: float = (sin(_drone_phase_a * TAU) * 0.55 + sin(_drone_phase_b * TAU) * 0.45)
		var drone_gain: float = 0.045 + 0.17 * pow(_threat, 1.35)

		# Double-pulse proximity heartbeat intensifying as the hunter closes in.
		var bpm: float = lerpf(56.0, 126.0, _threat)
		_heartbeat_phase += (bpm / 60.0) * inv_rate
		if _heartbeat_phase >= 1.0:
			_heartbeat_phase -= 1.0
		var pulse_a: float = exp(-pow((_heartbeat_phase - 0.08) / 0.032, 2.0))
		var pulse_b: float = exp(-pow((_heartbeat_phase - 0.24) / 0.040, 2.0)) * 0.68
		var heartbeat_env: float = (pulse_a + pulse_b) * smoothstep(0.15, 0.95, _threat)
		var heartbeat: float = sin(_drone_phase_a * TAU) * heartbeat_env * 0.22

		# Warm low-mid outboard engine surge hum when boosting.
		var boost_mix: float = 0.0
		if _boost > 0.01:
			var base_hz: float = lerpf(86.0, 124.0, _boost)
			_boost_phase_a += base_hz * inv_rate
			_boost_phase_b += (base_hz * 1.505) * inv_rate
			if _boost_phase_a >= 1.0:
				_boost_phase_a -= 1.0
			if _boost_phase_b >= 1.0:
				_boost_phase_b -= 1.0
			var motor_raw: float = (
				sin(_boost_phase_a * TAU) * 0.62
				+ sin(_boost_phase_a * TAU * 2.0) * 0.20
				+ sin(_boost_phase_b * TAU) * 0.18
			)
			_boost_lp += 0.16 * (motor_raw - _boost_lp)
			boost_mix = _boost_lp * _boost * 0.22

		var sfx_mix: float = _mix_one_shots(inv_rate)
		var tension_mix: float = drone * drone_gain + heartbeat + boost_mix + sfx_mix
		sample_l = _soft_clip(sample_l + tension_mix)
		sample_r = _soft_clip(sample_r + tension_mix)
		_playback.push_frame(Vector2(sample_l, sample_r))


func _mix_one_shots(inv_rate: float) -> float:
	if _voices.is_empty():
		return 0.0

	var sum: float = 0.0
	var idx: int = _voices.size() - 1
	while idx >= 0:
		var v: OneShotVoice = _voices[idx]
		v.age += inv_rate
		if v.age >= v.duration:
			_voices.remove_at(idx)
			idx -= 1
			continue
		sum += _sample_voice(v, inv_rate)
		idx -= 1
	return sum


func _sample_voice(v: OneShotVoice, inv_rate: float) -> float:
	var t: float = v.age
	var p: float = clampf(t / maxf(v.duration, 0.001), 0.0, 1.0)

	match v.kind:
		VOICE_BEACON_CHIME:
			var env: float = smoothstep(0.0, 0.012, t) * exp(-t * 5.2)
			v.phase_a = fposmod(v.phase_a + v.freq_base * inv_rate, 1.0)
			v.phase_b = fposmod(v.phase_b + v.freq_base * 2.0 * inv_rate, 1.0)
			v.phase_c = fposmod(v.phase_c + v.freq_base * 1.4983 * inv_rate, 1.0)
			var tone: float = (
				sin(v.phase_a * TAU) * 0.62
				+ sin(v.phase_b * TAU) * 0.24 * exp(-t * 4.0)
				+ sin(v.phase_c * TAU) * 0.14 * exp(-t * 6.0)
			)
			return tone * env * v.gain

		VOICE_EXTRACTION_HORN:
			var env_h: float = smoothstep(0.0, 0.28, t) * (1.0 - smoothstep(0.62, 1.0, p))
			v.phase_a = fposmod(v.phase_a + v.freq_base * inv_rate, 1.0)
			v.phase_b = fposmod(v.phase_b + v.freq_base * 1.4983 * inv_rate, 1.0)
			v.phase_c = fposmod(v.phase_c + v.freq_base * 2.002 * inv_rate, 1.0)
			var horn: float = (
				sin(v.phase_a * TAU) * 0.56
				+ sin(v.phase_c * TAU) * 0.26
				+ sin(v.phase_b * TAU) * 0.28
			)
			v.lp_state += 0.12 * (horn - v.lp_state)
			return v.lp_state * env_h * v.gain

		VOICE_FLARE_POP:
			var pop_env: float = exp(-t * 36.0)
			var pop_freq: float = lerpf(280.0, 72.0, minf(1.0, t * 18.0))
			v.phase_a = fposmod(v.phase_a + pop_freq * inv_rate, 1.0)
			var pop: float = sin(v.phase_a * TAU) * pop_env * 0.90
			var noise: float = _rng.randf_range(-1.0, 1.0)
			v.lp_state += 0.48 * (noise - v.lp_state)
			var sizzle_hp: float = noise - v.lp_state
			var sizzle_env: float = smoothstep(0.0, 0.02, t) * exp(-t * 4.4)
			return (pop + sizzle_hp * sizzle_env * 0.48) * v.gain

		VOICE_THUNDER:
			var rumble_noise: float = _rng.randf_range(-1.0, 1.0)
			v.lp_state += 0.032 * (rumble_noise - v.lp_state)
			v.hp_state += 0.055 * (v.lp_state - v.hp_state)
			var wave: float = 0.72 + 0.28 * sin(t * 9.5 + sin(t * 3.1) * 1.4)
			var env_t: float = smoothstep(0.0, 0.08, t) * exp(-t * 1.45) * wave
			var crack_env: float = exp(-t * 14.0) * 0.42
			var crack: float = _rng.randf_range(-1.0, 1.0) * crack_env
			return (v.hp_state * 3.8 * env_t + crack * 0.30) * v.gain

		VOICE_GRAZE_WHOOSH:
			var w_noise: float = _rng.randf_range(-1.0, 1.0)
			var lp_rate: float = lerpf(0.08, 0.46, p)
			v.lp_state += lp_rate * (w_noise - v.lp_state)
			var w_band: float = v.lp_state - v.hp_state * 0.70
			v.hp_state = v.lp_state
			var env_w: float = sin(p * PI)
			return w_band * env_w * v.gain * 1.8

		VOICE_STAGE_CLEAR:
			var chord: float = 0.0
			var ratios: Array[float] = [1.0, 1.259921, 1.498307, 2.0]
			var starts: Array[float] = [0.0, 0.09, 0.18, 0.28]
			var phases: Array[float] = [v.phase_a, v.phase_b, v.phase_c, v.phase_d]
			for i: int in range(4):
				var local_t: float = t - starts[i]
				if local_t >= 0.0:
					phases[i] = fposmod(phases[i] + v.freq_base * ratios[i] * inv_rate, 1.0)
					var env_c: float = smoothstep(0.0, 0.015, local_t) * exp(-local_t * 2.8)
					chord += sin(phases[i] * TAU) * env_c * 0.32
			v.phase_a = phases[0]
			v.phase_b = phases[1]
			v.phase_c = phases[2]
			v.phase_d = phases[3]
			return chord * v.gain

		VOICE_CAUGHT_ALARM:
			var env_a: float = smoothstep(0.0, 0.02, t) * exp(-t * 1.9)
			var thud_env: float = exp(-t * 16.0)
			v.phase_a = fposmod(v.phase_a + v.freq_base * inv_rate, 1.0)
			v.phase_b = fposmod(v.phase_b + v.freq_base * 1.059463 * inv_rate, 1.0)
			v.phase_c = fposmod(v.phase_c + v.freq_base * 1.414214 * inv_rate, 1.0)
			v.phase_d = fposmod(v.phase_d + lerpf(110.0, 38.0, minf(1.0, t * 8.0)) * inv_rate, 1.0)
			var raw_chord: float = (
				sin(v.phase_a * TAU) * 0.38
				+ sin(v.phase_b * TAU) * 0.34
				+ sin(v.phase_c * TAU) * 0.28
			)
			v.lp_state += 0.14 * (raw_chord - v.lp_state)
			var thud: float = sin(v.phase_d * TAU) * thud_env * 0.65
			return (v.lp_state * env_a + thud) * v.gain

		_:
			return 0.0


func _soft_clip(sample: float) -> float:
	var x: float = clampf(sample, -1.5, 1.5)
	return clampf(x - (x * x * x) * 0.148148, -0.98, 0.98)


func _is_audio_unavailable() -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	var driver: String = AudioServer.get_driver_name()
	if driver == "Dummy" or driver.is_empty():
		return true
	for arg: String in OS.get_cmdline_args():
		if arg == "--headless":
			return true
	return false
