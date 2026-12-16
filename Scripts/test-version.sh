#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp_repo=$(mktemp -d "${TMPDIR:-/tmp}/quintbar-version.XXXXXX")
trap 'rm -rf "$temp_repo"' EXIT
git init -q -b main "$temp_repo"
mkdir -p "$temp_repo/Scripts"
cp Scripts/version.sh "$temp_repo/Scripts/"
chmod +x "$temp_repo/Scripts/version.sh"
printf '0.1.0\n' > "$temp_repo/VERSION"
test "$("$temp_repo/Scripts/version.sh")" = "0.1.0"
git -C "$temp_repo" add VERSION Scripts/version.sh
git -C "$temp_repo" -c user.name=QuintBar -c user.email=tests@localhost -c commit.gpgsign=false commit -q -m 'init'
test "$("$temp_repo/Scripts/version.sh")" = "0.1.0"
for expected in 1 2; do
    git -C "$temp_repo" -c user.name=QuintBar -c user.email=tests@localhost -c commit.gpgsign=false commit -q --allow-empty -m test
    test "$("$temp_repo/Scripts/version.sh")" = "0.1.$expected"
    test "$("$temp_repo/Scripts/version.sh" --build)" = "$((10000 + expected))"
done
tip=$(git -C "$temp_repo" rev-parse HEAD)
git -C "$temp_repo" branch version-side HEAD~1
git -C "$temp_repo" switch -q version-side
git -C "$temp_repo" -c user.name=QuintBar -c user.email=tests@localhost -c commit.gpgsign=false commit -q --allow-empty -m 'side work'
git -C "$temp_repo" switch -q main
git -C "$temp_repo" -c user.name=QuintBar -c user.email=tests@localhost -c commit.gpgsign=false merge --no-ff -qm 'merge side work' version-side
test "$("$temp_repo/Scripts/version.sh")" = "0.1.3"
echo 'Commit-derived versions 0.1.0, 0.1.1, 0.1.2 and merged history 0.1.3 passed'
