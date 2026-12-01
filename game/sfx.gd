extends Node
## Procedurally synthesized sound effects (no audio files, so nothing to license).
## Sfx.play("zap", world_pos, volume_db)

const RATE := 22050
var streams := {}
var pool: Array[AudioStreamPlayer3D] = []
var next := 0


func _ready() -> void:
	streams["charge"] = _make(2.4, func(t: float, r: float) -> float:
		var k := minf(t / 1.8, 1.0)
		var f := lerpf(110.0, 520.0, k * k)
		var wob := 1.0 + 0.04 * sin(TAU * 7.0 * t)
		return (sin(TAU * f * wob * t) * 0.35 + sin(TAU * f * 2.01 * t) * 0.12 + r * 0.25 * k) * minf(1.0, t * 8.0) * minf(1.0, (2.4 - t) * 4.0))
	streams["fire"] = _make(2.2, func(t: float, r: float) -> float:
		var env := minf(1.0, t * 30.0) * exp(-t * 0.9)
		return (r * 0.75 + signf(sin(TAU * lerpf(160.0, 70.0, t / 2.2) * t)) * 0.18 + sin(TAU * 55.0 * t) * 0.4) * env)
	streams["boom"] = _make(1.6, func(t: float, r: float) -> float:
		return (r * 0.95 + sin(TAU * 40.0 * t) * 0.7) * exp(-t * 2.6) * minf(1.0, t * 200.0))
	streams["grab"] = _make(0.08, func(t: float, r: float) -> float:
		return r * 0.3 * exp(-t * 60.0) + sin(TAU * 240.0 * t) * 0.3 * exp(-t * 45.0))
	streams["fizz"] = _make(0.3, func(t: float, r: float) -> float:
		return r * 0.4 * (1.0 - t / 0.3) + sin(TAU * lerpf(700.0, 200.0, t / 0.3) * t) * 0.15 * (1.0 - t / 0.3))
	streams["return"] = _make(0.35, func(t: float, _r: float) -> float:
		return sin(TAU * lerpf(500.0, 1000.0, t / 0.35) * t) * 0.2 * sin(PI * t / 0.35))
	for i in 16:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 6.0
		p.max_distance = 400.0
		add_child(p)
		pool.append(p)


func _make(length: float, gen: Callable) -> AudioStreamWAV:
	var n := int(length * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(length)
	var lp := 0.0
	for i in n:
		var r := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, r, 0.25)  # softer noise
		var v: float = gen.call(float(i) / RATE, lp * 2.0)
		data.encode_s16(i * 2, int(clampf(v, -1.0, 1.0) * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = data
	return w


func play(name: String, pos: Vector3, db := 0.0, pitch := 1.0) -> void:
	if not streams.has(name):
		return
	var p := pool[next]
	next = (next + 1) % pool.size()
	p.stream = streams[name]
	p.global_position = pos
	p.volume_db = db
	p.pitch_scale = pitch * randf_range(0.95, 1.05)
	p.play()


## Plays a sound and returns its player, so a long one (the charge-up) can be stopped early.
func play_held(name: String, pos: Vector3, db := 0.0) -> AudioStreamPlayer3D:
	play(name, pos, db, 1.0)
	return pool[(next + pool.size() - 1) % pool.size()]
