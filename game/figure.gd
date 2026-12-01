extends Node3D
## The action figure: an original spiky-haired martial artist on a little display base,
## built from primitives at human scale (1.8 m) and shrunk to ~22 cm.
## Facing -Z. The root is unscaled; `model` carries the scale.
## update(dt, mode, power): mode 0 = idle stance, 1 = charging (hands cupped at the hip),
## 2 = firing (arms thrust forward). power 0..1 drives the hair, aura and energy ball.

const S := 0.12

const AURA_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;
uniform vec4 col : source_color = vec4(0.35, 0.75, 1.0, 1.0);
uniform float power = 0.0;
varying vec3 lp;
void vertex() {
	lp = VERTEX;
	float a = atan(VERTEX.x, VERTEX.z);
	float w = sin(VERTEX.y * 9.0 - TIME * 13.0 + a * 5.0) * 0.5 + 0.5;
	VERTEX += NORMAL * w * 0.12 * power;
	VERTEX.y += max(VERTEX.y, 0.0) * w * 0.5 * power;
}
void fragment() {
	float f = 1.0 - abs(dot(NORMAL, VIEW));
	float flick = 0.65 + 0.35 * sin(TIME * 27.0 + lp.y * 14.0 + lp.x * 9.0);
	ALBEDO = col.rgb * pow(f, 1.6) * power * flick * 1.4;
}
"""

var model: Node3D
var torso: Node3D
var sh: Array[Node3D] = [null, null]   # shoulder pivots (0 = left, 1 = right)
var el: Array[Node3D] = [null, null]   # elbow pivots
var fist: Array[Node3D] = [null, null]
var hair_mat: StandardMaterial3D
var aura_mat: ShaderMaterial
var ball: Node3D
var ball_glow_mat: ShaderMaterial
var light: OmniLight3D
var t := 0.0
var power_shown := 0.0

# poses: [shoulder euler L, shoulder euler R, elbow L, elbow R, torso yaw]
const POSES := [
	[Vector3(0.55, 0, -0.3), Vector3(0.75, 0, 0.25), 1.7, 1.5, 0.0],         # fighting stance
	[Vector3(-0.35, 0, 0.55), Vector3(-0.55, 0, 0.12), 1.35, 1.1, 0.45],      # cupped at right hip
	[Vector3(1.5, 0, 0.32), Vector3(1.5, 0, -0.32), 0.05, 0.05, 0.0],         # thrust forward
]


func _ready() -> void:
	model = Node3D.new()
	model.scale = Vector3.ONE * S
	add_child(model)
	_build()


static func basis_y(d: Vector3) -> Basis:
	d = d.normalized()
	var ref := Vector3.FORWARD if absf(d.dot(Vector3.UP)) > 0.95 else Vector3.UP
	var x := ref.cross(d).normalized()
	return Basis(x, d, x.cross(d).normalized())


func _mat(c: Color, rough := 0.65, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func _add(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, b := Basis()) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = Transform3D(b, pos)
	parent.add_child(mi)
	return mi


func _cap(r: float, h: float) -> CapsuleMesh:
	var m := CapsuleMesh.new()
	m.radius = r
	m.height = h
	m.radial_segments = 16
	m.rings = 6
	return m


func _box(x: float, y: float, z: float) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = Vector3(x, y, z)
	return m


func _cyl(r_top: float, r_bot: float, h: float, seg := 20) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = r_top
	m.bottom_radius = r_bot
	m.height = h
	m.radial_segments = seg
	m.rings = 1
	return m


func _sphere(r: float) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	m.radial_segments = 20
	m.rings = 10
	return m


func _build() -> void:
	var skin := _mat(Color(0.96, 0.76, 0.6), 0.55)
	var gi := _mat(Color(0.13, 0.17, 0.48), 0.8)        # deep blue gi
	var accent := _mat(Color(0.92, 0.42, 0.1), 0.7)     # orange undershirt, sash, wristbands
	var boot := _mat(Color(0.55, 0.12, 0.14), 0.5)
	var dark := _mat(Color(0.03, 0.03, 0.05), 0.4)
	var base_m := _mat(Color(0.12, 0.12, 0.14), 0.25, 0.6)
	hair_mat = _mat(Color(0.04, 0.04, 0.06), 0.45)
	hair_mat.emission_enabled = true
	hair_mat.emission = Color(0.5, 0.85, 1.0)
	hair_mat.emission_energy_multiplier = 0.0

	# display base
	_add(model, _cyl(0.5, 0.55, 0.1, 32), base_m, Vector3(0, 0.05, 0))
	_add(model, _cyl(0.505, 0.505, 0.02, 32), accent, Vector3(0, 0.09, 0))

	# legs: wide stance
	for side in [-1.0, 1.0]:
		var hip := Node3D.new()
		hip.position = Vector3(0.14 * side, 1.0, 0)
		hip.rotation = Vector3(0.12 * side, 0, 0.2 * side)  # one leg forward, both splayed
		model.add_child(hip)
		_add(hip, _cap(0.13, 0.75), gi, Vector3(0, -0.36, 0))   # baggy gi pants
		_add(hip, _cap(0.09, 0.4), gi, Vector3(0, -0.72, 0))
		_add(hip, _box(0.17, 0.14, 0.3), boot, Vector3(0, -0.93, -0.05))
		_add(hip, _cyl(0.1, 0.1, 0.12), boot, Vector3(0, -0.84, 0))
	# compensate the splay so the feet land on the base
	model.position.y = -0.03 * S

	torso = Node3D.new()
	torso.position = Vector3(0, 1.0, 0)
	model.add_child(torso)
	_add(torso, _box(0.34, 0.12, 0.24), gi, Vector3(0, 0.02, 0))
	_add(torso, _box(0.38, 0.09, 0.26), accent, Vector3(0, 0.0, 0))              # sash
	_add(torso, _box(0.2, 0.05, 0.06), accent, Vector3(0.12, -0.06, -0.12),
			Basis(Vector3.FORWARD, 0.5))                                          # sash knot tail
	_add(torso, _box(0.46, 0.48, 0.27), gi, Vector3(0, 0.3, 0))                  # chest
	_add(torso, _box(0.5, 0.12, 0.29), gi, Vector3(0, 0.52, 0))                  # shoulders
	# orange undershirt showing in the V of the gi
	_add(torso, _box(0.14, 0.22, 0.02), accent, Vector3(0, 0.42, -0.135), Basis(Vector3.FORWARD, PI / 4))
	# emblem circle on the chest
	_add(torso, _cyl(0.045, 0.045, 0.02, 16), _mat(Color(0.95, 0.95, 0.9)), Vector3(-0.13, 0.36, -0.138),
			Basis(Vector3.RIGHT, PI / 2))
	# neck + head
	_add(torso, _cyl(0.06, 0.07, 0.12), skin, Vector3(0, 0.62, 0))
	var head := Node3D.new()
	head.position = Vector3(0, 0.78, -0.01)
	torso.add_child(head)
	_add(head, _sphere(0.14), skin, Vector3.ZERO).scale = Vector3(1, 1.1, 1)
	_add(head, _box(0.09, 0.06, 0.1), skin, Vector3(0, -0.1, -0.05))             # jaw
	for side in [-1.0, 1.0]:
		_add(head, _box(0.045, 0.028, 0.02), dark, Vector3(0.05 * side, 0.015, -0.135),
				Basis(Vector3.FORWARD, -0.25 * side))                            # determined eyes
		_add(head, _box(0.055, 0.012, 0.02), dark, Vector3(0.05 * side, 0.05, -0.135),
				Basis(Vector3.FORWARD, 0.35 * side))                             # brows
		_add(head, _sphere(0.035), skin, Vector3(0.14 * side, 0, 0.0))           # ears
	# spiky hair: cones sprouting from the head (+Z is the back of the head)
	var spikes := [
		[Vector3(0, 1, 0.15), 0.42], [Vector3(0.45, 0.85, 0.2), 0.4], [Vector3(-0.45, 0.85, 0.2), 0.4],
		[Vector3(0.8, 0.5, 0.25), 0.36], [Vector3(-0.8, 0.5, 0.25), 0.36], [Vector3(0.25, 0.7, 0.7), 0.42],
		[Vector3(-0.25, 0.7, 0.7), 0.42], [Vector3(0.55, 0.35, 0.8), 0.36], [Vector3(-0.55, 0.35, 0.8), 0.36],
		[Vector3(0, 0.25, 1), 0.34], [Vector3(0.95, 0.15, 0.2), 0.28], [Vector3(-0.95, 0.15, 0.2), 0.28],
		[Vector3(0.3, 0.8, -0.55), 0.26], [Vector3(-0.1, 0.85, -0.6), 0.28], [Vector3(-0.4, 0.75, -0.5), 0.24],
		[Vector3(0.12, 1, -0.2), 0.36],
	]
	for sp in spikes:
		var d: Vector3 = (sp[0] as Vector3).normalized()
		var h: float = sp[1]
		_add(head, _cyl(0.0, 0.075, h, 10), hair_mat, d * (0.09 + h * 0.5), basis_y(d))

	# arms
	for i in 2:
		var side := -1.0 if i == 0 else 1.0
		var s := Node3D.new()
		s.position = Vector3(0.29 * side, 0.5, 0)
		torso.add_child(s)
		sh[i] = s
		_add(s, _sphere(0.1), gi, Vector3.ZERO)
		_add(s, _cap(0.075, 0.38), skin, Vector3(0, -0.17, 0))
		var e := Node3D.new()
		e.position = Vector3(0, -0.33, 0)
		s.add_child(e)
		el[i] = e
		_add(e, _cap(0.068, 0.34), skin, Vector3(0, -0.15, 0))
		_add(e, _cyl(0.078, 0.078, 0.1), accent, Vector3(0, -0.24, 0))           # wristband
		var f := Node3D.new()
		f.position = Vector3(0, -0.34, 0)
		e.add_child(f)
		fist[i] = f
		_add(f, _sphere(0.075), skin, Vector3.ZERO)

	# power-up aura around the whole figure
	aura_mat = ShaderMaterial.new()
	aura_mat.shader = Shader.new()
	aura_mat.shader.code = AURA_SHADER
	var am := _add(model, _sphere(1.0), aura_mat, Vector3(0, 1.0, 0))
	am.scale = Vector3(0.62, 1.15, 0.62)
	am.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# the energy ball between the hands (unscaled root space, so sizes are in meters)
	ball = Node3D.new()
	add_child(ball)
	var core_m := StandardMaterial3D.new()
	core_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core_m.albedo_color = Color(0.9, 0.97, 1.0)
	_add(ball, _sphere(0.5), core_m, Vector3.ZERO)
	ball_glow_mat = ShaderMaterial.new()
	ball_glow_mat.shader = aura_mat.shader
	ball_glow_mat.set_shader_parameter("col", Color(0.3, 0.65, 1.0))
	_add(ball, _sphere(1.0), ball_glow_mat, Vector3.ZERO)
	light = OmniLight3D.new()
	light.light_color = Color(0.45, 0.75, 1.0)
	light.omni_range = 0.6
	light.light_energy = 0.0
	add_child(light)
	ball.visible = false


func _apply_pose(p: Array, k: float) -> void:
	for i in 2:
		sh[i].rotation = sh[i].rotation.lerp(p[i], k)
		el[i].rotation.x = lerpf(el[i].rotation.x, p[2 + i], k)
	torso.rotation.y = lerpf(torso.rotation.y, p[4], k)


func update(dt: float, mode: int, power: float) -> void:
	t += dt
	_apply_pose(POSES[mode], minf(1.0, dt * (22.0 if mode == 2 else 10.0)))
	power_shown = lerpf(power_shown, power, minf(1.0, dt * 8.0))
	var p := power_shown
	hair_mat.emission_energy_multiplier = p * 2.5
	hair_mat.albedo_color = Color(0.04, 0.04, 0.06).lerp(Color(0.75, 0.92, 1.0), p)
	aura_mat.set_shader_parameter("power", p)
	# trembling with power
	var j := p * p * 0.012
	model.position = Vector3(randf_range(-j, j), -0.03 * S + randf_range(-j, j) * 0.5, randf_range(-j, j)) * S
	ball.visible = mode != 0 and p > 0.02
	if ball.visible:
		var mid: Vector3 = (fist[0].global_position + fist[1].global_position) * 0.5
		if mode == 2:
			mid += forward() * 0.012
		ball.global_position = mid
		var r := (0.006 + 0.022 * p) * (1.0 + 0.12 * sin(t * 40.0))
		if mode == 2:
			r *= 1.5
		ball.scale = Vector3.ONE * r
		ball_glow_mat.set_shader_parameter("power", 1.0)
		light.global_position = mid
	light.light_energy = (p * 2.5 if ball.visible else 0.0) * (1.6 if mode == 2 else 1.0)
	light.omni_range = 0.35 + 0.6 * p


func ball_pos() -> Vector3:
	return ball.global_position


func forward() -> Vector3:
	return -global_transform.basis.z.normalized()
