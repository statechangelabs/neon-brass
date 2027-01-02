#!/usr/bin/env bash
# Sign, notarize and staple the macOS package (#111), then check it the way Gatekeeper does.
#   scripts/desktop_sign_mac.sh --zip=export/desktop/neon-brass-<version>-mac.zip
#   scripts/desktop_sign_mac.sh --zip=<zip> --adhoc     # local test: ad-hoc, no notarization (below)
#   scripts/desktop_sign_mac.sh --zip=<zip> --no-notary # local test: the real certificate, Apple is not asked
# Runs on a macOS machine (codesign, notarytool, stapler, spctl are Apple's). The package is
# rewritten in place; the Godot export it starts from is already ad-hoc signed.
#
# Secrets, by environment variable (docs/downloads.md says how to get each one). None is ever
# printed, and the keychain and key file made here are deleted on exit:
#   MACOS_CERTIFICATE            the Developer ID Application certificate with its private key, a .p12, base64
#   MACOS_CERTIFICATE_PASSWORD   the password the .p12 was exported with
#   APPLE_TEAM_ID                the 10-character team ID
# and for notarization one of:
#   APPLE_API_KEY (the .p8 text), APPLE_API_KEY_ID, APPLE_API_ISSUER_ID      an App Store Connect API key
#   APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD                                    an Apple ID and an app-specific password
#
# On a Mac that already has both, name them instead (scripts/release.py does); then nothing is imported:
#   APPLE_SIGNING_IDENTITY       the certificate's full name, "Developer ID Application: ... (TEAM)"
#   NOTARY_LOGIN                 notarytool's arguments for a login saved before, such as "--keychain-profile <name>"
#
# --adhoc signs with identity "-" (hardened runtime, same entitlements) and runs only the
# `codesign --verify --deep --strict` check: it proves the signing and packaging path on a
# machine with no certificate. Gatekeeper, notarization and stapling need a real one.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

zip=""
adhoc=0
ask_apple=1
for a in "$@"; do
	case "$a" in
		--zip=*) zip="${a#*=}" ;;
		--adhoc) adhoc=1; ask_apple=0 ;;
		--no-notary) ask_apple=0 ;;
		*) echo "desktop_sign_mac: unknown option $a" >&2; exit 2 ;;
	esac
done
[[ -f "$zip" ]] || { echo "desktop_sign_mac: no package at '$zip' (--zip=...)" >&2; exit 2; }
zip="$(cd "$(dirname "$zip")" && pwd)/$(basename "$zip")"
[[ "$(uname)" == Darwin ]] || { echo "desktop_sign_mac: needs macOS" >&2; exit 1; }

work="$(mktemp -d)"
keychain=""
cleanup() {
	[[ -n "$keychain" ]] && security delete-keychain "$keychain" >/dev/null 2>&1 || true
	rm -rf "$work"
}
trap cleanup EXIT

mode_notary=""
if (( adhoc )); then
	identity="-"
	timestamp=()
elif [[ -n "${APPLE_SIGNING_IDENTITY:-}" ]]; then
	identity="$APPLE_SIGNING_IDENTITY"
	(( ask_apple )) && : "${NOTARY_LOGIN:?}"
	mode_notary=saved
	security find-identity -v -p codesigning | grep -qF "\"$identity\"" || { echo "desktop_sign_mac: the keychain has no valid certificate '$identity'" >&2; exit 1; }
	timestamp=(--timestamp)
else
	: "${MACOS_CERTIFICATE:?}" "${MACOS_CERTIFICATE_PASSWORD:?}" "${APPLE_TEAM_ID:?}"
	if [[ -n "${APPLE_API_KEY:-}" && -n "${APPLE_API_KEY_ID:-}" && -n "${APPLE_API_ISSUER_ID:-}" ]]; then
		mode_notary=api
	elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
		mode_notary=appleid
	else
		echo "desktop_sign_mac: no notarization credentials (an App Store Connect API key, or an Apple ID with an app-specific password)" >&2
		exit 1
	fi
	# A keychain of its own, unlocked for this run, so nothing lands in the login keychain.
	keychain="$work/signing.keychain-db"
	kcpass="$(uuidgen)"
	security create-keychain -p "$kcpass" "$keychain"
	security set-keychain-settings -lut 3600 "$keychain"
	security unlock-keychain -p "$kcpass" "$keychain"
	printf '%s' "$MACOS_CERTIFICATE" | base64 --decode > "$work/cert.p12"
	security import "$work/cert.p12" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
	rm -f "$work/cert.p12"
	security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpass" "$keychain" >/dev/null
	security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
	identity="$(security find-identity -v -p codesigning "$keychain" | sed -n "s/.*\"\(Developer ID Application: .*($APPLE_TEAM_ID)\)\".*/\1/p" | head -1)"
	[[ -n "$identity" ]] || { echo "desktop_sign_mac: the certificate holds no 'Developer ID Application' identity for team $APPLE_TEAM_ID" >&2; exit 1; }
	echo "desktop_sign_mac: signing as: $identity"
	timestamp=(--timestamp)
fi

echo "desktop_sign_mac: unpacking $(basename "$zip")"
ditto -x -k "$zip" "$work/in"
app="$work/in/Neon Brass.app"
[[ -d "$app" ]] || { echo "desktop_sign_mac: no 'Neon Brass.app' in the package" >&2; exit 1; }

# Inside out, then the bundle: nested code first (the export has only the main executable, but a
# later one with helpers or libraries stays correct), the app last. --force replaces Godot's ad-hoc signature.
while IFS= read -r f; do
	codesign --force --options runtime ${timestamp[@]+"${timestamp[@]}"} -s "$identity" "$f"
done < <(find "$app/Contents" \( -name '*.dylib' -o -name '*.so' -o -name '*.framework' \) -not -path '*/Contents/MacOS/Neon Brass' 2>/dev/null)
codesign --force --options runtime ${timestamp[@]+"${timestamp[@]}"} --entitlements "$ROOT/scripts/macos.entitlements" -s "$identity" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

if (( ask_apple )); then
	echo "desktop_sign_mac: notarizing (Apple usually answers in a few minutes)"
	ditto -c -k --keepParent "$app" "$work/notarize.zip"
	case "$mode_notary" in
		api)
			printf '%s' "$APPLE_API_KEY" > "$work/key.p8"
			chmod 600 "$work/key.p8"
			creds=(--key "$work/key.p8" --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID") ;;
		saved)
			read -r -a creds <<< "$NOTARY_LOGIN" ;;
		appleid)
			creds=(--apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID") ;;
	esac
	if ! xcrun notarytool submit "$work/notarize.zip" "${creds[@]}" --wait --timeout 40m --output-format json > "$work/notary.json"; then
		echo "desktop_sign_mac: notarization did not complete" >&2
		cat "$work/notary.json" >&2 || true
		exit 1
	fi
	status="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$work/notary.json")"
	id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$work/notary.json")"
	echo "desktop_sign_mac: notarization $id: $status"
	if [[ "$status" != Accepted ]]; then
		xcrun notarytool log "$id" "${creds[@]}" >&2 || true
		exit 1
	fi
	xcrun stapler staple "$app"
	rm -f "$work/key.p8"

fi

# A Developer ID package must keep this identity through staging. The checker invokes only
# read-only Apple verification tools; it never inspects or changes a keychain.
if (( ! adhoc )); then
	team_id="${APPLE_TEAM_ID:-}"
	if [[ -z "$team_id" && "$identity" =~ \(([A-Z0-9]{10})\)$ ]]; then
		team_id="${BASH_REMATCH[1]}"
	fi
	[[ -n "$team_id" ]] || { echo "desktop_sign_mac: no 10-character Team ID for the code-requirement check" >&2; exit 1; }
	check=(python3 scripts/macos_signature_check.py --app "$app" --team-id "$team_id" --bundle-id "com.statechangelabs.neonbrass")
	(( ask_apple )) && check+=(--expect-notarized)
	"${check[@]}"
fi

# Repack the way the updater unpacks it (ditto -x -k). Without the Mac's own file attributes: nothing of the signature or
# the ticket is in them, and as extra files in the .zip they break the signature for whoever unpacks it with `unzip`.
ditto -c -k --norsrc --noextattr --keepParent "$app" "$work/out.zip"
mv "$work/out.zip" "$zip"
echo "desktop_sign_mac: wrote $(basename "$zip") ($( if (( adhoc )); then echo 'ad-hoc, not notarized'; elif (( ask_apple )); then echo 'Developer ID, notarized, stapled'; else echo 'Developer ID, not notarized'; fi))"
