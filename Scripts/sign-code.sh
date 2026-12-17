#!/bin/bash
set -euo pipefail
identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]] && /usr/bin/security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"QuintBar Signing"'; then
    identity="QuintBar Signing"
fi
arguments=(--force --sign "${identity:--}")
if [[ -n "${QUINTBAR_SIGN_KEYCHAIN:-}" ]]; then arguments+=(--keychain "$QUINTBAR_SIGN_KEYCHAIN"); fi
/usr/bin/codesign "${arguments[@]}" "$@"
