#!/bin/bash
set -euo pipefail
arguments=(--force --sign "${CODE_SIGN_IDENTITY:--}")
if [[ -n "${QUINTBAR_SIGN_KEYCHAIN:-}" ]]; then arguments+=(--keychain "$QUINTBAR_SIGN_KEYCHAIN"); fi
/usr/bin/codesign "${arguments[@]}" "$@"
