#!/bin/bash
# Centralized Swift source discovery for build.sh, test.sh, and verification scripts.
# Sourced scripts call `quintbar_collect_all_sources [--no-main]` which populates
# the bash array `QUINTBAR_SOURCES`.

quintbar_collect_dir_sources() {
    local dir="$1"
    local exclude_main="${2:-0}"
    [[ -d "$dir" ]] || return 0
    local file
    while IFS= read -r file; do
        [[ -n "$file" ]] || continue
        if [[ "$exclude_main" == "1" && "$(basename "$file")" == "main.swift" ]]; then
            continue
        fi
        QUINTBAR_SOURCES+=("$file")
    done < <(find "$dir" -name '*.swift' \
        -not -path '*/Tests/*' \
        -not -path '*/Service/*' \
        -not -path '*/Extension/*' | LC_ALL=C sort)
}

quintbar_collect_core_sources() {
    QUINTBAR_SOURCES=()
    quintbar_collect_dir_sources "Core" 0
}

quintbar_collect_app_sources() {
    local exclude_main=0
    [[ "${1:-}" == "--no-main" ]] && exclude_main=1
    QUINTBAR_SOURCES=()
    quintbar_collect_dir_sources "App" "$exclude_main"
}

quintbar_collect_all_sources() {
    local exclude_main=0
    [[ "${1:-}" == "--no-main" ]] && exclude_main=1
    QUINTBAR_SOURCES=()
    quintbar_collect_dir_sources "Core" 0
    quintbar_collect_dir_sources "App" "$exclude_main"
    quintbar_collect_dir_sources "AppUninstaller" 0
    quintbar_collect_dir_sources "Clipboard" 0
    quintbar_collect_dir_sources "CrossScreen" 0
    quintbar_collect_dir_sources "ImageTools" 0
    quintbar_collect_dir_sources "ImageTranslation" 0
    quintbar_collect_dir_sources "PDFTools" 0
    quintbar_collect_dir_sources "Gestures" 0
    quintbar_collect_dir_sources "Finder/Shared" 0
    quintbar_collect_dir_sources "Finder/Host" 0
    quintbar_collect_dir_sources "Selection" 0
    quintbar_collect_dir_sources "Keyboard" 0
    quintbar_collect_dir_sources "KeyLauncher" 0
    quintbar_collect_dir_sources "QuickTools" 0
    quintbar_collect_dir_sources "Shortcuts" 0
    quintbar_collect_dir_sources "Fans" 0
    quintbar_collect_dir_sources "Power" 0
    quintbar_collect_dir_sources "Display" 0
    quintbar_collect_dir_sources "Screenshots" 0
    quintbar_collect_dir_sources "WindowGather" 0
}
