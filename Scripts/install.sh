#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
check_only=0
online_build=""
if [[ "${1:-}" == --check ]]; then check_only=1; shift; fi
require_closed=0
resume_mode=""
if [[ "${1:-}" == --online || "${1:-}" == --online-closed ]]; then
    if [[ "$1" == --online-closed ]]; then require_closed=1; fi
    online_build="${2:-}"
    [[ "$online_build" =~ ^[0-9]+$ ]] || exit 2
    shift 2
fi
if [[ "$#" == 0 ]]; then
    source_path="$PWD/build/QuintBar.zip"
    if [[ ! -f "$source_path" ]]; then source_path="$PWD/build/QuintBar.app"; fi
elif [[ "$#" == 2 && "$1" == --from ]]; then
    source_path="$2"
    if [[ "$source_path" != /* ]]; then source_path="$PWD/$source_path"; fi
else
    echo "用法为 Scripts/install.sh [--check] [--from QuintBar.zip 或 QuintBar.app 的路径]" >&2
    exit 2
fi
[[ -d "$source_path" || ( -f "$source_path" && "$source_path" == *.zip ) ]] ||
    { echo "找不到构建产物，请先运行 ./build.sh" >&2; exit 1; }

install_root="${QUINTBAR_INSTALL_ROOT:-$HOME/Applications}"
destination="$install_root/QuintBar.app"
mkdir -p "$install_root"
exec 9>>"$install_root/.quintbar-install.lock"
/usr/bin/lockf -t 30 9

stage=$(mktemp -d "$install_root/.quintbar-install.XXXXXX")
cleanup() {
    if [[ -d "$stage/previous.bundle" && ! -e "$destination" && ! -L "$destination" ]]; then
        if ! mv "$stage/previous.bundle" "$destination"; then
            printf '恢复失败，旧版保存在 %s\n' "$stage/previous.bundle" >&2
            return 1
        fi
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

incoming="$stage/incoming"
app="$incoming/QuintBar.app"
mkdir "$incoming"
if [[ -d "$source_path" ]]; then
    ditto "$source_path" "$app"
else
    ditto -x -k "$source_path" "$incoming"
fi
[[ ! -L "$app" ]] || { echo "安装包内的应用必须是实际目录。" >&2; exit 1; }
[[ -x "$app/Contents/MacOS/QuintBar" ]] || { echo "请先运行 ./build.sh" >&2; exit 1; }
app_bid=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")
case "$app_bid" in
  com.dockerun.quintbar|com.dockerun.quintbar.staging|com.dockerun.quintbar.dev|local.quintbar.app) ;;
  *) echo "应用标识与 QuintBar 不符：$app_bid" >&2; exit 1 ;;
esac
codesign --verify --deep --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Contents/Info.plist")
origin=$(/usr/libexec/PlistBuddy -c 'Print QuintBarBuildSource' "$app/Contents/Info.plist" 2>/dev/null || printf '旧构建，未标注来源')
printf '即将安装 QuintBar %s（构建 %s）\n来源 %s\n目标 %s\n' "$version" "$build" "$origin" "$destination"
if codesign -dvv "$app" 2>&1 | grep -qi '^Signature=adhoc'; then
    echo '此包使用临时签名。升级后若权限失效，请在工作台的「权限与签名」重新申请。'
fi
rollback="$PWD/build/rollback"
if [[ -n "$online_build" ]]; then
    [[ "$app_bid" == local.quintbar.app && "$build" == "$online_build" && -d "$destination" ]] || {
        echo '在线更新包标识、版本或安装位置不符合要求。' >&2; exit 1; }
    rollback="$HOME/Library/Application Support/QuintBar/Rollback"
fi
[[ ! -L "$destination" ]] || { echo "安装路径指向符号链接，请检查该路径。" >&2; exit 1; }
if [[ -e "$destination" ]]; then
    installed_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist")
    case "$installed_id" in
      com.dockerun.quintbar|com.dockerun.quintbar.staging|com.dockerun.quintbar.dev|local.quintbar.app) ;;
      *) echo "安装路径已由其他应用使用：$installed_id" >&2; exit 1 ;;
    esac
    if [[ -n "$online_build" ]]; then
        prev=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$destination/Contents/Info.plist")
        [[ "$app_bid" == "$installed_id" && "$prev" =~ ^[0-9]+$ && "$build" -gt "$prev" ]] || {
            echo '当前版本已变化或更新渠道不匹配，已取消安装。' >&2; exit 1; }
    fi
    python3 Scripts/signing-continuity.py --allow-adhoc-migration "$destination" "$app"
    if [[ "$check_only" == 1 ]]; then exit 0; fi
    bash Scripts/backup-update.sh "$destination" "$app" "$rollback"
    if [[ "$require_closed" == 1 ]]; then
        xcrun swift Scripts/StopForUpdate.swift "$destination" --require-closed
    elif [[ -n "$online_build" ]]; then
        xcrun swift Scripts/StopForUpdate.swift "$destination" --online-version "$version"
    else
        resume_mode=$(xcrun swift Scripts/StopForUpdate.swift "$destination")
    fi
    mv "$destination" "$stage/previous.bundle"
fi
if [[ "$check_only" == 1 ]]; then exit 0; fi
mv "$app" "$destination"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$destination" || echo "应用注册待系统刷新" >&2
if [[ -d "$destination/Contents/PlugIns/QuintBarFinder.appex" ]]; then
    finder_bid=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/PlugIns/QuintBarFinder.appex/Contents/Info.plist" 2>/dev/null || true)
    if [[ -n "$finder_bid" ]]; then
        pluginkit -e ignore -i "$finder_bid" 2>/dev/null || true
        sleep 0.25
    fi
    pluginkit -a "$destination/Contents/PlugIns/QuintBarFinder.appex" || echo "Finder 扩展注册待系统刷新" >&2
    if [[ -n "$finder_bid" ]]; then
        pluginkit -e use -i "$finder_bid" 2>/dev/null || true
    fi
fi
/System/Library/CoreServices/pbs -flush 2>/dev/null || true
/System/Library/CoreServices/pbs -update || echo "系统服务待刷新" >&2
launch=("$destination")
if [[ "$resume_mode" == resume-menu-bar ]]; then
    launch=(-g "$destination" --args --resume-menu-bar)
fi
if ! open "${launch[@]}"; then
    if [[ -d "$stage/previous.bundle" ]]; then
        mv "$destination" "$stage/failed.bundle"
        mv "$stage/previous.bundle" "$destination"
        open "$destination" || :
    fi
    echo "新版启动失败，请检查安装状态。" >&2
    exit 1
fi
printf '已安装 %s\n' "$destination"
