extends Control
## Touch / mouse / keyboard controls for the flat-screen (phone + browser) version.
## Left thumb: walk joystick (bottom-left). Right thumb: hold the POWER button to charge,
## release to fire. Drag anywhere else to aim. Keyboard: WASD walk, arrows aim, Space charges.

const JOY_R := 70.0
var main: Node
var joy_idx := -1
var joy_center := Vector2.ZERO
var joy_vec := Vector2.ZERO
var btn_idx := -1
var look_idx := -1


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _btn_center() -> Vector2:
	return Vector2(size.x - 120.0, size.y - 120.0)


func _joy_home() -> Vector2:
	return Vector2(120.0, size.y - 120.0)


func _input(e: InputEvent) -> void:
	if e is InputEventScreenTouch:
		if e.pressed:
			if e.position.distance_to(_btn_center()) < 105.0 and btn_idx == -1:
				btn_idx = e.index
			elif e.position.x < size.x * 0.4 and e.position.y > size.y * 0.45 and joy_idx == -1:
				joy_idx = e.index
				joy_center = e.position
				joy_vec = Vector2.ZERO
			elif look_idx == -1:
				look_idx = e.index
		else:
			if e.index == btn_idx:
				btn_idx = -1
			if e.index == joy_idx:
				joy_idx = -1
				joy_vec = Vector2.ZERO
			if e.index == look_idx:
				look_idx = -1
	elif e is InputEventScreenDrag:
		if e.index == joy_idx:
			joy_vec = ((e.position - joy_center) / JOY_R).limit_length(1.0)
		elif e.index == look_idx:
			main.look(e.relative * 0.005)


func _process(dt: float) -> void:
	size = get_viewport_rect().size
	var kb := Vector2(float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A)),
			float(Input.is_key_pressed(KEY_W)) - float(Input.is_key_pressed(KEY_S)))
	var v := Vector2(joy_vec.x, -joy_vec.y)
	if kb != Vector2.ZERO:
		v = kb.normalized()
	main.stick[0] = v
	var ak := Vector2(float(Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_LEFT)),
			float(Input.is_key_pressed(KEY_DOWN)) - float(Input.is_key_pressed(KEY_UP)))
	if ak != Vector2.ZERO:
		main.look(ak * dt * 1.8)
	main.trigger[1] = 1.0 if (btn_idx != -1 or Input.is_key_pressed(KEY_SPACE)) else 0.0
	queue_redraw()


func _draw() -> void:
	var font := get_theme_default_font()
	# joystick
	var jc := joy_center if joy_idx != -1 else _joy_home()
	draw_circle(jc, JOY_R, Color(1, 1, 1, 0.12))
	draw_arc(jc, JOY_R, 0, TAU, 48, Color(1, 1, 1, 0.45), 3.0, true)
	draw_circle(jc + joy_vec * JOY_R, 30.0, Color(1, 1, 1, 0.5))
	draw_string(font, jc + Vector2(-30, JOY_R + 24), "WALK", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, 0.7))
	# power button with the charge filling up around it
	var bc := _btn_center()
	var held := btn_idx != -1 or Input.is_key_pressed(KEY_SPACE)
	draw_circle(bc, 80.0, Color(0.2, 0.55, 1.0, 0.55 if held else 0.3))
	draw_arc(bc, 80.0, 0, TAU, 64, Color(0.7, 0.9, 1.0, 0.7), 3.0, true)
	var c: float = main.charge
	if c > 0.0:
		draw_arc(bc, 90.0, -PI / 2, -PI / 2 + TAU * c, 64, Color(0.6, 0.95, 1.0, 0.95), 10.0, true)
	draw_string(font, bc + Vector2(-80, 8), "POWER", HORIZONTAL_ALIGNMENT_CENTER, 160, 26, Color.WHITE)
	draw_string(font, bc + Vector2(-80, 34), "hold, release!", HORIZONTAL_ALIGNMENT_CENTER, 160, 14, Color(1, 1, 1, 0.8))
	# crosshair + score
	var mid := size * 0.5
	draw_circle(mid, 3.0, Color(1, 1, 1, 0.7))
	draw_string(font, Vector2(16, 34), "Boulders blasted: %d" % main.blasted, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.WHITE)
	draw_string(font, Vector2(16, 58), "Drag to aim", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1, 0.75))
