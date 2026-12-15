#!/bin/bash
# lib/apps.sh — App install, uninstall, and batch operations
# Sourced by setup; do not execute directly.
# Depends on: lib/config.sh, lib/utils.sh, lib/registry.sh, lib/installer.sh, lib/shortcuts.sh

# Build a Wine EOS compatibility layer.
# Strategy: PE-forwarding proxy DLL (preferred) or full stub (fallback).
#
# Proxy approach (when real EOSSDK-Win64-Shipping.dll is present):
#   - PE-forwards every export to EOSSDK-Win64-Shipping-real.dll (zero-overhead,
#     all calling conventions and arguments preserved by the OS loader).
#   - Only EOS_Platform_CheckForLauncherAndRestart and GetDesktopCrossplayStatus
#     are intercepted in C to return EOS_Success, suppressing the dialog.
#   - All EOS functionality (auth, connect, friends, store, anti-cheat SDK) runs
#     through the real SDK; only the local-service bootstrapper check is bypassed.
#
# Stub approach (fallback when real DLL is absent):
#   - Returns success/fake-handles for every call; prevents the dialogue but also
#     prevents EOS auth and online features from working.
_build_eos_compat_layer() {
    local _eos_dir="$WINEPREFIX/pfx/drive_c/Program Files (x86)/Epic Games/Epic Online Services"
    local _sys32="$WINEPREFIX/pfx/drive_c/windows/system32"
    local _portal_eos="$WINEPREFIX/pfx/drive_c/Program Files/Epic Games/Launcher/Portal/Extras/EOS"
    local _launcher_bin="$WINEPREFIX/pfx/drive_c/Program Files/Epic Games/Launcher/Portal/Binaries/Win64"
    local _mgw="x86_64-w64-mingw32-gcc"
    local _real_dll="$_eos_dir/EOSSDK-Win64-Shipping.dll"
    local _real_renamed="$_eos_dir/EOSSDK-Win64-Shipping-real.dll"

    command -v "$_mgw" &>/dev/null || {
        print_info "Installing MinGW cross-compiler for EOS compat layer..."
        sudo apt-get install -y gcc-mingw-w64 >/dev/null 2>&1 || {
            print_warning "gcc-mingw-w64 unavailable — EOS compat layer skipped"
            return 1
        }
    }

    local _bld
    _bld=$(mktemp -d)
    local _use_proxy=0

    # Prefer the launcher's own bundled EOSSDK (compiled and tested against this launcher version) over our extracted SDK (may have different CNG code paths that crash Wine).
    # The launcher places its DLL in Binaries/Win64; our proxy overwrites it, so we must save it FIRST (before any previous proxy run replaced it — detect by file size: the real SDK is ~20 MB; our proxy is a few KB).
    local _launcher_sdk="$_launcher_bin/EOSSDK-Win64-Shipping.dll"
    local _backend_dll=""
    if [ -f "$_launcher_sdk" ] \
        && [ "$(stat -c%s "$_launcher_sdk" 2>/dev/null || echo 0)" -gt 1048576 ]; then
        # Original launcher-bundled DLL still present — save it as proxy backend
        cp -f "$_launcher_sdk" "$_sys32/EOSSDK-Win64-Shipping-real.dll" 2>/dev/null \
            && _backend_dll="$_sys32/EOSSDK-Win64-Shipping-real.dll"
    fi
    # Fall back to the extracted EOS SDK if the launcher copy is gone/already a proxy
    if [ -z "$_backend_dll" ] && [ -f "$_real_renamed" ]; then
        _backend_dll="$_real_renamed"
    elif [ -z "$_backend_dll" ] && [ -f "$_real_dll" ]; then
        cp -f "$_real_dll" "$_real_renamed" 2>/dev/null && _backend_dll="$_real_renamed"
    fi

    # ── Proxy DLL (preferred: real SDK + dialogue intercept) ──────────────────
    if [ -n "$_backend_dll" ] && command -v objdump &>/dev/null; then
        # DEF file: two intercepted C functions + every other export PE-forwarded.
        {
            printf 'LIBRARY "EOSSDK-Win64-Shipping.dll"\nEXPORTS\n'
            printf '    EOS_Platform_CheckForLauncherAndRestart\n'
            printf '    EOS_Platform_GetDesktopCrossplayStatus\n'
            objdump -p "$_backend_dll" 2>/dev/null \
                | grep -oP '\] \K\S+' \
                | grep '^EOS_' \
                | grep -vxF 'EOS_Platform_CheckForLauncherAndRestart' \
                | grep -vxF 'EOS_Platform_GetDesktopCrossplayStatus' \
                | while IFS= read -r _fn; do
                    printf '    %s = EOSSDK-Win64-Shipping-real.%s\n' "$_fn" "$_fn"
                done
        } >"$_bld/proxy.def"

        cat >"$_bld/eos_proxy.c" <<'PROXYEOF'
#include <windows.h>
BOOL WINAPI DllMain(HINSTANCE h,DWORD r,LPVOID p){return TRUE;}
/* Return EOS_Success so Epic Launcher skips the 'Install Epic Online Services' dialog. */
__declspec(dllexport) int __cdecl EOS_Platform_CheckForLauncherAndRestart(void* h){return 0;}
__declspec(dllexport) int __cdecl EOS_Platform_GetDesktopCrossplayStatus(void* h,void* o){return 0;}
PROXYEOF

        if "$_mgw" -shared -Os -o "$_bld/EOSSDK-Win64-Shipping.dll" \
            "$_bld/eos_proxy.c" "$_bld/proxy.def" 2>/dev/null; then
            _use_proxy=1
            print_info "EOS proxy DLL built (real SDK forwarding + dialogue intercept)"
        else
            print_warning "Proxy DLL compilation failed — falling back to stub"
        fi
    fi

    # ── Stub DLL (fallback: fake handles, no real EOS) ──────────────────────
    if [ "$_use_proxy" -eq 0 ]; then
        cat >"$_bld/eos_stub.c" <<'STUBEOF'
#include <windows.h>
#define EOS_Success 0
static int _h[4];
#define FAKE ((void*)_h)
BOOL WINAPI DllMain(HINSTANCE h,DWORD r,LPVOID p){return TRUE;}
__declspec(dllexport) int         EOS_Initialize(const void*o){return EOS_Success;}
__declspec(dllexport) int         EOS_Shutdown(void){return EOS_Success;}
__declspec(dllexport) void*       EOS_Platform_Create(const void*o){return FAKE;}
__declspec(dllexport) void        EOS_Platform_Release(void*h){}
__declspec(dllexport) void        EOS_Platform_Tick(void*h){}
__declspec(dllexport) const char* EOS_GetVersion(void){return "1.19.1";}
__declspec(dllexport) int         EOS_Platform_CheckForLauncherAndRestart(void*h){return EOS_Success;}
__declspec(dllexport) int         EOS_Platform_GetDesktopCrossplayStatus(void*h,void*o){return EOS_Success;}
__declspec(dllexport) int         EOS_Logging_SetCallback(void*cb){return EOS_Success;}
__declspec(dllexport) int         EOS_Logging_SetLogLevel(int c,int l){return EOS_Success;}
#define G(n) __declspec(dllexport) void* n(void*h){return FAKE;}
G(EOS_Platform_GetConnectInterface) G(EOS_Platform_GetAuthInterface)
G(EOS_Platform_GetFriendsInterface) G(EOS_Platform_GetPresenceInterface)
G(EOS_Platform_GetUserInfoInterface) G(EOS_Platform_GetEcomInterface)
G(EOS_Platform_GetTitleStorageInterface) G(EOS_Platform_GetPlayerDataStorageInterface)
G(EOS_Platform_GetAchievementsInterface) G(EOS_Platform_GetStatsInterface)
G(EOS_Platform_GetLeaderboardsInterface) G(EOS_Platform_GetAntiCheatServerInterface)
G(EOS_Platform_GetAntiCheatClientInterface) G(EOS_Platform_GetLobbyInterface)
G(EOS_Platform_GetSessionsInterface) G(EOS_Platform_GetMetricsInterface)
G(EOS_Platform_GetP2PInterface) G(EOS_Platform_GetUIInterface)
G(EOS_Platform_GetModsInterface) G(EOS_Platform_GetReportsInterface)
G(EOS_Platform_GetSanctionsInterface) G(EOS_Platform_GetCustomInvitesInterface)
G(EOS_Platform_GetProgressionSnapshotInterface) G(EOS_Platform_GetKWSInterface)
G(EOS_Platform_GetRTCInterface) G(EOS_Platform_GetRTCAdminInterface)
G(EOS_Platform_GetVoiceInterface)
STUBEOF
        # Extend stub with auto-generated no-ops for remaining exports
        if [ -f "$_real_dll" ] && command -v objdump &>/dev/null; then
            objdump -p "$_real_dll" 2>/dev/null | grep -oP '\] \K\S+' | grep '^EOS_' | sort -u \
                | while IFS= read -r _fn; do
                    grep -qF "$_fn" "$_bld/eos_stub.c" && continue
                    [[ "$_fn" == *Interface ]] \
                        && printf '__declspec(dllexport) void* __cdecl %s(void* h){return FAKE;}\n' "$_fn" \
                        || printf '__declspec(dllexport) int __cdecl %s(void* h,...){return 0;}\n' "$_fn"
                done >>"$_bld/eos_stub.c"
        fi
        "$_mgw" -shared -Os -o "$_bld/EOSSDK-Win64-Shipping.dll" \
            "$_bld/eos_stub.c" -Wl,--kill-at 2>/dev/null || {
                rm -rf "$_bld"
                print_warning "EOS stub DLL compilation failed"; return 1
            }
    fi

    # ── Stub bootstrapper (shared by both paths) ─────────────────────────────
    cat >"$_bld/eos_boot.c" <<'BSEOF'
int main(void){return 0;}
BSEOF
    "$_mgw" -Os -o "$_bld/EOSBootstrapperApp.exe" "$_bld/eos_boot.c" 2>/dev/null || {
        rm -rf "$_bld"
        print_warning "EOS stub bootstrapper compilation failed"; return 1
    }

    # ── Deploy ───────────────────────────────────────────────────────────────
    mkdir -p "$_sys32" "$_eos_dir" "$_portal_eos" "$_launcher_bin"
    cp "$_bld/EOSSDK-Win64-Shipping.dll" "$_sys32/"
    if [ "$_use_proxy" -eq 1 ]; then
        # Ensure the backend (-real.dll) is reachable from system32 for the PE forwarder.
        # Never overwrite Binaries/Win64 if it still has the original launcher DLL
        # (size > 1MB means it's the original; let DllOverride in system32 handle intercept).
        [ -f "$_backend_dll" ] && cp "$_backend_dll" "$_sys32/EOSSDK-Win64-Shipping-real.dll" || true
        local _sz
        _sz=$(stat -c%s "$_launcher_sdk" 2>/dev/null || echo 0)
        if [ "$_sz" -le 1048576 ]; then
            # launcher_bin already has our old proxy (tiny) — replace it
            cp "$_bld/EOSSDK-Win64-Shipping.dll" "$_launcher_bin/"
            [ -f "$_backend_dll" ] && cp "$_backend_dll" "$_launcher_bin/EOSSDK-Win64-Shipping-real.dll" || true
        fi
    else
        cp "$_bld/EOSSDK-Win64-Shipping.dll" "$_launcher_bin/"
    fi
    cp "$_bld/EOSBootstrapperApp.exe" "$_eos_dir/EOSBootstrapperApp.exe"
    cp "$_bld/EOSBootstrapperApp.exe" "$_eos_dir/EOSBootstrapper.exe"
    cp "$_bld/EOSBootstrapperApp.exe" "$_portal_eos/EOSBootstrapperApp.exe"
    cp "$_bld/EOSBootstrapperApp.exe" "$_portal_eos/EOSBootstrapper.exe"
    rm -rf "$_bld"

    local _or="$WINEPREFIX/pfx/drive_c/windows/temp/wg-eos-compat.reg"
    printf 'Windows Registry Editor Version 5.00\n\n''[HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\n''"EOSSDK-Win64-Shipping"="native"\n' >"$_or"
    STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
        STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
        "$PROTON_DIR/proton" run regedit /s "C:\\windows\\temp\\wg-eos-compat.reg" >/dev/null 2>&1 || true

    if [ "$_use_proxy" -eq 1 ]; then
        print_success "EOS proxy DLL installed (real SDK + dialogue suppression)"
    else
        print_success "EOS stub DLL installed (dialogue suppressed; real SDK unavailable)"
    fi
}

# Reusable helper: write EOS version registry keys so Epic's 32-bit and 64-bit checks both pass.
_set_eos_registry() {
    local _ver="1.19.1.2"
    local _eos_reg="$WINEPREFIX/pfx/drive_c/windows/temp/wg-eos-install.reg"
    mkdir -p "$(dirname "$_eos_reg")"
    printf 'Windows Registry Editor Version 5.00\n\n''[HKEY_LOCAL_MACHINE\\SOFTWARE\\Epic Games\\EpicOnlineServices]\n''"ModSdkMetadataDir"="C:\\\\Program Files (x86)\\\\Epic Games\\\\Epic Online Services"\n''"Version"="'"$_ver"'"\n\n''[HKEY_LOCAL_MACHINE\\SOFTWARE\\WOW6432Node\\Epic Games\\EpicOnlineServices]\n''"ModSdkMetadataDir"="C:\\\\Program Files (x86)\\\\Epic Games\\\\Epic Online Services"\n''"Version"="'"$_ver"'"\n\n''[HKEY_LOCAL_MACHINE\\SYSTEM\\ControlSet001\\Services\\EpicOnlineServices]\n''"Type"=dword:00000010\n''"Start"=dword:00000003\n''"ErrorControl"=dword:00000001\n''"DisplayName"="Epic Online Services"\n''"ImagePath"="C:\\\\Program Files (x86)\\\\Epic Games\\\\Epic Online Services\\\\EOSBootstrapperApp.exe"\n' >"$_eos_reg"
    STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
        STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
        "$PROTON_DIR/proton" run regedit /s "C:\\windows\\temp\\wg-eos-install.reg" >/dev/null 2>&1 || true
}

# Install EOS runtime into the Wine prefix.
# Order: (1) run EpicOnlineServicesInstaller.exe if present, (2) DLL-only registry update if DLL present,
# (3) download SDK and extract. A stamp file prevents repeated runs; --force bypasses it.
install_eos_runtime() {
    local _force="${1:-}"
    local _stamp="$WINEPREFIX/pfx/.wg-eos-installed"
    local _eos_dir="$WINEPREFIX/pfx/drive_c/Program Files (x86)/Epic Games/Epic Online Services"
    local _eos_installer="$_eos_dir/EpicOnlineServicesInstaller.exe"
    local _eos_dll="$_eos_dir/EOSSDK-Win64-Shipping.dll"

    if [ "$_force" != "--force" ] && [ -f "$_stamp" ]; then
        print_info "EOS runtime already installed (use --force to reinstall)."
        # Still rebuild the compat layer in case it was deleted or prefix was recreated
        _build_eos_compat_layer || true
        return 0
    fi

    check_proton || return 1

    # The full EOS installer is the authoritative installation path — prefer it over the SDK extraction.
    if [ -f "$_eos_installer" ]; then
        print_info "Installing EOS runtime via EpicOnlineServicesInstaller.exe (~304 MB, takes up to 5 min)..."
        timeout 300 \
            STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
            STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
            PROTON_LOG=0 \
            "$PROTON_DIR/proton" run \
            "C:\\Program Files (x86)\\Epic Games\\Epic Online Services\\EpicOnlineServicesInstaller.exe" \
            /install /silent >/dev/null 2>&1 || true
        _set_eos_registry
        _build_eos_compat_layer || true
        touch "$_stamp"
        print_success "EOS runtime installed"
        return 0
    fi

    # DLL present but no installer — registry update is enough to satisfy the version check.
    if [ "$_force" != "--force" ] && [ -f "$_eos_dll" ]; then
        print_info "EOS DLL present; updating registry version keys."
        _set_eos_registry
        _build_eos_compat_layer || true
        touch "$_stamp"
        return 0
    fi

    # Nothing present — download the SDK to get both DLLs and the bootstrapper tools.
    command -v unzip &>/dev/null || {
        print_warning "unzip not found — run: sudo apt-get install unzip"
        return 1
    }
    local _eos_url="https://onlineservices.epicgames.com/api/cosmos/sdk/download?archive_id=870&archive_type=sdk"
    local _eos_cache="$CACHE_DIR/eos-sdk-870.zip"
    if [ ! -f "$_eos_cache" ]; then
        print_info "Downloading EOS SDK (~560 MB, cached after first run)..."
        if ! wget -q --show-progress -L -O "$_eos_cache.part" "$_eos_url" 2>&1; then
            rm -f "$_eos_cache.part"
            print_warning "EOS SDK download failed"
            return 1
        fi
        mv "$_eos_cache.part" "$_eos_cache"
    else
        print_info "Using cached EOS SDK: $(basename "$_eos_cache")"
    fi

    print_info "Extracting EOS runtime files..."
    mkdir -p "$_eos_dir" "$_eos_dir/x86"
    unzip -j -o "$_eos_cache" "*/Bin/EOSSDK-Win64-Shipping.dll" -d "$_eos_dir" >/dev/null 2>&1 || true
    unzip -j -o "$_eos_cache" "*/Bin/EOSSDK-Win32-Shipping.dll" -d "$_eos_dir" >/dev/null 2>&1 || true
    unzip -j -o "$_eos_cache" "*/Bin/x86/EOSSDK-Win32-Shipping.dll" -d "$_eos_dir/x86" >/dev/null 2>&1 || true
    unzip -j -o "$_eos_cache" "*/Tools/*.exe" -d "$_eos_dir" >/dev/null 2>&1 || true

    [ -f "$_eos_dll" ] || {
        print_warning "EOSSDK-Win64-Shipping.dll not found in archive"; return 1
    }

    # After extraction the full installer may now be present — run it if so.
    if [ -f "$_eos_installer" ]; then
        print_info "Running EpicOnlineServicesInstaller.exe extracted from SDK..."
        timeout 300 \
            STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
            STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
            PROTON_LOG=0 \
            "$PROTON_DIR/proton" run \
            "C:\\Program Files (x86)\\Epic Games\\Epic Online Services\\EpicOnlineServicesInstaller.exe" \
            /install /silent >/dev/null 2>&1 || true
    fi

    _set_eos_registry
    _build_eos_compat_layer || true
    touch "$_stamp"
    print_success "EOS runtime installed (SDK v1.19.1.2)"
}

# Post-install Wine registry fixes for apps that need service or install-key setup.
# _reg_only=1 (third arg): registry-only mode — skip post-install installers (used by quick_setup).
# _flags (fourth arg): forwarded to sub-installers, e.g. --force for install_eos_runtime.
_post_install_registry() {
    local app_key="$1" installer_path="${2:-}" _reg_only="${3:-0}" _flags="${4:-}"
    local _reg="$WINEPREFIX/pfx/drive_c/windows/temp/wg-post-install.reg"
    mkdir -p "$(dirname "$_reg")"
    case "$app_key" in
        epic-games)
            # DEMAND_START stops EpicGamesUpdater; DLL overrides prevent the overlay host from crashing under Wine.
            printf 'Windows Registry Editor Version 5.00\n\n''[HKEY_LOCAL_MACHINE\\SYSTEM\\ControlSet001\\Services\\EpicGamesUpdater]\n''"Start"=dword:00000003\n''"FailureActions"=hex:00,00,00,00,00,00,00,00,00,00,00,00,00,00,00,00\n\n''[HKEY_CURRENT_USER\\Software\\Epic Games\\EOS]\n''"IsDisableAutoUpdate"=dword:00000001\n\n''[HKEY_CURRENT_USER\\Software\\Epic Games\\EGL]\n''"DisableEOSOverlay"=dword:00000001\n\n''[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicGamesLauncher.exe\\Environment]\n''"EOS_NO_AUTOUPDATE"="1"\n''"DISABLE_EOS_OVERLAY"="1"\n\n''[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicGamesLauncher.exe\\DllOverrides]\n''"EOSOverlayRenderer-Win64-Shipping"="disabled"\n''"eosovh-win64-shipping"="disabled"\n\n''[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicOnlineServicesHost.exe\\Environment]\n''"EOS_NO_AUTOUPDATE"="1"\n\n''[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicOnlineServicesHost.exe\\DllOverrides]\n''"eosovh-win64-shipping"="disabled"\n' \
                >"$_reg"
            STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
                STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
                "$PROTON_DIR/proton" run regedit /s "C:\\windows\\temp\\wg-post-install.reg" >/dev/null 2>&1 || true
            # Install EOS runtime; pass any force flag through so --reinstall --force re-runs the EOS installer.
            if [ "$_reg_only" != "1" ]; then
                install_eos_runtime "$_flags"
            fi
            ;;
        ea-desktop)
            local _v
            _v=$(basename "${installer_path}" | grep -oP '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | head -1)
            _v="${_v:-13.759.0.0}"
            printf 'Windows Registry Editor Version 5.00\n\n''[HKEY_LOCAL_MACHINE\\SOFTWARE\\Electronic Arts\\EA Desktop]\n''"InstallDir"="C:\\\\Program Files\\\\Electronic Arts\\\\EA Desktop\\\\EA Desktop\\\\"\n''"Version"="'"$_v"'"\n\n''[HKEY_LOCAL_MACHINE\\SOFTWARE\\Electronic Arts\\EA Desktop\\Install]\n''"InstallDir"="C:\\\\Program Files\\\\Electronic Arts\\\\EA Desktop\\\\EA Desktop\\\\"\n\n''[HKEY_LOCAL_MACHINE\\SYSTEM\\ControlSet001\\Services\\EABackgroundService]\n''"Type"=dword:00000010\n''"Start"=dword:00000003\n''"ErrorControl"=dword:00000001\n''"ImagePath"="\\"C:\\\\Program Files\\\\Electronic Arts\\\\EA Desktop\\\\EA Desktop\\\\EABackgroundService.exe\\" -start"\n''"DisplayName"="EABackgroundService"\n''"ObjectName"="LocalSystem"\n''"FailureActions"=hex:00,00,00,00,00,00,00,00,00,00,00,00,00,00,00,00\n' \
                >"$_reg"
            "$PROTON_DIR/proton" run regedit /s "C:\\windows\\temp\\wg-post-install.reg" >/dev/null 2>&1 || true
            ;;
    esac
}

# Install a registered launcher via Proton.
# Usage: install_app "app-key" [custom_installer_path]
install_app() {
    local app_key="$1"
    local custom_installer="$2"
    local _install_flags="${3:-}" # forwarded to _post_install_registry (e.g. --force)

    parse_app_config "$app_key" || return 1
    check_proton || return 1

    local installer_path
    if [ -n "$custom_installer" ] && [ -f "$custom_installer" ]; then
        installer_path="$custom_installer"
        print_info "Using custom installer: $installer_path"
    else
        installer_path=$(download_installer "$app_key") || return 1
    fi

    print_info "Installing $APP_NAME via Proton..."

    local install_log="$WINE_DIR/${app_key}-install.log"

    export STEAM_COMPAT_DATA_PATH="$WINEPREFIX"
    export STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root"
    # PROTON_LOG=1 routes Wine subprocess stderr to a file (not a pipe), preventing installers that check GetFileType(STD_ERROR_HANDLE) from aborting on pipe detection.
    export PROTON_LOG=1
    export PROTON_LOG_DIR="$WINE_DIR"
    mkdir -p "$WINE_DIR/steam-root"
    mkdir -p "$WINEPREFIX"
    _prepare_z_drive
    _prepare_drive_mappings
    _map_external_drives

    # Pre-create dirs that installers expect to already exist (prevents DirectoryNotFoundException).
    if [ -d "$WINEPREFIX/pfx/drive_c" ]; then
        mkdir -p \
            "$WINEPREFIX/pfx/drive_c/ProgramData/EA Desktop" \
            "$WINEPREFIX/pfx/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/EA" \
            "$WINEPREFIX/pfx/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs/Epic Games" \
            "$WINEPREFIX/pfx/drive_c/Program Files/Epic Games/Launcher/Portal/Extras/EOS" \
            2>/dev/null || true
    fi

    if [ ! -d "$WINEPREFIX/pfx" ]; then
        print_warning "First run: building the Wine prefix — this takes a minute or two with no output."
    fi
    print_info "An installer window may open — complete it there; this step waits until it closes."

    local -a run_cmd
    local -a _extra
    read -ra _extra <<<"${APP_INSTALL_ARGS[$app_key]:-}"
    case "${installer_path,,}" in
        *.msi)
            # Stash Epic user data before MSI to preserve login tokens and LauncherInstalled.dat.
            local _msi_mode="/i"
            if [ "$app_key" = "epic-games" ] && [ -d "$WINEPREFIX/pfx/drive_c" ]; then
                local _epic_stash="$WINE_DIR/.epic-stash-$$"
                mkdir -p "$_epic_stash"
                local _pc="$WINEPREFIX/pfx/drive_c"
                for _d in "users/steamuser/AppData/Local/EpicGamesLauncher" "users/steamuser/AppData/Local/EpicGamesPlatform" "ProgramData/Epic/EpicGamesLauncher" "ProgramData/Epic/UnrealEngineLauncher" "ProgramData/Epic/EpicOnlineServices"; do
                    [ -d "$_pc/$_d" ] && {
                        mkdir -p "$_epic_stash/$(dirname "$_d")"
                        mv "$_pc/$_d" "$_epic_stash/$_d"
                    }
                done
                # /fa (repair) reinstalls all files but preserves registry and user data in place.
                find_app_exe "$app_key" >/dev/null 2>&1 && _msi_mode="/fa"
            fi
            run_cmd=(msiexec "$_msi_mode" "$installer_path" /passive REBOOT=ReallySuppress
                /log "C:\\windows\\temp\\${app_key}-msi.log" "${_extra[@]}")
            ;;
        *)
            run_cmd=("$installer_path" "${_extra[@]}")
            ;;
    esac

    # timeout prevents indefinite stall if a GUI installer fails to close.
    timeout 600 "$PROTON_DIR/proton" run "${run_cmd[@]}" 2>&1 \
        | awk '/MonoBtlsPkcs12\.Import|Missing private key/ { c++; next }
               /^info:  |^warn:  |^GnuTLS error:|^ProtonFixes\[/ { dxvk++; next }
               { print }
               END {
                   if (c+0>0)    printf "[WARN] %d Mono TLS cert exceptions suppressed\n", c
                   if (dxvk+0>0) printf "[note] %d DXVK/Proton diagnostic lines suppressed\n", dxvk
               }' \
        | tee "$install_log" || true

    _prepare_z_drive
    _prepare_drive_mappings
    _map_external_drives

    if find_app_exe "$app_key" >/dev/null 2>&1; then
        print_success "$APP_NAME installed successfully"
        _post_install_registry "$app_key" "$installer_path" "0" "$_install_flags"
        _ensure_cacerts
        # Restore stashed user data (Epic login tokens, game library manifest).
        if [ -n "${_epic_stash:-}" ] && [ -d "${_epic_stash:-}" ]; then
            cp -rT "$_epic_stash" "$WINEPREFIX/pfx/drive_c" 2>/dev/null && rm -rf "$_epic_stash" || true
        fi
        create_shortcut "$app_key" && print_success "Desktop shortcut created" || true
        print_info "Install log: $install_log"
        local _msi_log_ok="$WINEPREFIX/pfx/drive_c/windows/temp/${app_key}-msi.log"
        [ -f "$_msi_log_ok" ] && print_info "MSI log    : $_msi_log_ok"
        return 0
    else
        print_error "$APP_NAME did not install ($APP_EXE not found)"
        # Show the most recent Wine log; then point at all log files for deeper investigation.
        local _wlog
        _wlog=$(ls -1t "$WINE_DIR"/steam-*.log 2>/dev/null | head -1)
        if [ -n "$_wlog" ] && [ -f "$_wlog" ]; then
            print_info "Last 25 lines from $(basename "$_wlog"):"
            tail -25 "$_wlog"
        fi
        print_info "Proton wrapper log : $install_log"
        [ -n "$_wlog" ] && print_info "Wine subprocess log: $_wlog"
        local _msi_log="$WINEPREFIX/pfx/drive_c/windows/temp/${app_key}-msi.log"
        [ -f "$_msi_log" ] && print_info "MSI install log    : $_msi_log"
        return 1
    fi
}

# Remove a launcher from the Wine prefix.
# Usage: uninstall_app "app-key"
uninstall_app() {
    local app_key="$1"

    parse_app_config "$app_key" || return 1

    print_info "Uninstalling $APP_NAME..."

    local pfx_dir="$WINEPREFIX/pfx"
    local removed_count=0
    local exe_path=""
    exe_path=$(find_app_exe "$app_key" 2>/dev/null || true)

    IFS='|' read -r -a paths <<<"${APP_REGISTRY[$app_key]}"

    # Fields 0-2 are name|exe|url — uninstall paths start at index 3
    for ((i = 3; i < ${#paths[@]}; i++)); do
        local uninstall_path="${paths[$i]}"
        local full_path="$pfx_dir/drive_c/$uninstall_path"

        if [ -e "$full_path" ]; then
            print_info "Removing: $uninstall_path"
            rm -rf "$full_path"
            ((removed_count += 1))
        fi
    done

    # Resolve the executable before removing registry paths. This also catches
    # launchers installed somewhere outside the registry's primary location.
    if [ -n "$exe_path" ] && [ -f "$exe_path" ]; then
        local exe_dir
        exe_dir=$(dirname "$exe_path")
        if [ "$exe_dir" != "$pfx_dir/drive_c" ] && [[ "$exe_dir" == "$pfx_dir/drive_c/"* ]] \
            && [ -d "$exe_dir" ]; then
            print_info "Removing detected executable directory: ${exe_dir#"$pfx_dir/drive_c"/}"
            rm -rf "$exe_dir"
            ((removed_count += 1))
        fi
    fi

    if [ "$removed_count" -gt 0 ]; then
        print_success "$APP_NAME uninstalled ($removed_count paths removed)"
        remove_shortcut "$app_key" || true
    else
        print_warning "$APP_NAME not found in prefix (already uninstalled?)"
    fi

    return 0
}

# Reinstall one launcher without recreating the whole prefix. Launcher login
# and profile data are stashed first and restored even if reinstallation fails.
# Usage: reset_app "app-key"
reset_app() {
    local app_key="$1"

    parse_app_config "$app_key" || return 1

    print_info "Resetting $APP_NAME..."

    if declare -F kill_wine >/dev/null 2>&1; then
        kill_wine >/dev/null 2>&1 || true
    fi

    local stashed=0
    if declare -F _stash_launcher_data >/dev/null 2>&1; then
        local reset_stash="$WINE_DIR/.launcher-reset-$$"
        _stash_launcher_data "$reset_stash" && stashed=1 || true
    fi

    local reset_failed=0

    uninstall_app "$app_key" || reset_failed=1

    if declare -F _install_with_fallback >/dev/null 2>&1; then
        _install_with_fallback "$app_key" || reset_failed=1
    else
        install_app "$app_key" || reset_failed=1
    fi

    if [ "$stashed" -eq 1 ] && declare -F _unstash_launcher_data >/dev/null 2>&1; then
        _unstash_launcher_data "$reset_stash" || reset_failed=1
    fi

    if [ "$reset_failed" -eq 0 ]; then
        if [ "$stashed" -eq 1 ]; then
            print_success "$APP_NAME reset complete — launcher login and profile data restored"
        else
            print_success "$APP_NAME reset complete"
        fi
        return 0
    fi

    print_error "$APP_NAME reset did not complete"
    return 1
}

# Install every launcher registered in APP_REGISTRY.
install_all_launchers() {
    print_info "Installing all registered launchers..."
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    check_proton || return 1

    local succeeded=0 failed=0 failed_apps=""

    for app_key in "${!APP_REGISTRY[@]}"; do
        print_info "Installing $app_key..."
        if install_app "$app_key"; then
            ((succeeded++))
        else
            ((failed++))
            failed_apps="$failed_apps\n  - $app_key"
        fi
    done

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    print_info "Installation Summary:"
    echo "  Successful: $succeeded"
    echo "  Failed:     $failed"
    [ "$failed" -gt 0 ] && echo -e "  Failed apps:$failed_apps"
}
