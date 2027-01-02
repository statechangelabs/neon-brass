#!/usr/bin/env bash
# Build the desktop downloads (#67): export the game for macOS, Windows and Linux and package
# each the way people open it, in export/desktop/:
#   neon-brass-<version>-mac.zip              Neon Brass.app (universal, ad-hoc signed; the workflow's sign-mac job
#                                             replaces that with Developer ID + notarization, #111)
#   neon-brass-<version>-windows-x86_64.zip   Neon Brass/: the .exe, a .console.exe that prints to the
#                                             terminal, the game data (.pck) and README.txt
#   neon-brass-<version>-linux-x86_64.tar.gz  neon-brass/: the binary, the game data (.pck), README.txt
#   manifest.json                             version, commit, Godot version, each file's size and SHA-256
# scripts/desktop_deploy.sh uploads them to R2. docs/downloads.md explains the layout.
#
#   scripts/desktop_bundle.sh [--version=<label>] [--platforms=mac,windows,linux]
#
# Needs Godot 4.7.2 and its export templates for the platforms asked for (macos.zip,
# windows_release_x86_64.exe and its _console twin, linux_release.x86_64) in Godot's
# export_templates/4.7.2.stable/ folder. Env: GODOT (default "godot").
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
GODOT="${GODOT:-godot}"

version=""
platforms="mac,windows,linux"
for a in "$@"; do
	case "$a" in
		--version=*) version="${a#*=}" ;;
		--platforms=*) platforms="${a#*=}" ;;
		*) echo "desktop_bundle: unknown option $a" >&2; exit 2 ;;
	esac
done
commit="$(git rev-parse HEAD)"
[[ -n "$version" ]] || version="$(date -u +%Y.%m.%d)-${commit:0:7}"
# The version is part of R2 keys and download URLs (web/functions/download/[[path]].js).
if [[ ! "$version" =~ ^[0-9A-Za-z][0-9A-Za-z._-]{0,63}$ ]]; then
	echo "desktop_bundle: version '$version' must be letters, digits, '.', '_' or '-'" >&2
	exit 2
fi
command -v "$GODOT" >/dev/null || { echo "desktop_bundle: godot not found (set GODOT=...)" >&2; exit 1; }

out="$ROOT/export/desktop"
stage="$out/stage"
rm -rf "$out"
mkdir -p "$stage"

"$GODOT" --headless --path game --import

# The packaged game records this commit in its traces (RunnerUtil.git_sha): it has no repo to ask.
build_info="$ROOT/game/build_info.json"
trap 'rm -f "$build_info"' EXIT
printf '{"version": "%s", "commit": "%s"}\n' "$version" "$commit" > "$build_info"

# Godot can print an export error and still exit 0, so each step also checks its output exists.
export_preset() {  # <preset name> <absolute output path>
	"$GODOT" --headless --path game --export-release "$1" "$2"
	[[ -e "$2" ]] || { echo "desktop_bundle: the $1 export wrote no $2" >&2; exit 1; }
}

# State Change Circuit finds a game's description beside the macOS executable (docs/circuit.md). The root
# circuit.json is the single source; adding it changes the bundle, so its ad-hoc signature is renewed on a Mac.
bundle_circuit_json() {  # <app dir>
	mkdir -p "$1/Contents/Resources"
	cp "$ROOT/circuit.json" "$1/Contents/Resources/circuit.json"
}

sign_mac_bundle() {  # <app dir>
	command -v codesign >/dev/null 2>&1 || {
		echo "desktop_bundle: codesign is required to renew the macOS app signature after adding Contents/Resources/circuit.json" >&2
		exit 1
	}
	codesign --force --deep --sign - --entitlements "$ROOT/scripts/macos.entitlements" "$1"
	codesign --verify --deep --strict "$1"
}

readme() {  # <how to start it>
	cat <<EOF
Neon Brass $version (commit ${commit:0:7})

A real-time strategy game where either side can be you, a scripted bot or a language model.

Start it: $1

If your system warns that it does not know the publisher, this copy was built without the
project's signing credentials (a signed release opens without a warning). docs/get-started.md
in the repository says how to open it anyway.

Model players, bot profiles, voice orders and match traces all work here, unlike in the
browser version. To connect a local model (Ollama or llama-server) or an API key, define
your own bot and run the drills, read docs/get-started.md:
https://github.com/statechangelabs/neon-brass/blob/main/docs/get-started.md
EOF
}

files=()
IFS=',' read -r -a want <<< "$platforms"
for p in "${want[@]}"; do
	case "$p" in
		mac)
			# Godot writes the .app inside a .zip (preset codesign/codesign=1 gives it an ad-hoc signature, which
			# Apple Silicon needs). Unpack, add Contents/Resources/circuit.json, renew the signature, repack.
			# Adding a file inside the bundle invalidates the signature: without codesign we refuse to ship it.
			command -v codesign >/dev/null 2>&1 || {
				echo "desktop_bundle: codesign is required for the macOS package: adding Contents/Resources/circuit.json changes the signed bundle, so a host without codesign cannot build it cleanly" >&2
				exit 1
			}
			name="neon-brass-$version-mac.zip"
			export_preset "macOS" "$out/$name"
			mac_dir="$stage/mac"
			mkdir -p "$mac_dir"
			if [[ "$(uname -s)" == Darwin ]] && command -v ditto >/dev/null 2>&1; then
				ditto -x -k "$out/$name" "$mac_dir"
			else
				command -v unzip >/dev/null 2>&1 || { echo "desktop_bundle: unzip is needed to add circuit.json to the Mac app" >&2; exit 1; }
				unzip -q "$out/$name" -d "$mac_dir"
			fi
			app="$mac_dir/Neon Brass.app"
			[[ -d "$app" ]] || { echo "desktop_bundle: the macOS export has no Neon Brass.app" >&2; exit 1; }
			rm -f "$out/$name"   # never leave the pre-edit zip behind if signing fails
			bundle_circuit_json "$app"
			sign_mac_bundle "$app"
			if [[ "$(uname -s)" == Darwin ]] && command -v ditto >/dev/null 2>&1; then
				ditto -c -k --norsrc --noextattr --keepParent "$app" "$out/$name"
			else
				(cd "$mac_dir" && zip -q -r -X -9 "$out/$name" "Neon Brass.app")
			fi
			[[ -e "$out/$name" ]] || { echo "desktop_bundle: could not write $out/$name" >&2; exit 1; }
			;;
		windows)
			dir="$stage/windows/Neon Brass"
			mkdir -p "$dir"
			export_preset "Windows" "$dir/Neon Brass.exe"
			# Godot writes the icon into the .exe itself; a preset that lost it would ship the Godot icon (#112).
			python3 scripts/check_exe_icon.py "$dir/Neon Brass.exe"
			python3 scripts/check_exe_icon.py "$dir/Neon Brass.console.exe"
			readme "double-click Neon Brass.exe. Neon Brass.console.exe is the same game with a console window,
for command-line flags and logs." | sed 's/$/\r/' > "$dir/README.txt"
			name="neon-brass-$version-windows-x86_64.zip"
			(cd "$stage/windows" && zip -q -r -X -9 "$out/$name" "Neon Brass")
			;;
		linux)
			dir="$stage/linux/neon-brass"
			mkdir -p "$dir"
			export_preset "Linux" "$dir/neon-brass.x86_64"
			chmod +x "$dir/neon-brass.x86_64"
			# The icon for a launcher or .desktop entry (Godot's Linux binary takes the window icon from the project).
			cp game/icon.png "$dir/neon-brass.png"
			readme "./neon-brass.x86_64 in this folder. It needs Vulkan or OpenGL 3.3 drivers; without Vulkan
add --rendering-driver opengl3." > "$dir/README.txt"
			name="neon-brass-$version-linux-x86_64.tar.gz"
			# On a Mac tar would also pack the Mac's file attributes, as hidden files and in the headers. The updater
			# reads what Linux's tar says of either as a file outside the folder and refuses the package.
			COPYFILE_DISABLE=1 tar --format=ustar -C "$stage/linux" -czf "$out/$name" neon-brass
			;;
		*) echo "desktop_bundle: unknown platform '$p' (mac, windows, linux)" >&2; exit 2 ;;
	esac
	files+=("$p=$name")
done
rm -rf "$stage"

godot_version="$("$GODOT" --version | head -1)"
python3 - "$out" "$version" "$commit" "$godot_version" "${files[@]}" <<'EOF'
import hashlib, json, os, sys, time
out, version, commit, godot = sys.argv[1:5]
files = {}
for item in sys.argv[5:]:
    platform, name = item.split("=", 1)
    path = os.path.join(out, name)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    files[platform] = {"name": name, "size": os.path.getsize(path), "sha256": h.hexdigest()}
manifest = {
    "version": version,
    "commit": commit,
    "godot": godot,
    "built_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    "files": files,
}
with open(os.path.join(out, "manifest.json"), "w") as f:
    json.dump(manifest, f, indent=2)
    f.write("\n")
EOF

echo "desktop_bundle: $version in export/desktop:"
for item in "${files[@]}"; do
	name="${item#*=}"
	echo "  ${item%%=*}: $name $(du -h "$out/$name" | cut -f1)"
done
