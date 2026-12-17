#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wine-gaming-z-drive.XXXXXX")"
    export WINE_GAMING_HOME="$TEST_ROOT"
    export WINE_GAMING_CACHE="$TEST_ROOT/cache"
    export WINE_GAMING_APPS_DIR="$TEST_ROOT/apps"
    export WINE_DIR="$TEST_ROOT"
    export WINEPREFIX="$TEST_ROOT/prefix"
    export HOME="$TEST_ROOT/home"
    export PROTON_DIR="$TEST_ROOT/proton-ge"
    export BIN_DIR="$TEST_ROOT/bin"
    export APPS_DIR="$TEST_ROOT/apps"
    export PATH="$TEST_ROOT/bin:$PATH"

    mkdir -p \
        "$WINEPREFIX/pfx/dosdevices" \
        "$WINEPREFIX/pfx/drive_c" \
        "$HOME" \
        "$PROTON_DIR" \
        "$BIN_DIR" \
        "$APPS_DIR"

    cat >"$BIN_DIR/wineserver" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    cat >"$BIN_DIR/wineboot" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    chmod +x "$BIN_DIR/wineserver" "$BIN_DIR/wineboot"

    source "$PROJECT_ROOT/lib/utils.sh"
    source "$PROJECT_ROOT/lib/prefix.sh"
}

teardown() {
    rm -rf -- "$TEST_ROOT"
}

assert_symlink() {
    local link="$1"
    local expected="$2"
    [ -L "$link" ]
    [ "$(readlink "$link")" = "$expected" ]
}

assert_absent() {
    local path="$1"
    [ ! -e "$path" ]
    [ ! -L "$path" ]
}

@test "legacy z-sandbox migrates to host root" {
    ln -sfn "../drive_c/z-sandbox" "$WINEPREFIX/pfx/dosdevices/z:"
    ln -sfn "/dev/null" "$WINEPREFIX/pfx/dosdevices/z::"

    _sandbox_z_drive

    assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "/"
    assert_absent "$WINEPREFIX/pfx/dosdevices/z::"
}

@test "fix-z-drive remains hidden after launch-time reapply" {
    ln -sfn "/" "$WINEPREFIX/pfx/dosdevices/z:"

    fix_z_drive >/dev/null 2>&1
    _sandbox_z_drive

    assert_absent "$WINEPREFIX/pfx/dosdevices/z:"
    assert_absent "$WINEPREFIX/pfx/dosdevices/z::"
}

@test "unmount-z remains hidden and mount-z restores host root" {
    ln -sfn "/" "$WINEPREFIX/pfx/dosdevices/z:"

    unmount_z >/dev/null 2>&1
    _sandbox_z_drive

    assert_absent "$WINEPREFIX/pfx/dosdevices/z:"
    assert_absent "$WINEPREFIX/pfx/dosdevices/z::"

    mount_z >/dev/null 2>&1
    _sandbox_z_drive

    assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "/"
    assert_absent "$WINEPREFIX/pfx/dosdevices/z::"
}

@test "custom Z target is preserved" {
    mkdir -p "$TEST_ROOT/custom-location"

    configure_wine_drives Z "$TEST_ROOT/custom-location" >/dev/null 2>&1
    _sandbox_z_drive

    assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "$TEST_ROOT/custom-location"
    assert_absent "$WINEPREFIX/pfx/dosdevices/z::"
}

@test "custom G drive persists without a null volume link" {
    mkdir -p "$TEST_ROOT/Games"

    configure_wine_drives G "$TEST_ROOT/Games" >/dev/null 2>&1

    assert_symlink "$WINEPREFIX/pfx/dosdevices/g:" "$TEST_ROOT/Games"
    assert_absent "$WINEPREFIX/pfx/dosdevices/g::"

    rm -f "$WINEPREFIX/pfx/dosdevices/g:"
    _prepare_drive_mappings

    assert_symlink "$WINEPREFIX/pfx/dosdevices/g:" "$TEST_ROOT/Games"
    assert_absent "$WINEPREFIX/pfx/dosdevices/g::"

    _map_external_drives

    assert_symlink "$WINEPREFIX/pfx/dosdevices/g:" "$TEST_ROOT/Games"
    assert_absent "$WINEPREFIX/pfx/dosdevices/g::"
}

@test "full setup prefix state stashes custom drives and Z mode" {
    mkdir -p "$TEST_ROOT/Games" "$WINEPREFIX/pfx"
    printf 'g|%s\n' "$TEST_ROOT/Games" >"$WINEPREFIX/pfx/.wg-drive-mappings"
    printf 'custom\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
    printf '%s\n' "$TEST_ROOT/Games" >"$WINEPREFIX/pfx/.wg-z-drive-target"

    _stash_prefix_state

    rm -f \
        "$WINEPREFIX/pfx/.wg-drive-mappings" \
        "$WINEPREFIX/pfx/.wg-z-drive-mode" \
        "$WINEPREFIX/pfx/.wg-z-drive-target"

    _unstash_prefix_state

    [ -f "$WINEPREFIX/pfx/.wg-drive-mappings" ]
    [ -f "$WINEPREFIX/pfx/.wg-z-drive-mode" ]
    [ -f "$WINEPREFIX/pfx/.wg-z-drive-target" ]
    grep -F "g|$TEST_ROOT/Games" "$WINEPREFIX/pfx/.wg-drive-mappings"
    grep -Fx 'custom' "$WINEPREFIX/pfx/.wg-z-drive-mode"
    grep -Fx "$TEST_ROOT/Games" "$WINEPREFIX/pfx/.wg-z-drive-target"
}

@test "external launcher wrapper restores host root Z mapping" {
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"
    source "$PROJECT_ROOT/lib/profile.sh"
    source "$PROJECT_ROOT/lib/user_registry.sh"
    source "$PROJECT_ROOT/lib/shortcuts.sh"

    cat >"$PROTON_DIR/proton" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    chmod +x "$PROTON_DIR/proton"

    mkdir -p "$TEST_ROOT/games/HostLocation"
    touch \
        "$TEST_ROOT/games/HostLocation/TestGame.exe" \
        "$TEST_ROOT/games/HostLocation/goggame-123.ico"

    run create_external_shortcut "$TEST_ROOT/games/HostLocation/TestGame.exe" "Test Game"
    [ "$status" -eq 0 ]

    launcher="$(find "$BIN_DIR" -maxdepth 1 -type f -name 'ext-*' | head -1)"
    [ -n "$launcher" ]

    ln -sfn "../drive_c/z-sandbox" "$WINEPREFIX/pfx/dosdevices/z:"
    run bash "$launcher"
    [ "$status" -eq 0 ]

    assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "/"
    assert_absent "$WINEPREFIX/pfx/dosdevices/z::"
}
