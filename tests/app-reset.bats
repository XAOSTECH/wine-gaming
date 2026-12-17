#!/usr/bin/env bats

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wine-gaming-app-reset.XXXXXX")"
    export WINE_GAMING_HOME="$TEST_ROOT"
    export WINE_GAMING_CACHE="$TEST_ROOT/cache"
    export WINE_GAMING_APPS_DIR="$TEST_ROOT/apps"
    export WINE_DIR="$TEST_ROOT"
    export WINEPREFIX="$TEST_ROOT/prefix"
    export HOME="$TEST_ROOT/home"
    export PROTON_DIR="$TEST_ROOT/proton-ge"
    export BIN_DIR="$TEST_ROOT/bin"
    export APPS_DIR="$TEST_ROOT/apps"
    export BACKUP_DIR="$TEST_ROOT/backup"
    UBISOFT_INSTALLER="$PROJECT_ROOT/installers/UbisoftConnectInstaller.exe"
    UBISOFT_INSTALLER_CREATED=0
    UBISOFT_INSTALLER_BACKUP=""

    mkdir -p \
        "$WINEPREFIX/pfx/dosdevices" \
        "$WINEPREFIX/pfx/drive_c" \
        "$HOME" \
        "$PROTON_DIR" \
        "$BIN_DIR" \
        "$APPS_DIR" \
        "$BACKUP_DIR"

    mkdir -p "$PROJECT_ROOT/installers"
    if [ -f "$UBISOFT_INSTALLER" ]; then
        UBISOFT_INSTALLER_BACKUP="$TEST_ROOT/UbisoftConnectInstaller.exe"
        cp "$UBISOFT_INSTALLER" "$UBISOFT_INSTALLER_BACKUP"
    else
        UBISOFT_INSTALLER_CREATED=1
        touch "$UBISOFT_INSTALLER"
    fi

    source "$PROJECT_ROOT/lib/utils.sh"
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"
    source "$PROJECT_ROOT/lib/installer.sh"
    source "$PROJECT_ROOT/lib/apps.sh"
    source "$PROJECT_ROOT/lib/launch.sh"
    source "$PROJECT_ROOT/lib/profile.sh"
    source "$PROJECT_ROOT/lib/user_registry.sh"
    source "$PROJECT_ROOT/lib/prefix.sh"
    source "$PROJECT_ROOT/lib/shortcuts.sh"
}

teardown() {
    if [ "${UBISOFT_INSTALLER_CREATED:-0}" -eq 1 ]; then
        rm -f "$UBISOFT_INSTALLER"
    elif [ -n "${UBISOFT_INSTALLER_BACKUP:-}" ]; then
        cp "$UBISOFT_INSTALLER_BACKUP" "$UBISOFT_INSTALLER"
    fi
    rm -rf -- "$TEST_ROOT"
}

@test "uninstall GOG removes a detected alternate executable location" {
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"

    local gog_dir="$WINEPREFIX/pfx/drive_c/users/steamuser/Applications/GOG Galaxy"
    mkdir -p "$gog_dir"
    touch "$gog_dir/GalaxyClient.exe"

    local gog_data="$WINEPREFIX/pfx/drive_c/users/steamuser/AppData/Local/GOG.com/Galaxy"
    mkdir -p "$gog_data"
    touch "$gog_data/login.dat"

    uninstall_app gog-galaxy

    [ ! -e "$gog_dir/GalaxyClient.exe" ]
    [ ! -e "$gog_dir" ]
    [ ! -e "$gog_data/login.dat" ]
}

@test "reset GOG reinstalls and restores launcher login data" {
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"

    local gog_dir="$WINEPREFIX/pfx/drive_c/Program Files (x86)/GOG Galaxy"
    local gog_data="$WINEPREFIX/pfx/drive_c/users/steamuser/AppData/Local/GOG.com"
    mkdir -p "$gog_dir" "$gog_data/Galaxy"
    touch "$gog_dir/GalaxyClient.exe"
    touch "$gog_data/Galaxy/login.dat"

    kill_wine() {
        return 0
    }

    _install_with_fallback() {
        mkdir -p "$gog_dir"
        touch "$gog_dir/GalaxyClient.exe"
        return 0
    }

    run reset_app gog-galaxy

    [ "$status" -eq 0 ]
    [ -f "$gog_dir/GalaxyClient.exe" ]
    [ -f "$gog_data/Galaxy/login.dat" ]
}

@test "Ubisoft local installer is discovered and preferred" {
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"
    source "$PROJECT_ROOT/lib/prefix.sh"

    local installer
    installer=$(find_local_installer ubisoft-connect)

    [ -f "$installer" ]
    [ "$(basename "$installer")" = "UbisoftConnectInstaller.exe" ]

    install_app() {
        [ "$1" = "ubisoft-connect" ]
        [ "$2" = "$installer" ]
    }

    run _install_with_fallback ubisoft-connect
    [ "$status" -eq 0 ]
}

@test "Ubisoft modern executable location is detected" {
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"

    local ubisoft_dir="$WINEPREFIX/pfx/drive_c/Program Files (x86)/Ubisoft/Ubisoft Game Launcher"
    mkdir -p "$ubisoft_dir"
    touch "$ubisoft_dir/upc.exe"

    run find_app_exe ubisoft-connect

    [ "$status" -eq 0 ]
    [ "$output" = "$ubisoft_dir/upc.exe" ]
}

@test "quick --pfx removes prefix and restores launcher and prefix state" {
    source "$PROJECT_ROOT/lib/config.sh"
    source "$PROJECT_ROOT/lib/registry.sh"

    mkdir -p "$WINEPREFIX/pfx/drive_c/users/steamuser/AppData/Local/GOG.com/Galaxy"
    touch "$WINEPREFIX/pfx/drive_c/users/steamuser/AppData/Local/GOG.com/Galaxy/login.dat"
    mkdir -p "$WINEPREFIX/pfx/dosdevices"
    touch "$WINEPREFIX/pfx/.wg-drive-mappings"
    touch "$WINEPREFIX/pfx/.wg-z-drive-mode"

    kill_wine() {
        return 0
    }

    init() {
        mkdir -p "$WINEPREFIX/pfx/drive_c"
        return 0
    }

    _install_with_fallback() {
        mkdir -p "$WINEPREFIX/pfx/drive_c/Program Files (x86)/GOG Galaxy"
        touch "$WINEPREFIX/pfx/drive_c/Program Files (x86)/GOG Galaxy/GalaxyClient.exe"
        return 0
    }

    check_proton() {
        return 0
    }

    run quick_setup --pfx

    [ "$status" -eq 0 ]
    [ -f "$WINEPREFIX/pfx/drive_c/Program Files (x86)/GOG Galaxy/GalaxyClient.exe" ]
    [ -f "$WINEPREFIX/pfx/drive_c/users/steamuser/AppData/Local/GOG.com/Galaxy/login.dat" ]
    [ -f "$WINEPREFIX/pfx/.wg-drive-mappings" ]
    [ -f "$WINEPREFIX/pfx/.wg-z-drive-mode" ]
}
