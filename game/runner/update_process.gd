extends RefCounted
## A PID alone can name a different process after exit or reboot. Only an updater
## takes a reservation. Ordinary games do not start a monitor or hold a lock.

static func windows_shell() -> String:
	var root := OS.get_environment("SystemRoot")
	return root.path_join("System32/WindowsPowerShell/v1.0/powershell.exe") if root.is_absolute_path() else ""


static func _read(program: String, arguments: Array) -> String:
	var out := []
	if program.is_empty() or OS.execute(program, PackedStringArray(arguments), out) != 0:
		return ""
	return "".join(out).strip_edges()


static func _powershell(command: String) -> String:
	return _read(windows_shell(), ["-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference='Stop'; " + command])


## Empty means unknown, "-" means exited. Never take an unknown owner for a dead one.
static func identity(pid: int) -> String:
	if pid < 1:
		return ""
	match OS.get_name():
		"Windows":
			return _powershell("""
$p=Get-Process -Id %d -ErrorAction SilentlyContinue
if (!$p) { '-' } else {
    $boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().Ticks
    "$boot/$($p.StartTime.ToUniversalTime().Ticks)"
}""" % pid)
		"macOS":
			# A parent may not have collected the exit status yet. Like a
			# Linux zombie, that game has exited and holds no open files.
			var row := _read("/bin/ps", ["-p", str(pid), "-o", "stat=,lstart="])
			if row.begins_with("Z"):
				return "-"
			if row.is_empty():
				return "-" if _read("/bin/ps", ["-p", str(OS.get_process_id()), "-o", "pid="]) != "" else ""
			var boot := _read("/usr/sbin/sysctl", ["-n", "kern.bootsessionuuid"])
			var started := row.substr(row.find(" ") + 1).strip_edges()
			return boot + "/" + started if boot != "" and row.contains(" ") else ""
		"Linux":
			# Field 22 follows a parenthesized name which may contain spaces.
			var proc := "/proc/%d" % pid
			if not DirAccess.dir_exists_absolute(proc):
				return "-" if DirAccess.dir_exists_absolute("/proc/self") else ""
			var stat := _read("/bin/cat", [proc + "/stat"])
			var fields := stat.substr(stat.rfind(")") + 1).split(" ", false)
			if fields.size() < 20 or not fields[19].is_valid_int():
				return ""
			if fields[0] == "Z":
				return "-"
			var boot := _read("/bin/cat", ["/proc/sys/kernel/random/boot_id"])
			return boot + "/" + fields[19] if not boot.is_empty() else ""
	return ""


static func owner() -> Dictionary:
	var pid := OS.get_process_id()
	var stamp := identity(pid)
	return {"pid": str(pid), "stamp": stamp} if stamp.split("/", false).size() == 2 else {}


static func alive(record: Dictionary) -> bool:
	if str(record.get("stamp", "")).split("/", false).size() != 2:
		return true
	var stamp := identity(int(record.get("pid", 0)))
	return stamp.is_empty() or stamp == record.get("stamp")


## One last check, not a reader lock. Someone can still launch between this check
## and the exchange. If inspection fails the helper leaves the game alone.
static func is_unused(exe: String) -> bool:
	match OS.get_name():
		"Windows":
			var data := Marshalls.raw_to_base64(exe.replace("/", "\\").to_utf8_buffer())
			return _powershell("""
$exe=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))
foreach ($p in (Get-CimInstance Win32_Process -Filter "Name='Neon Brass.exe' OR Name='Neon Brass.console.exe'")) {
    if (!$p.ExecutablePath -or [IO.Path]::GetDirectoryName($p.ExecutablePath) -eq [IO.Path]::GetDirectoryName($exe)) {exit 1}
}
'free'""" % data) == "free"
		"macOS":
			# Ask for executable names only. An open file (e.g. a scanner)
			# is not necessarily a game running from this installation.
			var names := _read("/bin/ps", ["-axww", "-o", "comm="])
			if names.is_empty() or not FileAccess.file_exists(exe):
				return false
			for name in names.split("\n", false):
				var path := name.strip_edges()
				if path == exe.get_file() or path.nocasecmp_to(exe) == 0:
					return false
			return true
		"Linux":
			var proc := DirAccess.open("/proc")
			if proc == null or not proc.dir_exists("self") or not FileAccess.file_exists(exe):
				return false
			for pid in proc.get_directories():
				if not pid.is_valid_int():
					continue
				var entry := pid + "/exe"
				if proc.is_link(entry) and proc.read_link(entry) == exe:
					return false
				# Under translation the link can name the interpreter. For a
				# matching game name also check the executable file it mapped.
				var name := FileAccess.open("/proc/" + pid + "/comm", FileAccess.READ)
				if name and name.get_line() == exe.get_file().left(15):
					var maps := FileAccess.open("/proc/" + pid + "/maps", FileAccess.READ)
					if maps == null:
						return false
					while not maps.eof_reached():
						if maps.get_line().ends_with(" " + exe):
							return false
			return true
	return false


static func start_helper(executable: String, token: String) -> int:
	if OS.get_name() != "Windows":
		return OS.create_process(executable, ["--headless", "--audio-driver", "Dummy", "--", "--finish-update=" + token])
	# A process inheriting the game's working directory would prevent its
	# replacement. Pass filenames as data and launch from the helper's own directory.
	var exe := Marshalls.raw_to_base64(executable.to_utf8_buffer())
	return _powershell("""
$p=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))
(Start-Process -FilePath $p -WorkingDirectory ([IO.Path]::GetDirectoryName($p)) -PassThru -WindowStyle Hidden -ArgumentList '--headless --audio-driver Dummy -- --finish-update=%s').Id
""" % [exe, token]).to_int()
