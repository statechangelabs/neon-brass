extends SceneTree
const Attempt := preload("res://runner/update_attempt.gd")
var game
var menu
var started := false

func _init() -> void:
	_test.call_deferred()

func _test() -> void:
	var site := preload("res://ai/tests/mock_llm_server.gd").new()
	if not site.start():
		quit(1)
		return
	var name := "neon-brass-1.2.3.zip"
	var path := "/download/files/1.2.3/" + name
	var file := {"name":name, "size":8, "sha256":"testdata".sha256_text(), "url":path}
	var document := {"version":"1.2.3", "files":{Updater.platform_key():file}}
	site.routes["/latest.json"] = {"chunks":[JSON.stringify(document)]}
	site.routes[path] = {"chunks":["test", "data"], "delay_frames":20}
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	for i in 6:
		await process_frame
	menu = game._screen
	var dir := OS.get_user_data_dir().path_join("match-%d/game.app" % OS.get_process_id())
	for item in Attempt.Files.FILES[OS.get_name()]:
		var dest := dir.path_join(item)
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		FileAccess.open(dest, FileAccess.WRITE).store_string("game")
	var session = game._updates
	session.installation = dir
	var attempt := Attempt.new(dir)
	var before := attempt.fingerprint(dir)
	var offer := await Updater.check(site.url()+"/latest.json")
	if not offer.update:
		quit(1)
		return
	# Starting a match after checking begins must leave the menu in place.
	session.state = session.PREPARE
	_quick()
	if game._screen != menu:
		quit(1)
		return
	session.state = session.IDLE
	menu._update = offer
	menu._show_notice()
	session.progress.connect(_first_chunk, CONNECT_ONE_SHOT)
	menu._start_update()
	var frames := 0
	while frames < 900 and session.state != session.IDLE:
		await process_frame
		frames += 1
	for i in 10:
		await process_frame
	site.stop()
	var playing: bool = started and not is_instance_valid(menu) and game._screen is GameScreen and game._screen.driver != null
	var clean: bool = session.cancelled and session.state == session.IDLE and not attempt.existing() and attempt.fingerprint(dir) == before
	print("Quick Battle running: ",playing,", cancelled and unchanged: ",clean,", HTTP requests: ",site.requests.size())
	Attempt.retire(dir)
	DirAccess.remove_absolute(dir.get_base_dir())
	quit(0 if playing and clean and site.requests.size() == 2 else 1)

func _first_chunk(_count: int, _total: int) -> void:
	started = true
	_quick()

func _quick() -> void:
	for entry in menu._entries():
		if entry[0] == "Quick Battle":
			entry[1].call()
			return
