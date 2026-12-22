#!/bin/bash
# Inside-out Developer ID + Hardened Runtime signing, QuintBarFanSHA256 sync, notarization & stapling (UP-04).
set -euo pipefail

app_path="${1:?Usage: sign-notarize.sh <QuintBar.app> <out.zip> [--previous-app <old.app>]}"
out_zip="${2:?Usage: sign-notarize.sh <QuintBar.app> <out.zip> [--previous-app <old.app>]}"
shift 2

previous_app=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --previous-app) previous_app="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

root=$(cd "$(dirname "$0")/../.." && pwd)
identity="${CODE_SIGN_IDENTITY:?Set CODE_SIGN_IDENTITY to Developer ID Application identity}"
notary_profile="${QUINTBAR_NOTARY_PROFILE:-}"

if [[ "${QUINTBAR_ALLOW_NON_DEVID_TEST:-0}" != "1" && "$identity" != *"Developer ID Application"* ]]; then
  echo "ERROR: Public release requires a Developer ID Application signing identity." >&2
  exit 1
fi

sign_item() {
  local target="$1"
  shift
  /usr/bin/codesign --force --options runtime --timestamp --sign "$identity" "$@" "$target"
}

# 1. Sign nested Sparkle components inside-out if present
sparkle="$app_path/Contents/Frameworks/Sparkle.framework"
if [[ -d "$sparkle" ]]; then
  for nested in \
    "$sparkle/Versions/B/XPCServices/Installer.xpc" \
    "$sparkle/Versions/B/XPCServices/Downloader.xpc" \
    "$sparkle/Versions/B/Autoupdate" \
    "$sparkle/Versions/B/Updater.app" \
    "$sparkle"; do
    [[ -e "$nested" ]] && sign_item "$nested"
  done
fi

# 2. Sign QuintBarTouch helper
[[ -f "$app_path/Contents/Helpers/QuintBarTouch" ]] && sign_item "$app_path/Contents/Helpers/QuintBarTouch"

# 3. Bind the final signed fan components to the app's signed metadata.
if [[ -f "$app_path/Contents/Helpers/QuintBarFan" ]]; then
  sign_item "$app_path/Contents/Helpers/QuintBarFan"
  sign_item "$app_path/Contents/Helpers/QuintBarFanService"
  bash "$root/Fans/seal.sh" "$app_path"
fi

# 4. Sign FinderSync extension with existing entitlements
finder_ext="$app_path/Contents/PlugIns/QuintBarFinder.appex"
if [[ -d "$finder_ext" ]]; then
  sign_item "$finder_ext" --entitlements "$root/Finder/Extension/Entitlements.plist"
fi

# 5. Sign main QuintBar.app last (sealing updated Info.plist with final QuintBarFanSHA256)
sign_item "$app_path" --entitlements "$root/App/QuintBar.entitlements"
codesign --verify --deep --strict "$app_path"

# 6. Create submission ZIP, notarize, staple, and re-archive stapled app
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
submit_zip="$stage/submit.zip"
ditto -c -k --keepParent "$app_path" "$submit_zip"

if [[ -n "$notary_profile" ]]; then
  xcrun notarytool submit "$submit_zip" --keychain-profile "$notary_profile" --wait
  xcrun stapler staple "$app_path"
  xcrun stapler validate "$app_path"
  ditto -c -k --keepParent "$app_path" "$out_zip"
else
  if [[ "${QUINTBAR_SKIP_NOTARIZATION_TEST:-0}" != "1" ]]; then
    echo "ERROR: QUINTBAR_NOTARY_PROFILE is required for public notarization." >&2
    exit 1
  fi
  cp "$submit_zip" "$out_zip"
fi

if [[ -n "$previous_app" ]]; then
  python3 "$root/Scripts/signing-continuity.py" "$previous_app" "$app_path"
fi
echo "Signed and packaged $out_zip"
