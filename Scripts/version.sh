#!/bin/bash
# A release line starts at the commit that records VERSION. Every subsequent
# first-parent commit advances it once, including a merge of a topic branch.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() {
    printf '%s\n' "$1" '请下载 Release 下的 QuintBar-Source.zip，或在新目录执行：' \
        'git clone --branch main https://github.com/fengyueyugu/quintbar.git' \
        'cd quintbar && ./build.sh && ./Scripts/install.sh' >&2
    exit 1
}
# Never count commits in a parent repository when a ZIP was unpacked inside it.
checkout=false
if [[ -e .git ]] && [[ "$(git rev-parse --show-toplevel 2>/dev/null || :)" == "$(pwd -P)" ]]; then
    checkout=true
fi
source_label="离线源码包"
if [[ -f VERSION ]]; then
    version="$(cat VERSION)"
    offset=0
    minimum_minor=1
    if "$checkout"; then
        if git rev-parse --verify HEAD >/dev/null 2>&1; then
            [[ "$(git rev-parse --is-shallow-repository)" == false ]] || fail '浅克隆缺少历史，请先执行 git fetch --unshallow。'
            if git diff --quiet HEAD -- VERSION 2>/dev/null; then
                base=$(git log -1 --first-parent --format=%H -- VERSION)
                if [[ -n "$base" ]]; then
                    offset=$(git rev-list --count --first-parent "$base..HEAD")
                fi
            fi
            revision=$(git rev-parse --short=12 HEAD)
            ref=$(git symbolic-ref -q --short HEAD || git describe --tags --exact-match 2>/dev/null || echo '指定提交')
            source_label="Git $ref · $revision"
        else
            ref=$(git symbolic-ref -q --short HEAD || echo 'main')
            source_label="Git $ref · 未提交"
        fi
    elif [[ -f SOURCE_VERSION ]]; then
        version="$(cat SOURCE_VERSION)"
        source_label="GitHub Release 源码包"
        # Official archives follow the Swift and Python updater floor.
        # Historical Git checkouts can still build the local 0.1 series.
        minimum_minor=2
    elif [[ -r Scripts/archive-ref ]]; then
        ref=$(head -1 Scripts/archive-ref)
        # A previous series' last tag cannot identify a snapshot after a VERSION reset.
        line="${version%.*}"
        snapshot='[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}'
        if [[ "$ref" == "v$line."* && "$ref" =~ ^v($snapshot)(-([0-9]+)-g[0-9a-f]+)?$ ]]; then
            version="${BASH_REMATCH[1]}"
            offset="${BASH_REMATCH[3]:-0}"
        elif [[ "${PWD##*/}" == "quintbar-$line."* && "${PWD##*/}" =~ ^quintbar-($snapshot)$ ]]; then
            version="${BASH_REMATCH[1]}"
            source_label="GitHub 标签源码目录"
        elif [[ "$ref" != '$Format:'* ]]; then
            fail '源码快照无法确定精确版本。'
        fi
    fi
    # Reserve four decimal digits per component.
    part='0|[1-9][0-9]{0,3}'
    [[ "$version" =~ ^($part)\.($part)\.($part)$ ]] || fail 'VERSION 或 SOURCE_VERSION 格式无效。'
    major=${BASH_REMATCH[1]}
    minor=${BASH_REMATCH[2]}
    patch=$((BASH_REMATCH[3] + offset))
    (( major > 0 || minor >= minimum_minor )) || fail 'VERSION 或 SOURCE_VERSION 格式无效。'
    (( patch < 10000 )) || fail '当前版本序列已用完，请更新版本基线。'
    version="$major.$minor.$patch"
    build=$(((major * 10000 + minor) * 10000 + patch))
else
    fail '缺少 VERSION 文件。'
fi
case "${1:-}" in
    --build) printf '%s\n' "$build" ;;
    --source) printf '%s\n' "$source_label" ;;
    '') printf '%s\n' "$version" ;;
    *) exit 2 ;;
esac
