class_name MicInput
extends RefCounted
## Microphone input for voice orders is opt-in, per machine (docs/voice.md).
## Godot opens audio input when the engine starts, from the setting audio/driver/enable_input. On a Mac with no
## default input device (a Mac mini or Studio without a headset), turning that on makes the whole CoreAudio driver
## fail, and the game falls back to no sound at all. So project.godot leaves it off and names an override file
## (application/config/project_settings_override = OVERRIDE). The player turns input on from Settings › Voice or a
## coached card; the game writes the override only when macOS reports a default input device, and it takes effect
## at the next start. If the microphone is gone at a later start, startup_check() removes the override again.

const OVERRIDE := "user://engine_override.cfg"
## The file written (tests point it elsewhere so they never change this machine's next start).
static var override_path := OVERRIDE
const KEY_SECTION := "audio"
const KEY_NAME := "driver/enable_input"
const NO_MIC := "No microphone found. Connect one and choose it in System Settings › Sound › Input."

## Set by startup_check() when this run started without sound (shown by Settings › Voice and the coached cards).
static var startup_note := ""


## Input is on in this run and the audio driver came up (not the silent fallback).
static func active() -> bool:
	return bool(ProjectSettings.get_setting("audio/driver/enable_input", false)) and not driver_fell_back()


## The player asked for input (it applies from the next start).
static func wanted() -> bool:
	var c := ConfigFile.new()
	return c.load(override_path) == OK and bool(c.get_value(KEY_SECTION, KEY_NAME, false))


## True when the audio driver failed and Godot fell back to its dummy driver (it lists no real output device).
static func driver_fell_back() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	return AudioServer.get_output_device_list().size() <= 1


## "on" (this run), "next_start" (asked for; restart), or "off".
static func status() -> String:
	if active():
		return "on"
	return "next_start" if wanted() else "off"


## Turns input on or off for the next start. On: refused without a default input device.
## Returns {"ok", "error", "restart"}.
static func set_wanted(on: bool, probe_text: Variant = null) -> Dictionary:
	if not on:
		if FileAccess.file_exists(override_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(override_path))
		return {"ok": true, "error": "", "restart": active()}
	if OS.has_feature("web"):
		return {"ok": false, "error": "Voice orders need the desktop app.", "restart": false}
	var mic := default_input(probe_text)
	if mic == "":
		return {"ok": false, "error": NO_MIC, "restart": false}
	var c := ConfigFile.new()
	c.load(override_path)
	c.set_value(KEY_SECTION, KEY_NAME, true)
	if c.save(override_path) != OK:
		return {"ok": false, "error": "could not write " + ProjectSettings.globalize_path(override_path), "restart": false}
	return {"ok": true, "error": "", "restart": not active(), "device": mic}


## Name of the default input device ("" when there is none). macOS: `system_profiler SPAudioDataType`.
## `probe_text` replaces that output (tests). Other desktop systems are assumed to have one.
static func default_input(probe_text: Variant = null) -> String:
	if probe_text == null:
		if OS.get_name() != "macOS":
			return "default"
		var out: Array = []
		if OS.execute("/usr/sbin/system_profiler", ["SPAudioDataType"], out, true) != 0 or out.is_empty():
			return ""
		probe_text = str(out[0])
	return parse_default_input(str(probe_text))


static func parse_default_input(text: String) -> String:
	var dev := ""
	for line in text.split("\n"):
		var s := line.strip_edges()
		if s.ends_with(":") and line.begins_with("        ") and not line.begins_with("          "):
			dev = s.trim_suffix(":")
		elif s == "Default Input Device: Yes":
			return dev if dev != "" else "default"
	return ""


## Run once at startup (rendered runs). If input was on but the driver fell back to silence, the microphone is gone:
## remove the override so the next start has sound again. Returns a note for the player ("" when all is well).
static func startup_check() -> String:
	if not bool(ProjectSettings.get_setting("audio/driver/enable_input", false)) or not driver_fell_back():
		return ""
	set_wanted(false)
	startup_note = "The game started without sound: microphone input was on for voice orders, but no microphone was found. Microphone input is now off; restart the game to get sound back."
	return startup_note
