#!/bin/bash
# Single source of truth for macOS SDK detection, deployment target selection,
# Swift/Clang compatibility flags, and optional subsystem capability flags.
#
# Usage (sourced by build.sh, test.sh, and module scripts):
#   source Scripts/build-config.sh
#   quintbar_configure_build "$@"
#
# Supported flags / environment overrides:
#   --min-macos <13.0|14.0|...>   (env: QUINTBAR_MIN_MACOS, default: 13.0)
#   --with-gestures               (require Rust >= 1.85 and build QuintBarTouch)
#   --without-gestures            (disable Trackpad Gestures module; no Rust required)
#   --with-fans / --without-fans  (toggle SMC Fan Control helper & service)
#   --with-finder / --without-finder (toggle FinderSync extension)
#   --strict                      (fail instead of auto-degrading missing optional tools)
#   --summary                     (print resolved compatibility & feature matrix)
#
# Testing override:
#   QUINTBAR_SIMULATE_SDK_MAJOR=<13|14|15|26|27>  Simulate compiling against an older SDK.

quintbar_semver_ge() {
    local lhs="$1" rhs="$2"
    local l1 l2 l3 r1 r2 r3
    IFS='.' read -r l1 l2 l3 <<< "${lhs%%-*}"
    IFS='.' read -r r1 r2 r3 <<< "${rhs%%-*}"
    l1=${l1:-0}; l2=${l2:-0}; l3=${l3:-0}
    r1=${r1:-0}; r2=${r2:-0}; r3=${r3:-0}
    if (( l1 != r1 )); then (( l1 > r1 )); return; fi
    if (( l2 != r2 )); then (( l2 > r2 )); return; fi
    (( l3 >= r3 ))
}

quintbar_detect_rust() {
    if ! command -v "${CARGO:-cargo}" >/dev/null 2>&1; then
        export PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin"
    fi
    if ! command -v "${CARGO:-cargo}" >/dev/null 2>&1 && test -x "$HOME/Library/Caches/QuintBarBuild/rust/bin/cargo"; then
        export PATH="$HOME/Library/Caches/QuintBarBuild/rust/bin:$PATH"
    fi
    QUINTBAR_RUST_VERSION=""
    QUINTBAR_RUST_OK=0
    if command -v "${CARGO:-cargo}" >/dev/null 2>&1 && command -v rustc >/dev/null 2>&1; then
        QUINTBAR_RUST_VERSION=$(rustc --version 2>/dev/null | awk '{print $2}' || true)
        if [[ -n "$QUINTBAR_RUST_VERSION" ]] && quintbar_semver_ge "$QUINTBAR_RUST_VERSION" "1.85.0"; then
            QUINTBAR_RUST_OK=1
        fi
    fi
    export QUINTBAR_RUST_VERSION QUINTBAR_RUST_OK
}

quintbar_configure_build() {
    local req_min="${QUINTBAR_MIN_MACOS:-13.0}"
    local gestures_mode="${QUINTBAR_GESTURES_MODE:-auto}" # auto | on | off
    local fans_mode="${QUINTBAR_FANS_MODE:-on}"           # on | off
    local finder_mode="${QUINTBAR_FINDER_MODE:-on}"       # on | off
    local strict="${QUINTBAR_STRICT_BUILD:-0}"
    local show_summary=0

    QUINTBAR_REMAINING_ARGS=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --min-macos)
                [[ $# -ge 2 ]] || { echo "缺少参数：--min-macos <版本>" >&2; return 2; }
                req_min="$2"; shift 2 ;;
            --with-gestures) gestures_mode="on"; shift ;;
            --without-gestures) gestures_mode="off"; shift ;;
            --with-fans) fans_mode="on"; shift ;;
            --without-fans) fans_mode="off"; shift ;;
            --with-finder) finder_mode="on"; shift ;;
            --without-finder) finder_mode="off"; shift ;;
            --strict) strict=1; shift ;;
            --summary) show_summary=1; shift ;;
            *) QUINTBAR_REMAINING_ARGS+=("$1"); shift ;;
        esac
    done

    # 1. Detect active macOS SDK version (allow simulation for matrix verification).
    local real_sdk
    if ! real_sdk=$(xcrun --show-sdk-version --sdk macosx 2>/dev/null) || [[ -z "$real_sdk" ]]; then
        echo "错误：未检测到 macOS SDK。请先运行 xcode-select --install 安装命令行工具（或安装 Xcode）。" >&2
        return 1
    fi
    local effective_sdk="$real_sdk"
    if [[ -n "${QUINTBAR_SIMULATE_SDK_MAJOR:-}" ]]; then
        effective_sdk="${QUINTBAR_SIMULATE_SDK_MAJOR}.0"
    fi
    local sdk_major="${effective_sdk%%.*}"
    [[ "$sdk_major" =~ ^[0-9]+$ ]] || sdk_major=14

    if (( sdk_major < 13 )); then
        echo "错误：当前 macOS SDK ($effective_sdk) 低于最低要求 macOS 13.0 SDK。" >&2
        return 1
    fi

    # Validate & clamp deployment target: >= 13.0 and <= effective SDK major.
    if ! [[ "$req_min" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        echo "错误：无效的 --min-macos 版本号：$req_min" >&2
        return 2
    fi
    local min_major="${req_min%%.*}"
    if (( min_major < 13 )); then
        echo "警告：QuintBar 最低运行系统为 macOS 13.0，已自动提升部署目标 $req_min -> 13.0。" >&2
        req_min="13.0"
        min_major=13
    fi
    if (( min_major > sdk_major )); then
        echo "警告：部署目标 ($req_min) 高于当前 SDK ($effective_sdk)，已自动调整为 ${sdk_major}.0。" >&2
        req_min="${sdk_major}.0"
    fi
    [[ "$req_min" == *.* ]] || req_min="${req_min}.0"

    export QUINTBAR_SDK_VERSION="$effective_sdk"
    export QUINTBAR_REAL_SDK_VERSION="$real_sdk"
    export QUINTBAR_SDK_MAJOR="$sdk_major"
    export QUINTBAR_MIN_MACOS="$req_min"
    export MACOSX_DEPLOYMENT_TARGET="$req_min"
    export QUINTBAR_ARCH="${QUINTBAR_ARCH:-$(uname -m)}"
    export QUINTBAR_TARGET="${QUINTBAR_ARCH}-apple-macos${req_min}"
    export QUINTBAR_CLANG_MIN_FLAG="-mmacosx-version-min=${req_min}"

    # 2. Detect optional toolchain dependencies & resolve feature flags.
    quintbar_detect_rust
    local prebuilt_gesture_lib="$PWD/build/gesture-core-macos-${req_min}/release/libgesture_recognizer.a"
    local prebuilt_gesture_fresh=0
    if [[ -f "$prebuilt_gesture_lib" ]]; then
        local stale_rs
        stale_rs=$(find Gestures/Core/Cargo.toml Gestures/Core/Cargo.lock Gestures/Core/src -newer "$prebuilt_gesture_lib" 2>/dev/null | head -n 1 || true)
        if [[ -z "$stale_rs" ]]; then
            prebuilt_gesture_fresh=1
        fi
    fi

    QUINTBAR_ENABLE_GESTURES=1
    QUINTBAR_GESTURES_REASON=""
    if [[ "$gestures_mode" == "off" ]]; then
        QUINTBAR_ENABLE_GESTURES=0
        QUINTBAR_GESTURES_REASON="构建参数 --without-gestures 已显式禁用"
    elif [[ "$QUINTBAR_RUST_OK" != "1" ]]; then
        if [[ "$prebuilt_gesture_fresh" == "1" && "$gestures_mode" != "on" && "$strict" != "1" ]]; then
            QUINTBAR_RUST_VERSION="预编译静态库缓存"
        elif [[ "$gestures_mode" == "on" || "$strict" == "1" ]]; then
            echo "错误：构建触控板手势识别器需要 Rust 1.85+ 与 Cargo（当前：${QUINTBAR_RUST_VERSION:-未安装}）。" >&2
            echo "提示：安装 Rust 1.85+，或使用 ./build.sh --without-gestures 跳过手势模块构建。" >&2
            return 1
        else
            QUINTBAR_ENABLE_GESTURES=0
            if [[ -n "$QUINTBAR_RUST_VERSION" ]]; then
                QUINTBAR_GESTURES_REASON="本机 Rust 版本为 ${QUINTBAR_RUST_VERSION}（需要 >= 1.85），已自动禁用触控板手势模块"
            else
                QUINTBAR_GESTURES_REASON="未检测到 Rust/Cargo 工具链，已自动禁用触控板手势模块"
            fi
        fi
    fi

    QUINTBAR_ENABLE_FANS=1
    QUINTBAR_FANS_REASON=""
    if [[ "$fans_mode" == "off" ]]; then
        QUINTBAR_ENABLE_FANS=0
        QUINTBAR_FANS_REASON="构建参数 --without-fans 已显式禁用"
    fi

    QUINTBAR_ENABLE_FINDER=1
    QUINTBAR_FINDER_REASON=""
    if [[ "$finder_mode" == "off" ]]; then
        QUINTBAR_ENABLE_FINDER=0
        QUINTBAR_FINDER_REASON="构建参数 --without-finder 已显式禁用"
    fi

    export QUINTBAR_ENABLE_GESTURES QUINTBAR_GESTURES_REASON
    export QUINTBAR_ENABLE_FANS QUINTBAR_FANS_REASON
    export QUINTBAR_ENABLE_FINDER QUINTBAR_FINDER_REASON

    # 3. Compose Swift conditional compilation flags.
    QUINTBAR_SWIFT_COMPAT_FLAGS=("-D" "QUINTBAR_SDK_EXPLICIT")
    if (( sdk_major >= 14 )); then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_SDK_MACOS_14"); fi
    if (( sdk_major >= 15 )); then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_SDK_MACOS_15"); fi
    if (( sdk_major >= 26 )); then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_SDK_MACOS_26"); fi
    if (( sdk_major >= 27 )); then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_SDK_MACOS_27"); fi

    # CommandLineTools 27.x omits libSwiftUIMacros.dylib while shipping sibling MacOSX26*.sdk.
    local swiftc_bin real_major
    real_major="${real_sdk%%.*}"
    swiftc_bin=$(xcrun --find swiftc 2>/dev/null || true)
    if [[ "$real_major" =~ ^[0-9]+$ ]] && (( real_major >= 27 )) && [[ -n "$swiftc_bin" ]]; then
        local macro_plugin="$(dirname "$swiftc_bin")/../lib/swift/host/plugins/libSwiftUIMacros.dylib"
        if [[ ! -f "$macro_plugin" ]]; then
            local sdk_path sdk_parent sibling_26
            sdk_path=$(xcrun --show-sdk-path --sdk macosx 2>/dev/null || true)
            sdk_parent=$(dirname "${sdk_path:-/nonexistent}")
            sibling_26=$(ls -d "$sdk_parent"/MacOSX26*.sdk 2>/dev/null | sort -V | tail -n 1 || true)
            if [[ -d "$sibling_26/System/Library/Frameworks/SwiftUI.framework" && -d "$sibling_26/System/Library/Frameworks/SwiftUICore.framework" ]]; then
                local repo_root
                repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
                local shim_dir="$repo_root/build/.swiftui-clt-shim"
                mkdir -p "$shim_dir"
                ln -sfn "$sibling_26/System/Library/Frameworks/SwiftUI.framework" "$shim_dir/SwiftUI.framework"
                ln -sfn "$sibling_26/System/Library/Frameworks/SwiftUICore.framework" "$shim_dir/SwiftUICore.framework"
                QUINTBAR_SWIFT_COMPAT_FLAGS+=("-F" "$shim_dir")
            fi
        fi
    fi

    if [[ "$QUINTBAR_ENABLE_GESTURES" == "0" ]]; then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_DISABLE_GESTURES"); fi
    if [[ "$QUINTBAR_ENABLE_FANS" == "0" ]]; then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_DISABLE_FANS"); fi
    if [[ "$QUINTBAR_ENABLE_FINDER" == "0" ]]; then QUINTBAR_SWIFT_COMPAT_FLAGS+=("-D" "QUINTBAR_DISABLE_FINDER"); fi

    if [[ "$show_summary" == "1" ]]; then
        quintbar_print_build_plan
    fi
}

quintbar_print_build_plan() {
    local glass="禁用（需 macOS 26+ SDK，自动回退至原生毛玻璃材质）"
    (( QUINTBAR_SDK_MAJOR >= 26 )) && glass="启用（macOS 26+ 运行时生效，低版本系统自动回退）"
    local overflow="禁用（需 macOS 27+ SDK，低版本使用独立备用入口）"
    (( QUINTBAR_SDK_MAJOR >= 27 )) && overflow="启用（macOS 27+ 运行时生效）"
    local sc_shot="SCStream 单帧兼容回退（macOS 13 SDK）"
    (( QUINTBAR_SDK_MAJOR >= 14 )) && sc_shot="SCScreenshotManager（macOS 14+）+ SCStream 兼容回退（macOS 13）"

    printf '环境与兼容配置：\n'
    printf '  - 目标架构与最低系统：%s（macOS %s+）\n' "$QUINTBAR_TARGET" "$QUINTBAR_MIN_MACOS"
    printf '  - 当前 macOS SDK：%s（真实 SDK：%s）\n' "$QUINTBAR_SDK_VERSION" "$QUINTBAR_REAL_SDK_VERSION"
    printf '  - 视觉材质 (Liquid Glass)：%s\n' "$glass"
    printf '  - 菜单栏原生双箭头接管：%s\n' "$overflow"
    printf '  - 区域截屏引擎：%s\n' "$sc_shot"
    printf '  - 触控板手势模块：%s%s\n' \
        "$([[ "$QUINTBAR_ENABLE_GESTURES" == "1" ]] && echo "启用（Rust ${QUINTBAR_RUST_VERSION}）" || echo "已禁用")" \
        "${QUINTBAR_GESTURES_REASON:+ — $QUINTBAR_GESTURES_REASON}"
    printf '  - 风扇控制模块：%s%s\n' \
        "$([[ "$QUINTBAR_ENABLE_FANS" == "1" ]] && echo "启用" || echo "已禁用")" \
        "${QUINTBAR_FANS_REASON:+ — $QUINTBAR_FANS_REASON}"
    printf '  - Finder 扩展模块：%s%s\n' \
        "$([[ "$QUINTBAR_ENABLE_FINDER" == "1" ]] && echo "启用" || echo "已禁用")" \
        "${QUINTBAR_FINDER_REASON:+ — $QUINTBAR_FINDER_REASON}"
}
