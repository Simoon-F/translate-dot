#!/bin/bash
# Build a consistently signed app; optionally notarize it and produce a DMG.
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: scripts/package_macos.sh [--version VERSION] [--build 1] [--sign-only]

By default, builds a universal Developer ID release, notarizes it with Apple,
and creates dist/TranslateDot-<version>-macOS.zip and .dmg.
Running in a terminal without --version prompts for a version (default: VERSION file).

Options:
  --version VERSION     App version: three numbers, e.g. 1.5.0
  --build NUMBER        Positive integer build number (default: 1)
  --sign-only           Build and sign a ZIP without Apple notarization or DMG
  --notarize            Explicitly enable the default notarization workflow
  --help                Show this help

Optional environment variables:
  SIGNING_IDENTITY       Required: certificate SHA-1 or name
  SIGNING_TEAM_ID        Required: Apple developer team
  NOTARYTOOL_PROFILE     Required for notarization: stored notarytool profile
  SIGNING_KEYCHAIN       Optional: keychain containing the identity and profile
  SOURCE_PACKAGES_DIR    Existing Xcode SourcePackages directory to reuse
HELP
}

project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"
default_version="$(tr -d '\r\n' < VERSION)"
# Account-specific values are local only. CI supplies environment variables.
if [[ -f "$project_root/.env.signing.local" && "${CI:-}" != true ]]; then
    source "$project_root/.env.signing.local"
fi

notarize=true
app_version=""
build_number=1
while [[ $# -gt 0 ]]; do
    case "$1" in
        --version|--build)
            if [[ $# -lt 2 ]]; then echo "Missing value for $1" >&2; exit 2; fi
            if [[ "$1" == --version ]]; then app_version="$2"; else build_number="$2"; fi
            shift 2 ;;
        --notarize) notarize=true; shift ;;
        --sign-only) notarize=false; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
if [[ -z "$app_version" && -t 0 ]]; then
    read -r -p "版本号 / Version [$default_version]: " app_version
fi
app_version="${app_version:-$default_version}"
if [[ ! "$app_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Invalid version. Use three numbers, for example: --version 1.5.0' >&2
    exit 2
fi
if [[ ! "$build_number" =~ ^[1-9][0-9]*$ ]]; then
    echo 'Invalid build number. Use a positive integer, for example: --build 2' >&2
    exit 2
fi

for required in SIGNING_IDENTITY SIGNING_TEAM_ID; do
    if [[ -z "${!required:-}" ]]; then
        echo "Missing $required. Set environment variables or create .env.signing.local from .env.signing.example." >&2
        exit 2
    fi
done
if "$notarize" && [[ -z "${NOTARYTOOL_PROFILE:-}" ]]; then
    echo 'Missing NOTARYTOOL_PROFILE. Configure notarization credentials, or use --sign-only for a local signed build.' >&2
    exit 2
fi
signing_identity="$SIGNING_IDENTITY"
signing_team="$SIGNING_TEAM_ID"
notary_arguments=(--keychain-profile "${NOTARYTOOL_PROFILE:-}")
identity_command=(/usr/bin/security find-identity -v -p codesigning)
if [[ -n "${SIGNING_KEYCHAIN:-}" ]]; then
    identity_command+=("$SIGNING_KEYCHAIN")
    notary_arguments+=(--keychain "$SIGNING_KEYCHAIN")
fi
build_dir="$project_root/.build/Release"
output_dir="$project_root/dist"
work_dir="$project_root/.build/notarization"
app_path="$output_dir/TranslateDot.app"
zip_path="$output_dir/TranslateDot-$app_version-macOS.zip"
dmg_path="$output_dir/TranslateDot-$app_version-macOS.dmg"
mkdir -p "$output_dir" "$work_dir"
echo "Packaging TranslateDot $app_version (build $build_number)"

if ! "${identity_command[@]}" | /usr/bin/grep -Fq "$signing_identity"; then
    echo "Signing identity unavailable. Import the Developer ID .p12 into Keychain Access once, or set SIGNING_IDENTITY." >&2
    exit 1
fi

build_arguments=(
    -project TranslateDot.xcodeproj -scheme TranslateDot -configuration Release
    -destination 'generic/platform=macOS' -derivedDataPath "$build_dir"
    "CODE_SIGN_STYLE=Manual" "CODE_SIGN_IDENTITY=$signing_identity"
    "MARKETING_VERSION=$app_version" "CURRENT_PROJECT_VERSION=$build_number"
    "DEVELOPMENT_TEAM=$signing_team" 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=YES
    OTHER_CODE_SIGN_FLAGS=--timestamp
)
if [[ -n "${SOURCE_PACKAGES_DIR:-}" ]]; then
    build_arguments+=(-clonedSourcePackagesDirPath "$SOURCE_PACKAGES_DIR" -disableAutomaticPackageResolution)
fi
/usr/bin/xcodebuild "${build_arguments[@]}" build

# Replace only this script's output bundle; never merge with an earlier build.
if [[ -e "$app_path" ]]; then /bin/rm -rf "$app_path"; fi
/usr/bin/ditto "$build_dir/Build/Products/Release/TranslateDot.app" "$app_path"
/usr/bin/codesign --verify --deep --strict --all-architectures --verbose=2 "$app_path"
/usr/bin/codesign --display --verbose=4 "$app_path"
packaged_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist")"
packaged_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_path/Contents/Info.plist")"
if [[ "$packaged_version" != "$app_version" || "$packaged_build" != "$build_number" ]]; then
    echo 'Packaged version does not match the requested version.' >&2
    exit 1
fi

make_zip() {
    /bin/rm -f "$zip_path"
    /usr/bin/ditto -c -k --keepParent "$app_path" "$zip_path"
}
make_zip
# A previous notarized DMG must never be mistaken for the current signed build.
/bin/rm -f "$dmg_path"
if ! "$notarize"; then
    echo "Signed only; not notarized: $zip_path"
    echo 'Run scripts/package_macos.sh --notarize for a distribution-ready ZIP and DMG.'
    exit 0
fi

echo "Submitting app to Apple notarization (this may take a few minutes)…"
/usr/bin/xcrun notarytool submit "$zip_path" "${notary_arguments[@]}" \
    --wait --output-format json > "$work_dir/submission.json"
/usr/bin/python3 - "$work_dir/submission.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    submission = json.load(f)
print('Notarization:', submission.get('status'), 'ID:', submission.get('id'))
if submission.get('status') != 'Accepted':
    print('Notarization was not accepted. Retrieve the notarytool log using the submission ID.', file=sys.stderr)
    sys.exit(1)
PY
/usr/bin/xcrun stapler staple "$app_path"
/usr/bin/xcrun stapler validate "$app_path"
/usr/bin/codesign --verify --deep --strict --all-architectures "$app_path"
/usr/sbin/spctl --assess --type execute --verbose=2 "$app_path"
make_zip

# A drag-to-Applications disk image provides one consistent installation path.
staging_dir="$(mktemp -d "$work_dir/dmg.XXXXXX")"
trap '/bin/rm -rf "$staging_dir"' EXIT
/usr/bin/ditto "$app_path" "$staging_dir/TranslateDot.app"
/bin/ln -s /Applications "$staging_dir/Applications"
/usr/bin/hdiutil create -volname TranslateDot -srcfolder "$staging_dir" \
    -format UDZO -ov "$dmg_path"
/usr/bin/codesign --force --sign "$signing_identity" --timestamp "$dmg_path"
echo "Submitting disk image to Apple notarization…"
/usr/bin/xcrun notarytool submit "$dmg_path" "${notary_arguments[@]}" \
    --wait --output-format json > "$work_dir/dmg-submission.json"
/usr/bin/python3 - "$work_dir/dmg-submission.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    submission = json.load(f)
print('DMG notarization:', submission.get('status'), 'ID:', submission.get('id'))
if submission.get('status') != 'Accepted':
    sys.exit('DMG notarization was not accepted; inspect the notarytool log.')
PY
/usr/bin/xcrun stapler staple "$dmg_path"
/usr/bin/xcrun stapler validate "$dmg_path"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg_path"
echo "Ready: $zip_path"
echo "Ready: $dmg_path"
