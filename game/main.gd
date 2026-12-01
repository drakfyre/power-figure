extends Node3D
## Power Figure: a pocket-size martial artist for Quest.
## Squeeze grip near the figure to pick it up, hold trigger to power up, release to fire
## the Spirit Wave. Boulders out on the plain explode and grow back.
## Desktop test run (no headset): godot-gpu --xr-mode off --path . -- --shots=<dir>

const Figure := preload("res://figure.gd")
const Sfx := preload("res://sfx.gd")
const FlatUI := preload("res://flat_ui.gd")
const HANDS := ["left_hand", "right_hand"]
const STAND := Vector3(0.0, 1.0, -0.4)   # top of the display stand
const CHARGE_TIME := 1.8
const MIN_CHARGE := 0.12
const GRAB_DIST := 0.16

const BEAM_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform vec4 col : source_color = vec4(0.3, 0.65, 1.0, 1.0);
uniform float r0 = 0.02;
uniform float r1 = 0.4;
uniform float len = 10.0;
uniform float power = 1.0;
uniform float edge = 2.0;
varying float t;
void vertex() {
	t = VERTEX.y + 0.5;
	float r = mix(r0, r1, sqrt(t)) * (1.0 + 0.14 * sin(TIME * 45.0 - t * len * 1.5));
	VERTEX.xz *= r;
}
void fragment() {
	float f = abs(dot(NORMAL, VIEW));
	float core = pow(f, edge);
	float streak = 0.7 + 0.3 * sin(t * len * 4.0 - TIME * 70.0);
	ALBEDO = mix(col.rgb, vec3(1.0), core * core * 0.7) * (0.12 + core * 0.9) * streak * power;
}
"""

var xr: XRInterface
var origin: XROrigin3D
var camera: Camera3D
var sfx: Node
var figure: Node3D
var hand_nodes: Array[Node3D] = []
var hand := [Transform3D(), Transform3D()]
var aim := [Basis(), Basis()]
var hand_ok := [false, false]
var grip := [0.0, 0.0]
var trigger := [0.0, 0.0]
var prev_grip := [0.0, 0.0]
var stick := [Vector2.ZERO, Vector2.ZERO]
var snap_ready := true
const WALK_SPEED := 2.0
const SNAP := deg_to_rad(30.0)

var holder := -1
var returning := 0.0
var return_from := Transform3D()
var charge := 0.0
var charging := false
var charge_snd: AudioStreamPlayer3D
var fire_t := 0.0
var fire_len := 0.0
var fire_power := 0.0
var recoil := 0.0
var buzz := 0.0

var beam: Node3D
var beam_core: MeshInstance3D
var beam_glow: MeshInstance3D
var core_mat: ShaderMaterial
var glow_mat: ShaderMaterial
var impact: MeshInstance3D
var impact_mat: ShaderMaterial
var impact_light: OmniLight3D
var boulders := []   # {body, home, r, dead, respawn}
var effects := []    # {node, mat, life, max, grow}
var blasted := 0
var score: Label3D
var stand_tf := Transform3D(Basis(Vector3.UP, -0.5), STAND)
var rng := RandomNumberGenerator.new()
var shots_dir := ""
var sim := false
var flat := false     # phone / browser: no headset, figure held in front of the camera
var pitch := 0.0
var flat_test := ""
var ui: Control


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shots="):
			shots_dir = a.substr(8)
		if a.begins_with("--flat-shots="):
			flat_test = a.substr(13)
	_start_xr()
	sfx = Sfx.new()
	add_child(sfx)
	_build_world()
	origin = XROrigin3D.new()
	add_child(origin)
	if xr != null:
		camera = XRCamera3D.new()
		origin.add_child(camera)
	elif shots_dir == "":
		flat = true
		camera = Camera3D.new()
		origin.add_child(camera)
		camera.position = Vector3(0, 1.6, 0)
		camera.fov = 70.0
		origin.position = Vector3(0, 0, 0.3)
	else:
		camera = Camera3D.new()
		add_child(camera)
		camera.position = Vector3(0, 1.6, 0.3)
	camera.near = 0.03
	camera.far = 900.0
	camera.current = true
	for i in 2:
		var hn := Node3D.new()
		var mi := MeshInstance3D.new()
		var m := CapsuleMesh.new()
		m.radius = 0.022
		m.height = 0.1
		mi.mesh = m
		mi.rotation.x = PI / 2
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.85, 0.5, 0.75)
		mi.material_override = mat
		hn.add_child(mi)
		origin.add_child(hn)
		hand_nodes.append(hn)
	figure = Figure.new()
	add_child(figure)
	figure.transform = stand_tf
	_build_beam()
	if flat:
		var layer := CanvasLayer.new()
		add_child(layer)
		ui = FlatUI.new()
		ui.main = self
		layer.add_child(ui)
		hand_ok[1] = true
		holder = 1
		_flat_hand()
		score.visible = false
	if shots_dir != "":
		_run_script()
	elif flat and flat_test != "":
		_run_flat_test()


func _start_xr() -> void:
	xr = XRServer.find_interface("OpenXR")
	if xr != null and xr.is_initialized():
		get_viewport().use_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		# OpenXRInterface isn't compiled into the web export, so reach it dynamically
		var oxr: Object = xr
		if oxr.has_signal("session_begun"):
			oxr.connect("session_begun", func() -> void:
				var rates: Array = oxr.call("get_available_display_refresh_rates")
				if 90.0 in rates:
					oxr.set("display_refresh_rate", 90.0)
				Engine.max_fps = 0)
	else:
		xr = null
		print("OpenXR not available: desktop mode")


# ---------- world ----------

func _mat(c: Color, rough := 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	return m


func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.2, 0.42, 0.85)
	sm.sky_horizon_color = Color(0.78, 0.82, 0.9)
	sm.ground_horizon_color = Color(0.6, 0.55, 0.45)
	sm.ground_bottom_color = Color(0.3, 0.27, 0.2)
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.75, 0.8, 0.88)
	env.fog_density = 0.004
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-48), deg_to_rad(35), 0)
	sun.light_energy = 1.1
	add_child(sun)

	# ground
	var g := StaticBody3D.new()
	var gc := CollisionShape3D.new()
	gc.shape = WorldBoundaryShape3D.new()
	g.add_child(gc)
	var gm := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(800, 800)
	gm.mesh = pm
	gm.material_override = _mat(Color(0.52, 0.55, 0.32))
	g.add_child(gm)
	add_child(g)

	var rock := _mat(Color(0.55, 0.42, 0.32))
	# distant mesas
	rng.seed = 7
	for k in 9:
		var a := lerpf(-1.4, 1.4, k / 8.0) + rng.randf_range(-0.1, 0.1)
		var d := rng.randf_range(110, 220)
		var h := rng.randf_range(25, 60)
		var mi := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = rng.randf_range(14, 30)
		cm.bottom_radius = cm.top_radius * 1.25
		cm.height = h
		cm.radial_segments = 9
		mi.mesh = cm
		mi.material_override = rock
		mi.position = Vector3(sin(a) * d, h * 0.5, -cos(a) * d)
		add_child(mi)

	# the display stand
	var stand := MeshInstance3D.new()
	var sc := CylinderMesh.new()
	sc.top_radius = 0.09
	sc.bottom_radius = 0.16
	sc.height = STAND.y
	stand.mesh = sc
	stand.material_override = _mat(Color(0.25, 0.22, 0.3), 0.4)
	stand.position = Vector3(STAND.x, STAND.y * 0.5, STAND.z)
	add_child(stand)

	score = Label3D.new()
	score.pixel_size = 0.0012
	score.font_size = 48
	score.outline_size = 12
	score.position = STAND + Vector3(0, 0.42, -0.25)
	score.text = "Grab the figure (grip)\nHold trigger to power up, release to fire!"
	add_child(score)

	# boulders to blast
	var places := [Vector3(-5, 0, -11), Vector3(3, 0, -14), Vector3(10, 0, -21), Vector3(-13, 0, -24),
			Vector3(0, 0, -32), Vector3(17, 0, -12), Vector3(-19, 0, -9), Vector3(-7, 0, -45),
			Vector3(24, 0, -38)]
	for p in places:
		var r := rng.randf_range(1.0, 2.4)
		var b := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var ss := SphereShape3D.new()
		ss.radius = r
		cs.shape = ss
		b.add_child(cs)
		var m := MeshInstance3D.new()
		var sp := SphereMesh.new()
		sp.radius = r
		sp.height = r * 2
		sp.radial_segments = 9
		sp.rings = 5
		m.mesh = sp
		m.scale = Vector3(rng.randf_range(1.0, 1.25), rng.randf_range(0.75, 0.95), rng.randf_range(0.9, 1.2))
		m.rotation.y = rng.randf() * TAU
		var bm := _mat(Color(0.5, 0.45, 0.4).lerp(Color(0.62, 0.5, 0.38), rng.randf()))
		m.material_override = bm
		b.add_child(m)
		var home: Vector3 = p + Vector3(0, r * 0.7, 0)
		b.position = home
		add_child(b)
		boulders.append({"body": b, "home": home, "r": r, "dead": false, "respawn": 0.0, "mat": bm})


func _beam_mat(col: Color, edge: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = BEAM_SHADER
	m.set_shader_parameter("col", col)
	m.set_shader_parameter("edge", edge)
	return m


func _build_beam() -> void:
	beam = Node3D.new()
	add_child(beam)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 1.0
	cyl.radial_segments = 24
	cyl.rings = 24
	core_mat = _beam_mat(Color(0.3, 0.65, 1.0), 2.5)
	glow_mat = _beam_mat(Color(0.05, 0.2, 0.75), 1.0)
	beam_core = MeshInstance3D.new()
	beam_core.mesh = cyl
	beam_core.material_override = core_mat
	beam.add_child(beam_core)
	beam_glow = MeshInstance3D.new()
	beam_glow.mesh = cyl
	beam_glow.material_override = glow_mat
	beam.add_child(beam_glow)
	beam.visible = false
	impact_mat = ShaderMaterial.new()
	impact_mat.shader = figure.aura_mat.shader
	impact_mat.set_shader_parameter("col", Color(0.5, 0.8, 1.0))
	impact = MeshInstance3D.new()
	var s := SphereMesh.new()
	impact.mesh = s
	impact.material_override = impact_mat
	impact.visible = false
	add_child(impact)
	impact_light = OmniLight3D.new()
	impact_light.light_color = Color(0.5, 0.8, 1.0)
	impact_light.light_energy = 0.0
	add_child(impact_light)


# ---------- input ----------

static func _f(v: Variant) -> float:
	if v == null:
		return 0.0
	if v is bool:
		return 1.0 if v else 0.0
	return float(v)


func _read_xr() -> void:
	if sim or xr == null:
		return
	for i in 2:
		var tr := XRServer.get_tracker(HANDS[i]) as XRPositionalTracker
		hand_ok[i] = false
		if tr == null:
			continue
		for pn in ["grip", "grip_pose", "default"]:
			var pose := tr.get_pose(pn)
			if pose != null and pose.has_tracking_data:
				hand[i] = pose.get_adjusted_transform()
				hand_ok[i] = true
				break
		var ap := tr.get_pose("aim")
		if ap == null or not ap.has_tracking_data:
			ap = tr.get_pose("aim_pose")
		if ap != null and ap.has_tracking_data:
			aim[i] = ap.get_adjusted_transform().basis.orthonormalized()
		else:
			aim[i] = (hand[i] as Transform3D).basis.orthonormalized() * Basis(Vector3.RIGHT, -0.7)
		var ct := tr as XRControllerTracker
		if ct == null:
			continue
		grip[i] = _f(ct.get_input("grip"))
		trigger[i] = _f(ct.get_input("trigger"))
		var st: Variant = ct.get_input("primary")
		stick[i] = st if st is Vector2 else Vector2.ZERO


func haptic(i: int, amp: float, secs: float) -> void:
	if flat and amp >= 0.5:
		Input.vibrate_handheld(int(secs * 1000.0), amp)
		return
	if xr == null or i < 0:
		return
	xr.trigger_haptic_pulse("haptic", HANDS[i], 0.0, amp, secs, 0.0)


func _hand_w(i: int) -> Transform3D:
	return origin.global_transform * (hand[i] as Transform3D)


# ---------- per-frame ----------

func _process(dt: float) -> void:
	dt = minf(dt, 0.05)
	_read_xr()
	_locomotion(dt)
	if flat:
		_flat_hand()
	for i in 2:
		hand_nodes[i].transform = hand[i]
		hand_nodes[i].visible = hand_ok[i] and holder != i
	if fire_t <= 0.0 and not charging and score.text.begins_with("Grab"):
		score.text = "Walk: left stick   Turn: right stick\nGrab the figure (grip)\nHold trigger to power up, release to fire!"

	# grab / release
	for i in 2:
		if hand_ok[i] and grip[i] > 0.6 and prev_grip[i] <= 0.6 and holder == -1:
			var c: Vector3 = figure.global_position + figure.global_transform.basis.y * 0.1
			if _hand_w(i).origin.distance_to(c) < GRAB_DIST:
				holder = i
				returning = 0.0
				sfx.play("grab", c, -4.0)
				haptic(i, 0.6, 0.05)
		if holder == i and (grip[i] < 0.4 or not hand_ok[i]):
			holder = -1
			_stop_charge()
			returning = 0.01
			return_from = figure.global_transform
			sfx.play("return", figure.global_position, -8.0)
		prev_grip[i] = grip[i]

	# where the figure is
	if holder >= 0:
		var hw := _hand_w(holder)
		var b: Basis = origin.global_transform.basis * (aim[holder] as Basis)
		recoil = lerpf(recoil, 0.0, minf(1.0, dt * 10.0))
		figure.global_transform = Transform3D(b, hw.origin + b.y * 0.045 + b.z * (0.01 + recoil))
	elif returning > 0.0:
		returning += dt / 0.6
		var k := smoothstep(0.0, 1.0, minf(returning, 1.0))
		var tf := return_from.interpolate_with(stand_tf, k)
		tf.origin += Vector3.UP * sin(k * PI) * 0.12
		figure.global_transform = tf
		if returning >= 1.0:
			returning = 0.0

	# charging
	if holder >= 0 and fire_t <= 0.0:
		if trigger[holder] > 0.5:
			if not charging:
				charging = true
				charge_snd = sfx.play_held("charge", figure.global_position, -2.0)
			charge = minf(1.0, charge + dt / CHARGE_TIME)
			buzz -= dt
			if buzz <= 0.0:
				buzz = lerpf(0.18, 0.05, charge)
				haptic(holder, 0.15 + 0.6 * charge, 0.04)
		elif charging and trigger[holder] < 0.3:
			if charge >= MIN_CHARGE:
				_fire()
			else:
				sfx.play("fizz", figure.global_position, -6.0)
			_stop_charge()

	var mode := 0
	var p := 0.0
	if fire_t > 0.0:
		mode = 2
		p = fire_power
	elif charging:
		mode = 1
		p = charge
	figure.update(dt, mode, p)
	_update_beam(dt)
	_update_world(dt)


## Left stick walks (head-relative), right stick snap-turns 30 degrees around the head.
func _locomotion(dt: float) -> void:
	if sim:
		return
	var mv: Vector2 = stick[0]
	if mv.length() > 0.15:
		var b := camera.global_transform.basis
		var fwd := -b.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right := Vector3(-fwd.z, 0, fwd.x)
		origin.global_position += (right * mv.x + fwd * mv.y) * WALK_SPEED * dt
	var tx: float = stick[1].x
	if absf(tx) > 0.7 and snap_ready:
		snap_ready = false
		var pivot := camera.global_position
		var rot := Transform3D(Basis(Vector3.UP, -SNAP * signf(tx)), Vector3.ZERO)
		var t := origin.global_transform
		t.origin -= pivot
		t = rot * t
		t.origin += pivot
		origin.global_transform = t
	elif absf(tx) < 0.3:
		snap_ready = true


## Flat mode: aim with drags (yaw turns the origin, pitch tilts the camera).
func look(d: Vector2) -> void:
	origin.rotate_y(-d.x)
	pitch = clampf(pitch - d.y, -1.2, 1.2)
	camera.rotation.x = pitch


## Flat mode: the figure is held out at the lower right of the view, aimed at whatever
## the crosshair is on, so the wave lands where you point.
func _flat_hand() -> void:
	var ct := camera.global_transform
	var hp := ct * Vector3(0.13, -0.19, -0.6)
	var q := PhysicsRayQueryParameters3D.create(ct.origin, ct.origin - ct.basis.z * 150.0)
	q.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var target: Vector3 = hit.position if not hit.is_empty() else ct.origin - ct.basis.z * 150.0
	var up := ct.basis.y
	var b := Basis.looking_at(target - hp, up)
	# the figure stands on the hand 4.5 cm above the grip point; undo that so it sits at hp
	hp -= b.y * 0.045
	var inv := origin.global_transform.affine_inverse()
	hand[1] = inv * Transform3D(Basis(), hp)
	aim[1] = inv.basis * b
	grip[1] = 1.0
	prev_grip[1] = 1.0


func _stop_charge() -> void:
	charging = false
	charge = 0.0
	if charge_snd != null and charge_snd.stream == sfx.streams["charge"]:
		charge_snd.stop()
	charge_snd = null


func _fire() -> void:
	fire_power = charge
	fire_len = 0.6 + 1.6 * charge
	fire_t = fire_len
	recoil = 0.03 + 0.05 * charge
	sfx.play("fire", figure.global_position, -2.0 + 4.0 * charge, 1.15 - 0.3 * charge)
	haptic(holder, 1.0, 0.25)


func _update_beam(dt: float) -> void:
	if fire_t <= 0.0:
		beam.visible = false
		impact.visible = false
		impact_light.light_energy = 0.0
		return
	fire_t -= dt
	var age := fire_len - fire_t
	var fade := smoothstep(0.0, 0.08, age) * smoothstep(0.0, 0.35, fire_t)
	var from: Vector3 = figure.ball_pos()
	var dir: Vector3 = figure.forward()
	# the beam front races out instead of appearing all at once
	var reach := minf(150.0, age * 160.0)
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * reach)
	q.collision_mask = 1
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	var length := reach
	if not hit.is_empty():
		length = from.distance_to(hit.position)
		_on_beam_hit(hit, dir)
	length = maxf(length, 0.01)
	var x := dir.cross(Vector3.UP)
	if x.length() < 0.01:
		x = Vector3.RIGHT
	x = x.normalized()
	var z := x.cross(dir).normalized()
	beam.global_transform = Transform3D(Basis(x, dir * length, z), from + dir * length * 0.5)
	beam.visible = true
	var p := fire_power
	var r0 := 0.008 + 0.014 * p
	var r1 := clampf(length * 0.012, 0.04, 0.6) * (0.6 + 0.8 * p)
	for m in [core_mat, glow_mat]:
		m.set_shader_parameter("len", length)
		m.set_shader_parameter("power", fade)
	core_mat.set_shader_parameter("r0", r0)
	core_mat.set_shader_parameter("r1", r1)
	glow_mat.set_shader_parameter("r0", r0 * 2.2)
	glow_mat.set_shader_parameter("r1", r1 * 1.7)
	if hit.is_empty():
		impact.visible = false
		impact_light.light_energy = 0.0
	else:
		impact.visible = true
		var s := r1 * (1.6 + 0.4 * sin(age * 50.0))
		impact.global_position = hit.position
		impact.scale = Vector3.ONE * s
		impact_mat.set_shader_parameter("power", fade * 0.6)
		impact_light.global_position = hit.position - dir * 0.5
		impact_light.light_energy = 6.0 * fade
		impact_light.omni_range = 4.0 + 6.0 * p
	if holder >= 0 and fmod(age, 0.1) < dt:
		haptic(holder, 0.35 + 0.5 * p * fade, 0.08)


func _on_beam_hit(hit: Dictionary, dir: Vector3) -> void:
	for b in boulders:
		if b.body == hit.collider and not b.dead:
			_explode(b, dir)
			return


func _explode(b: Dictionary, dir: Vector3) -> void:
	b.dead = true
	b.respawn = 5.0
	var body: StaticBody3D = b.body
	body.visible = false
	body.collision_layer = 0
	var r: float = b.r
	var c: Vector3 = b.home
	blasted += 1
	score.text = "Boulders blasted: %d" % blasted
	sfx.play("boom", c, 6.0, 1.2 - r * 0.15)
	if holder >= 0:
		haptic(holder, 1.0, 0.3)
	for k in 14:
		var rb := RigidBody3D.new()
		var sz := Vector3(rng.randf_range(0.2, 0.5), rng.randf_range(0.2, 0.45), rng.randf_range(0.2, 0.5)) * r
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = sz
		cs.shape = bs
		rb.add_child(cs)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = sz
		mi.mesh = bm
		mi.material_override = b.mat
		rb.add_child(mi)
		rb.collision_layer = 2
		rb.collision_mask = 1
		var off := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.3, 1), rng.randf_range(-1, 1)).normalized()
		add_child(rb)
		rb.global_position = c + off * r * 0.5
		rb.linear_velocity = (off + dir * 0.7) * rng.randf_range(5, 13) + Vector3.UP * rng.randf_range(3, 8)
		rb.angular_velocity = Vector3(rng.randf_range(-8, 8), rng.randf_range(-8, 8), rng.randf_range(-8, 8))
		effects.append({"node": rb, "life": 0.0, "max": rng.randf_range(2.5, 4.0), "kind": "chunk"})
	# flash
	var f := MeshInstance3D.new()
	f.mesh = SphereMesh.new()
	var fm := ShaderMaterial.new()
	fm.shader = figure.aura_mat.shader
	fm.set_shader_parameter("col", Color(1.0, 0.55, 0.25))
	f.material_override = fm
	add_child(f)
	f.global_position = c
	var fl := OmniLight3D.new()
	fl.light_color = Color(1.0, 0.7, 0.4)
	fl.omni_range = r * 8.0
	f.add_child(fl)
	effects.append({"node": f, "mat": fm, "light": fl, "life": 0.0, "max": 0.7, "kind": "flash", "r": r})


func _update_world(dt: float) -> void:
	for b in boulders:
		if b.dead:
			b.respawn -= dt
			var body: StaticBody3D = b.body
			if b.respawn <= 0.0:
				b.dead = false
				body.visible = true
				body.collision_layer = 1
				body.scale = Vector3.ONE * 0.01
			continue
		var bd: StaticBody3D = b.body
		if bd.scale.x < 1.0:
			bd.scale = Vector3.ONE * minf(1.0, bd.scale.x + dt * 1.5)
	var keep := []
	for e in effects:
		e.life += dt
		var k: float = e.life / e.max
		if k >= 1.0:
			e.node.queue_free()
			continue
		if e.kind == "flash":
			e.node.scale = Vector3.ONE * e.r * (0.8 + 1.6 * sqrt(k))
			e.mat.set_shader_parameter("power", (1.0 - k) * 0.8)
			e.light.light_energy = 8.0 * (1.0 - k)
		elif k > 0.8:
			e.node.scale = Vector3.ONE * maxf(0.01, (1.0 - k) * 5.0)
		keep.append(e)
	effects = keep


# ---------- desktop test ----------

func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(shots_dir.path_join(name + ".png"))
	print("shot ", name)


func _run_script() -> void:
	sim = true
	DirAccess.make_dir_recursive_absolute(shots_dir)
	var fails := 0
	camera.position = Vector3(0.32, 1.22, 0.05)
	camera.look_at(Vector3(-0.05, 1.08, -0.5))
	await _wait(0.5)
	await _shot("01_on_stand")
	# reach for the figure with the right hand and squeeze grip
	var target: Vector3 = (boulders[1].home as Vector3)
	var hp := STAND + Vector3(0, 0.05, 0.02)
	hand_ok[1] = true
	hand[1] = Transform3D(Basis(), hp)
	aim[1] = Basis.looking_at(target - hp, Vector3.UP)
	await _wait(0.1)
	grip[1] = 1.0
	await _wait(0.2)
	print("CHECK grabbed: ", "PASS" if holder == 1 else "FAIL")
	fails += int(holder != 1)
	hp = Vector3(0.05, 1.15, -0.3)
	hand[1] = Transform3D(Basis(), hp)
	aim[1] = Basis.looking_at(target - hp, Vector3.UP)
	await _wait(0.3)
	await _shot("02_held")
	trigger[1] = 1.0
	await _wait(1.0)
	await _shot("03_charging")
	await _wait(1.0)
	print("CHECK full charge: ", "PASS" if charge >= 0.99 else "FAIL (%.2f)" % charge)
	fails += int(charge < 0.99)
	trigger[1] = 0.0
	await _wait(0.3)
	await _shot("04_beam")
	camera.position = Vector3(1.6, 1.8, 1.5)
	camera.look_at(target.lerp(hp, 0.6))
	await _wait(0.12)
	await _shot("05_beam_wide")
	await _wait(0.6)
	await _shot("06_boom")
	print("CHECK boulder blasted: ", "PASS" if blasted >= 1 else "FAIL")
	fails += int(blasted < 1)
	grip[1] = 0.0
	await _wait(1.0)
	print("CHECK returned to stand: ", "PASS" if figure.global_position.distance_to(STAND) < 0.01 else "FAIL")
	fails += int(figure.global_position.distance_to(STAND) >= 0.01)
	print("RESULT: ", "ALL PASS" if fails == 0 else "%d FAIL" % fails)
	get_tree().quit()


## Phone-mode check: godot-gpu --path . -- --flat-shots=<dir>
func _run_flat_test() -> void:
	shots_dir = flat_test
	DirAccess.make_dir_recursive_absolute(shots_dir)
	await _wait(0.6)
	await _shot("f1_start")
	var d: Vector3 = ((boulders[0].home as Vector3) - camera.global_position).normalized()
	origin.rotation.y = atan2(-d.x, -d.z)  # aim the crosshair at the near boulder
	pitch = 0.0
	look(Vector2(0, -asin(d.y)))
	await _wait(0.3)
	ui.btn_idx = 99  # a finger held on POWER
	await _wait(1.3)
	await _shot("f2_charging")
	ui.btn_idx = -1
	await _wait(0.35)
	await _shot("f3_fire")
	await _wait(0.7)
	await _shot("f4_boom")
	print("CHECK flat blast: ", "PASS" if blasted >= 1 else "FAIL")
	get_tree().quit()
