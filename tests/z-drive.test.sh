#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

TEST_ROOT=""
FAILED=0

fail() {
    echo "  FAIL: $*" >&2
    FAILED=$((FAILED + 1))
}

pass() {
    echo "  PASS: $*"
}

new_prefix() {
    TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/wine-gaming-z-drive.XXXXXX")
    export WINEPREFIX="$TEST_ROOT/prefix"
    export WINE_DIR="$TEST_ROOT"
    mkdir -p "$WINEPREFIX/pfx/dosdevices" "$WINEPREFIX/pfx/drive_c"
}

cleanup_prefix() {
    rm -rf -- "$TEST_ROOT"
    TEST_ROOT=""
}

assert_symlink() {
    local link="$1"
    local expected="$2"
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$expected" ]; then
        return 0
    fi
    fail "expected symlink $link -> $expected"
    return 1
}

assert_absent() {
    local path="$1"
    if [ -e "$path" ] || [ -L "$path" ]; then
        fail "expected $path to be absent"
        return 1
    fi
    return 0
}

source "$PROJECT_ROOT/lib/utils.sh"
source "$PROJECT_ROOT/lib/prefix.sh"

echo "Z: drive migration"
new_prefix
ln -sfn "../drive_c/z-sandbox" "$WINEPREFIX/pfx/dosdevices/z:"
ln -sfn "/dev/null" "$WINEPREFIX/pfx/dosdevices/z::"
_sandbox_z_drive
assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "/" || true
assert_symlink "$WINEPREFIX/pfx/dosdevices/z::" "/dev/null" || true
if [ -L "$WINEPREFIX/pfx/dosdevices/z:" ] && [ "$(readlink "$WINEPREFIX/pfx/dosdevices/z:")" = "/" ]; then
    pass "legacy z-sandbox migrates to host root"
fi
cleanup_prefix

echo "Z: removed state"
new_prefix
ln -sfn "/" "$WINEPREFIX/pfx/dosdevices/z:"
fix_z_drive >/dev/null 2>&1
_sandbox_z_drive
assert_absent "$WINEPREFIX/pfx/dosdevices/z:" || true
assert_absent "$WINEPREFIX/pfx/dosdevices/z::" || true
if [ ! -e "$WINEPREFIX/pfx/dosdevices/z:" ] && [ ! -L "$WINEPREFIX/pfx/dosdevices/z:" ]; then
    pass "fix-z-drive remains hidden after launch-time reapply"
fi
cleanup_prefix

echo "Z: hidden state"
new_prefix
ln -sfn "/" "$WINEPREFIX/pfx/dosdevices/z:"
unmount_z >/dev/null 2>&1
_sandbox_z_drive
assert_absent "$WINEPREFIX/pfx/dosdevices/z:" || true
assert_absent "$WINEPREFIX/pfx/dosdevices/z::" || true
if [ ! -e "$WINEPREFIX/pfx/dosdevices/z:" ] && [ ! -L "$WINEPREFIX/pfx/dosdevices/z:" ]; then
    pass "unmount-z remains hidden after launch-time reapply"
fi
mount_z >/dev/null 2>&1
_sandbox_z_drive
assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "/" || true
if [ -L "$WINEPREFIX/pfx/dosdevices/z:" ] && [ "$(readlink "$WINEPREFIX/pfx/dosdevices/z:")" = "/" ]; then
    pass "mount-z restores host root"
fi
cleanup_prefix

echo "Z: custom target state"
new_prefix
mkdir -p "$TEST_ROOT/custom-location"
printf 'custom\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
printf '%s\n' "$TEST_ROOT/custom-location" >"$WINEPREFIX/pfx/.wg-z-drive-target"
_sandbox_z_drive
assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "$TEST_ROOT/custom-location" || true
assert_symlink "$WINEPREFIX/pfx/dosdevices/z::" "/dev/null" || true
if [ -L "$WINEPREFIX/pfx/dosdevices/z:" ] && [ "$(readlink "$WINEPREFIX/pfx/dosdevices/z:")" = "$TEST_ROOT/custom-location" ]; then
    pass "custom Z target is preserved"
fi
cleanup_prefix

echo "External launcher wrapper"
new_prefix
export HOME="$TEST_ROOT/home"
export WINE_GAMING_HOME="$TEST_ROOT"
export WINE_GAMING_APPS_DIR="$TEST_ROOT/apps"
export WINE_DIR="$TEST_ROOT/prefix"
export WINEPREFIX="$TEST_ROOT/prefix"
export PROTON_DIR="$TEST_ROOT/proton-ge"
export BIN_DIR="$TEST_ROOT/bin"
export APPS_DIR="$TEST_ROOT/apps"
mkdir -p "$HOME" "$PROTON_DIR" "$BIN_DIR" "$APPS_DIR" "$WINEPREFIX/pfx/dosdevices" "$WINEPREFIX/pfx/drive_c"
cat >"$PROTON_DIR/proton" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$PROTON_DIR/proton"
mkdir -p "$TEST_ROOT/games/HostLocation"
touch "$TEST_ROOT/games/HostLocation/TestGame.exe"
touch "$TEST_ROOT/games/HostLocation/goggame-123.ico"

source "$PROJECT_ROOT/lib/config.sh"
source "$PROJECT_ROOT/lib/utils.sh"
source "$PROJECT_ROOT/lib/registry.sh"
source "$PROJECT_ROOT/lib/profile.sh"
source "$PROJECT_ROOT/lib/user_registry.sh"
source "$PROJECT_ROOT/lib/shortcuts.sh"

set +e
create_external_shortcut "$TEST_ROOT/games/HostLocation/TestGame.exe" "Test Game" >/dev/null 2>&1
shortcut_status=$?
set -e
if [ "$shortcut_status" -ne 0 ]; then
    fail "generated external launcher wrapper creation returned status $shortcut_status"
fi
launcher=$(find "$BIN_DIR" -maxdepth 1 -type f -name 'ext-*' | head -1)
if [ -z "$launcher" ]; then
    fail "generated external launcher wrapper was not found"
else
    ln -sfn "../drive_c/z-sandbox" "$WINEPREFIX/pfx/dosdevices/z:"
    bash "$launcher" >/dev/null 2>&1
    assert_symlink "$WINEPREFIX/pfx/dosdevices/z:" "/" || true
    if [ -L "$WINEPREFIX/pfx/dosdevices/z:" ] && [ "$(readlink "$WINEPREFIX/pfx/dosdevices/z:")" = "/" ]; then
        pass "external launcher wrapper restores host root Z mapping"
    fi
fi
cleanup_prefix

exit "$FAILED"
