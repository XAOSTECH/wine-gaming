#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wine-gaming-graphics.XXXXXX")"
    export WINE_GAMING_HOME="$TEST_ROOT"
    export WINE_DIR="$TEST_ROOT"
    export WINEPREFIX="$TEST_ROOT/prefix"
    export PROTON_DIR="$TEST_ROOT/proton-ge"
    export HOME="$TEST_ROOT/home"
    export XDG_CONFIG_HOME="$TEST_ROOT/config"
    mkdir -p "$WINEPREFIX/pfx/drive_c" "$PROTON_DIR" "$HOME"

    source "$PROJECT_ROOT/lib/utils.sh"
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/profile.sh"
}

teardown() {
    rm -rf -- "$TEST_ROOT"
}

@test "DX12 preset writes VKD3D, NVAPI and NTSync settings" {
    apply_graphics_preset dx12 gog-galaxy >/dev/null

    local file="$PROFILE_DIR/gog-galaxy.conf"
    [ -f "$file" ]
    grep -Fx 'VKD3D_FRAME_RATE=0' "$file"
    grep -Fx 'DXVK_ENABLE_NVAPI=1' "$file"
    grep -Fx 'PROTON_ENABLE_NVAPI=1' "$file"
    grep -Fx 'PROTON_USE_NTSYNC=1' "$file"

    load_profile gog-galaxy
    [ "$VKD3D_FRAME_RATE" = "0" ]
    [ "$PROTON_USE_NTSYNC" = "1" ]
}

@test "NVIDIA preset writes adaptive-sync and NVAPI settings" {
    apply_graphics_preset nvidia gog-galaxy >/dev/null

    local file="$PROFILE_DIR/gog-galaxy.conf"
    grep -Fx 'DXVK_ENABLE_NVAPI=1' "$file"
    grep -Fx 'PROTON_ENABLE_NVAPI=1' "$file"
    grep -Fx '__GL_GSYNC_ALLOWED=1' "$file"
    grep -Fx '__GL_VRR_ALLOWED=1' "$file"
    grep -Fx '__GL_MaxFramesAllowed=1' "$file"

    load_profile gog-galaxy
    [ "$DXVK_ENABLE_NVAPI" = "1" ]
    [ "${__GL_GSYNC_ALLOWED:-}" = "1" ]
}

@test "Balanced preset writes conservative DirectX defaults" {
    apply_graphics_preset balanced gog-galaxy >/dev/null

    local file="$PROFILE_DIR/gog-galaxy.conf"
    grep -Fx 'DXVK_FRAME_RATE=0' "$file"
    grep -Fx 'VKD3D_FRAME_RATE=0' "$file"
    grep -Fx 'WINEESYNC=1' "$file"
    grep -Fx 'WINEFSYNC=1' "$file"
}

@test "Unknown graphics preset is rejected" {
    run apply_graphics_preset unknown gog-galaxy
    [ "$status" -eq 1 ]
}

@test "DX12 and NVIDIA presets combine into one profile" {
    apply_graphics_presets 'dx12 nvidia' gog-galaxy >/dev/null

    local file="$PROFILE_DIR/gog-galaxy.conf"
    grep -Fx 'VKD3D_FRAME_RATE=0' "$file"
    grep -Fx 'PROTON_USE_NTSYNC=1' "$file"
    grep -Fx 'DXVK_ENABLE_NVAPI=1' "$file"
    grep -Fx '__GL_GSYNC_ALLOWED=1' "$file"
    grep -Fx '__GL_VRR_ALLOWED=1' "$file"

    load_profile gog-galaxy
    [ "$VKD3D_FRAME_RATE" = "0" ]
    [ "$PROTON_USE_NTSYNC" = "1" ]
    [ "$DXVK_ENABLE_NVAPI" = "1" ]
    [ "${__GL_GSYNC_ALLOWED:-}" = "1" ]
}

@test "init creates one balanced default graphics profile without overwriting it" {
    ensure_default_graphics_profile

    local file="$PROFILE_DIR/default.conf"
    [ -f "$file" ]
    grep -Fx 'DXVK_FRAME_RATE=0' "$file"
    grep -Fx 'VKD3D_FRAME_RATE=0' "$file"
    grep -Fx '__GL_SHADER_DISK_CACHE=1' "$file"
    grep -Fx 'WINEESYNC=1' "$file"
    grep -Fx 'WINEFSYNC=1' "$file"

    printf '%s\n' 'DXVK_FRAME_RATE=144' >>"$file"
    ensure_default_graphics_profile
    grep -Fx 'DXVK_FRAME_RATE=144' "$file"
}

@test "default profile and per-app profile merge at launch" {
    ensure_default_graphics_profile

    set_profile_value gog-galaxy 'DXVK_FRAME_RATE=144' 'VKD3D_FRAME_RATE=120'
    load_profile gog-galaxy

    [ "$DXVK_FRAME_RATE" = "144" ]
    [ "$VKD3D_FRAME_RATE" = "120" ]
    [ "$__GL_SHADER_DISK_CACHE" = "1" ]
}
