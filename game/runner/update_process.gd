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
			var started := _read("/bin/ps", ["-p", str(pid), "-o", "lstart="])
			if started.is_empty():
				return "-" if _read("/bin/ps", ["-p", str(OS.get_process_id()), "-o", "pid="]) != "" else ""
			var boot := _read("/usr/sbin/sysctl", ["-n", "kern.bootsessionuuid"])
			return boot + "/" + started if boot != "" else ""
		"Linux":
			# /proc files report length zero. Field 22 follows a parenthesized name which may contain spaces.
			return _read("/bin/sh", ["-c", """
[ -r /proc/self/stat ] || exit 1
[ -d /proc/$1 ] || { echo -; exit; }
read -r boot </proc/sys/kernel/random/boot_id || exit 1
read -r stat </proc/$1/stat || exit 1
set -- ${stat##*) }
[ -n "${20}" ] && echo "$boot/${20}"
""", "identity", str(pid)])
	return ""


static func owner() -> Dictionary:
	var pid := OS.get_process_id()
	var stamp := identity(pid)
	return {"pid": str(pid), "stamp": stamp} if stamp.contains("/") else {}


static func alive(record: Dictionary) -> bool:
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
			# An idle path gives exit 1 and no output. Diagnostics mean
			# that we could not be sure, even when the exit code is 1.
			var out := []
			var code := OS.execute("/usr/sbin/lsof", ["-a", "-d", "txt", "-F", "p", "--", exe], out, true)
			return code == 1 and "".join(out).strip_edges() == "" and FileAccess.file_exists(exe)
		"Linux":
			return _read("/bin/sh", ["-c", """
[ -e /proc/self/exe ] && [ -f "$1" ] || exit 1
for file in /proc/[0-9]*/exe; do
    [ "$file" -ef "$1" ] && exit 1
done
echo free
""", "using", exe]) == "free"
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
