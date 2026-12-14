extends SceneTree
## The store page's screenshots, taken from the game itself: each shot boots the real app on a
## throwaway save, puts a lock on the bench, lets the game's own scripted hand (the one the tests
## use) pick it, and saves the frame the moment the lock is in the state the shot is about.
## Moments are chosen by what the lock is doing, not by frame numbers, so the shots can be taken
## again after the game changes.
##
## Run it through `tools/store_shots.sh`, which supplies a display: a `--headless` engine draws
## nothing, so there would be nothing to save.
##
##   godot --path src --resolution 1920x1080 --fixed-fps 60 --audio-driver Dummy \
##       -s "$PWD/tools/store_shots.gd" -- <out dir> [shot names...]
##
## Writes `<out dir>/NN.jpg` (1280×720, quality 85) for each shot, in the order of SHOTS.

const OUT_SIZE := Vector2i(1280, 720)
const QUALITY := 0.85
## Frames the moment has to last before the picture is taken, so what is saved is a frame that
## was drawn from it (and the screen's own eased motion has caught up).
const SETTLE_FRAMES := 3
## A shot whose moment has not come within this much game time has failed.
const TIMEOUT := 60.0
## What counts as the pick pushing, in the HUD meters' own units (they read to 0.01).
const MIN_FORCE := 0.05

var _out := ""
var _shots: Array[Dictionary] = []
var _app: Node
var _shot: Dictionary
var _frame := 0
var _clock := 0.0
var _settle := -1
var _hand: RefCounted
var _failures: Array[String] = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("store_shots: give an output folder")
		quit(2)
		return
	_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	var only := args.slice(1)
	for s: Dictionary in _all_shots():
		if only.is_empty() or str(s["name"]) in only:
			_shots.append(s)
	physics_frame.connect(_physics)
	_next_shot()


# ── The shots ───────────────────────────────────────────────────────────────────────────

func _all_shots() -> Array[Dictionary]:
	return [
		# The cover: a spooled five-pin lock half picked on Training — two pins set (teal), the
		# next one binding (amber) with the pick under it, the front view on the left showing
		# that pin pinched at the shear line.
		{
			"file": "01.jpg", "name": "pins", "theme": "drafting", "assist": "training",
			"lock": "halberd-deadbolt", "hand": "pins",
			"ready": func() -> bool: return _pins_picking(2),
		},
		# A disc detainer, the family the README's second picture is of: some gates found.
		{
			"file": "02.jpg", "name": "discs", "theme": "drafting", "assist": "training",
			"lock": "vantage-disc-detainer-6", "hand": "discs",
			"ready": func() -> bool: return _discs_picking(3),
		},
		# The blueprint theme, on Normal: the same kind of lock with no colours and no hints.
		{
			"file": "03.jpg", "name": "blueprint", "theme": "blueprint", "assist": "normal",
			"lock": "kestrel-pro-cylinder", "hand": "pins",
			"ready": func() -> bool: return _pins_picking(3),
		},
		# A combination lock, played by the wheel solver's tape (cut for a Normal deal).
		{
			"file": "04.jpg", "name": "wheels", "theme": "drafting", "assist": "normal",
			"lock": "ironhold-combination-chain", "hand": "wheels",
			"ready": func() -> bool: return _wheels_at(0.5),
		},
		# The first lesson, as a new player sees it: the lesson's words over the lock.
		{
			"file": "05.jpg", "name": "lesson", "theme": "drafting", "assist": "training",
			"lesson": "lesson-1", "hand": "pins",
			"ready": func() -> bool: return _pins_picking(1),
		},
	]


## Pin lock: at least `set` pins set, one binding, and the pick under that pin pushing it up
## (so the force and resistance meters have something to show).
func _pins_picking(set: int) -> bool:
	var session := _pin_session()
	if session == null or session.rig.opened:
		return false
	var rig := session.rig
	var n := 0
	for st in rig.states:
		if st == LockRig.SET:
			n += 1
	return n >= set and rig.binding >= 0 and session.pick_chamber == rig.binding \
		and session.pick_force > MIN_FORCE and session.pick_resistance > MIN_FORCE


## Disc detainer: at least `set` discs set, and the pick turning the one the bar rests on.
func _discs_picking(set: int) -> bool:
	var view: DiscLockView = _app.pick.discs if _app.pick != null else null
	if view == null or view.session.rig.opened:
		return false
	var rig := view.session.rig
	var n := 0
	for st in rig.states:
		if st == LockRig.SET:
			n += 1
	return n >= set and rig.binding >= 0 and view.session.pick_chamber == rig.binding \
		and view.session.pick_force > MIN_FORCE and view.session.pick_resistance > MIN_FORCE


## Wheel lock: once at least `fraction` of its wheels are seated (the HUD's own measure).
func _wheels_at(fraction: float) -> bool:
	var view: WheelLockView = _app.pick.wheels if _app.pick != null else null
	return view != null and not view.opened and float(view.hud()["progress"]) >= fraction


# ── Running them ────────────────────────────────────────────────────────────────────────

func _next_shot() -> void:
	if _app != null:
		_app.queue_free()
		_app = null
	if _shots.is_empty():
		for f in _failures:
			printerr("store_shots: FAILED ", f)
		quit(1 if not _failures.is_empty() else 0)
		return
	_shot = _shots.pop_front()
	_frame = 0
	_clock = 0.0
	_settle = -1
	_hand = null
	# A fresh app on a throwaway save for every shot: nothing one shot did shows in the next.
	_app = (load("res://main.tscn") as PackedScene).instantiate()
	_app.progress = Progress.new(SaveStore.memory())
	_app.progress.update_settings({"theme": _shot["theme"], "assist": _shot["assist"]})
	_app.status = ""
	root.add_child(_app)


## Started a few frames in, so the app has built its first screen and fitted the window.
func _start() -> void:
	if _shot.has("lesson"):
		_app.start_lesson(str(_shot["lesson"]))
	else:
		_app.start_lock(Roster.by_slug(str(_shot["lock"])))
	_app.status = ""
	var pick: PickScreen = _app.pick
	match str(_shot["hand"]):
		"pins":
			pick.pins.scripted = true
			_hand = PinWalker.new(pick.pins.session)
		"discs":
			pick.discs.scripted = true
			_hand = DiscWalker.new(pick.discs.session)
		"wheels":
			var solved: Dictionary = WheelSolver.solve(_app.lock_def, _app.lock_seed,
				{"feather": _app.progress.is_tier_unlocked(3)})
			pick.wheels.play_tape(solved["tape"])


func _pin_session() -> PinSession:
	if _app == null or _app.pick == null or _app.pick.pins == null:
		return null
	return _app.pick.pins.session


func _physics() -> void:
	if _hand == null:
		return
	var dt := 1.0 / Engine.physics_ticks_per_second
	if _hand is PinWalker:
		var s := _pin_session()
		if s != null and s == (_hand as PinWalker).session and not s.rig.opened:
			(_hand as PinWalker).tick(dt)
	elif _hand is DiscWalker:
		var d: DiscWalker = _hand
		if not d.session.rig.opened:
			d.tick(dt)


func _process(delta: float) -> bool:
	if _app == null:
		return false
	_frame += 1
	if _frame == 5:
		_start()
		return false
	if _frame < 5:
		return false
	_clock += delta
	# The lock is not paused for the picture: a paused screen stops reading the hand, and its
	# force and resistance meters drop to nothing mid-push. The hand keeps working instead, and
	# the frame is kept only if the moment is still there once it has been drawn.
	var ready: bool = (_shot["ready"] as Callable).call()
	if not ready:
		_settle = -1
		if _clock > TIMEOUT or _app.screen_name != &"pick":
			_failures.append("%s: its moment never came (screen %s after %.1fs)" % [_shot["name"],
				_app.screen_name, _clock])
			_next_shot()
		return false
	if _settle < 0:
		_settle = SETTLE_FRAMES
	_settle -= 1
	if _settle == 0:
		_save()
		_next_shot()
	return false


func _save() -> void:
	var img := root.get_texture().get_image()
	if img.get_size() != Vector2i(1920, 1080):
		push_warning("store_shots: the window is %s, not 1920×1080" % img.get_size())
	img.convert(Image.FORMAT_RGB8)
	img.resize(OUT_SIZE.x, OUT_SIZE.y, Image.INTERPOLATE_LANCZOS)
	var path := _out.path_join(str(_shot["file"]))
	var err := img.save_jpg(path, QUALITY)
	if err != OK:
		_failures.append("%s: could not write %s (%s)" % [_shot["name"], path, error_string(err)])
	else:
		print("store_shots: ", path)
