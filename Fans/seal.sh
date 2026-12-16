#!/bin/bash
# Seal the final bytes (including each executable's signature) before the outer app is signed.
set -euo pipefail
contents="${1:?Supply the containing .app path}/Contents"
set_digest() {
    local digest
    digest=$(/usr/bin/shasum -a 256 "$contents/$2" | /usr/bin/cut -d ' ' -f 1)
    /usr/bin/plutil -replace "$1" -string "$digest" "$contents/Info.plist"
}
set_digest QuintBarFanSHA256 Helpers/QuintBarFan
set_digest QuintBarFanServiceSHA256 Helpers/QuintBarFanService
set_digest QuintBarFanInstallerSHA256 Resources/QuintBarFanInstaller.sh
pin=$(/usr/bin/codesign -dvvv "$contents/Helpers/QuintBarFanService" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p')
[[ "$pin" =~ ^[a-f0-9]{40}$ ]] || { echo "无法确认风扇服务签名。" >&2; exit 1; }
/usr/bin/plutil -replace QuintBarFanServiceCDHash -string "$pin" "$contents/Info.plist"
