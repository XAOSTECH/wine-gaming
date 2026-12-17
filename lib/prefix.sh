#!/bin/bash
# lib/prefix.sh — Wine prefix lifecycle and Proton management
# Sourced by setup; do not execute directly.
# Depends on: lib/config.sh, lib/utils.sh, lib/registry.sh, lib/installer.sh, lib/apps.sh

# Curated winetricks verb list, split into "fast" (seconds each) and "heavy"
# (minutes each, downloads MS installers). Streams output verbatim so the user sees winetricks progress instead of a silent hang during dotnet/physx.
_install_winetricks_verbs() {
    local fast_verbs=(
        vcrun2022 vcrun2019 vcrun2015 vcrun2012
        d3dcompiler_47 d3dcompiler_43 d3dx9 d3dx10_43 d3dx11_43
        corefonts gdiplus
        directmusic faudio xact directplay directshow
        msctf
        gamemode
    )
    local heavy_verbs=(dotnet48 dotnet472 physx)

    # Winetricks must target Proton's pfx/ prefix — not the bare STEAM_COMPAT_DATA_PATH.
    local _wt_prefix="$WINEPREFIX/pfx"
    if [ ! -d "$_wt_prefix/drive_c/windows/system32" ]; then
        if [ ! -x "$PROTON_DIR/proton" ]; then
            print_warning "Skipping winetricks: GE-Proton not installed."
            print_info "Install it first: wig install-proton latest"
        else
            print_warning "Skipping winetricks: Proton prefix not yet built."
            print_info "Install a launcher to build it (wig install <app>), then re-run: wig init"
        fi
        return 0
    fi

    local _wine_bin="wine"
    for _c in "$PROTON_DIR/files/bin/wine64" "$PROTON_DIR/files/bin/wine"; do
        [ -x "$_c" ] && {
            _wine_bin="$_c"; break
        }
    done

    # Subshell isolates Proton wine env from the rest of the script.
    (
        export WINE="$_wine_bin"
        export WINESERVER="$(dirname "$_wine_bin")/wineserver"
        export PATH="$(dirname "$_wine_bin"):$PATH"
        export WINEPREFIX="$_wt_prefix"
        [ -d "$PROTON_DIR/files/lib64" ] \
            && export LD_LIBRARY_PATH="$PROTON_DIR/files/lib:$PROTON_DIR/files/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

        print_info "Installing fast winetricks verbs (${#fast_verbs[@]} packages)..."
        # Pre-fetch installed verbs once; avoids reinstalling on quick/init runs.
        local _installed_verbs
        _installed_verbs=$(WINETRICKS_LATEST_VERSION_CHECK=disabled winetricks list-installed 2>/dev/null || true)

        local v _ok
        for v in "${fast_verbs[@]}"; do
            printf "  → %s ... " "$v"
            if echo "$_installed_verbs" | grep -qx "$v" 2>/dev/null; then
                echo "already installed"
                continue
            fi
            _ok=0
            for _try in 1 2; do
                WINETRICKS_LATEST_VERSION_CHECK=disabled \
                    timeout 90 winetricks -q --force "$v" >/dev/null 2>&1
                _vrc=$?
                [ "$_vrc" -eq 0 ] && {
                    _ok=1; break
                }
                [ "$_vrc" -eq 124 ] && break # timed out — skip retry
                [ "$_try" -eq 1 ] && sleep 4
            done
            [ "$_ok" -eq 1 ] && echo "ok" || echo "FAILED (continuing)"
        done

        echo ""
        local _need_heavy=()
        for v in "${heavy_verbs[@]}"; do
            if echo "$_installed_verbs" | grep -qx "$v" 2>/dev/null; then
                printf "  → %s ... already installed\n" "$v"
            elif [ -f "$WINEPREFIX/.wg-heavy-$v" ]; then
                # Stamp written after first attempt; prevents retry on verbs that Wine can't install.
                printf "  → %s ... previously attempted, skipping\n" "$v"
            else
                _need_heavy+=("$v")
            fi
        done

        if [ ${#_need_heavy[@]} -eq 0 ]; then
            print_info "Heavy verbs (${heavy_verbs[*]}) already installed or attempted."
        else
            print_warning "Installing heavy verbs (${_need_heavy[*]}) — each may take several minutes"
            print_info "Output is streamed below; press Ctrl-C to skip a verb."
            for v in "${_need_heavy[@]}"; do
                echo ""
                print_info "winetricks → $v"
                WINETRICKS_LATEST_VERSION_CHECK=disabled \
                    winetricks -q --force "$v" 2>&1 \
                    | awk '
                    /^[0-9a-f]+:fixme:/ { fixme++; next }
                    /^[0-9a-f]+:err:ole:|^[0-9a-f]+:err:tabtip:|^[0-9a-f]+:err:imagehlp:|^[0-9a-f]+:err:rpc:|^[0-9a-f]+:err:kerberos:|^[0-9a-f]+:err:ntlm:/ { errc++; next }
                    /^Preparing: / { prep++; next }
                    /^wineserver: using|^reg: The operation|^Executing touch|^Using native override/ { next }
                    /^warning:|winetricks latest|^Executing cd|^-{10,}$|^WINEPREFIX INFO:|Drive C:|^[dl-][-rwx]{9} |^Registry info:|^\/#arch=|^$/ { next }
                    /^win[0-9]|^winxp|^win20/ { next }
                    { print }
                    END {
                        if (fixme+0 > 0) printf "[note] %d Wine fixme stubs (harmless)\n", fixme
                        if (errc+0  > 0) printf "[note] %d Wine err stubs (harmless)\n",   errc
                        if (prep+0  > 0) printf "[note] %d files extracted\n",              prep
                    }' \
                    || true
                # Stamp after attempt (success or failure) to prevent re-running on the next wig quick.
                # dotnet verbs fail with FDICopy/cabinet errors on Wine and will never succeed; retrying wastes minutes.
                touch "$WINEPREFIX/.wg-heavy-$v" 2>/dev/null || true
            done
        fi
        # dotnet verbs temporarily set winxp/win7 — restore win10 before exit.
        WINETRICKS_LATEST_VERSION_CHECK=disabled winetricks -q win10 >/dev/null 2>&1 || true
    )
    # CA certs handled outside the winetricks subshell so Proton certutil is available.
    _ensure_cacerts
}

# Import host CA bundle into Wine certificate store. Uses Proton certutil (no download);
# falls back to winetricks cacerts (requires internet) if certutil is unavailable.
_ensure_cacerts() {
    local _stamp="$WINEPREFIX/pfx/.wg-cacerts"
    [ -f "$_stamp" ] && return 0
    [ ! -d "$WINEPREFIX/pfx/drive_c/windows/system32" ] && return 0
    print_info "Installing CA certificates (enables HTTPS in launchers)..."

    local _bundle="" _b
    for _b in /etc/ssl/certs/ca-certificates.crt \
        /etc/pki/tls/certs/ca-bundle.crt \
        /etc/ssl/ca-bundle.pem; do
        [ -f "$_b" ] && {
            _bundle="$_b"; break
        }
    done

    if [ -n "$_bundle" ] && [ -x "$PROTON_DIR/proton" ]; then
        local _tmp="$WINEPREFIX/pfx/drive_c/windows/temp/wg-ca-bundle.crt"
        mkdir -p "$(dirname "$_tmp")"
        if cp -f "$_bundle" "$_tmp" 2>/dev/null; then
            STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
                STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
                PROTON_LOG=0 \
                "$PROTON_DIR/proton" run certutil \
                -addstore Root 'C:\windows\temp\wg-ca-bundle.crt' >/dev/null 2>&1
            local _rc=$?
            rm -f "$_tmp" 2>/dev/null
            [ "$_rc" -eq 0 ] && {
                touch "$_stamp"; return 0
            }
        fi
    fi

    # Fallback: winetricks downloads Mozilla bundle (requires internet)
    command -v winetricks &>/dev/null || {
        print_warning "cacerts skipped — no certutil path and no winetricks; HTTPS may fail"
        return 0
    }
    local _wine_bin="wine" _wt_prefix="$WINEPREFIX/pfx" _c
    for _c in "$PROTON_DIR/files/bin/wine64" "$PROTON_DIR/files/bin/wine"; do
        [ -x "$_c" ] && {
            _wine_bin="$_c"; break
        }
    done
    (
        export WINE="$_wine_bin"
        export WINESERVER="$(dirname "$_wine_bin")/wineserver"
        export WINEPREFIX="$_wt_prefix"
        [ -d "$PROTON_DIR/files/lib64" ] \
            && export LD_LIBRARY_PATH="$PROTON_DIR/files/lib:$PROTON_DIR/files/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        WINETRICKS_LATEST_VERSION_CHECK=disabled winetricks -q --force cacerts >/dev/null 2>&1
    ) && touch "$_stamp" \
        || print_warning "cacerts failed — HTTPS downloads may fail; run: wig init"
}
# Print the managed prefix paths and env-var exports for manual use.
prefix_info() {
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "wine-gaming — Managed Runtime"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    echo "WINE_DIR:                 $WINE_DIR"
    echo "STEAM_COMPAT_DATA_PATH:   $WINEPREFIX"
    echo "Managed Wine prefix:      $WINEPREFIX/pfx"
    echo "Proton binary:            $PROTON_DIR/proton"
    echo "Generated launchers:      $BIN_DIR"
    echo ""
    echo "To reuse this prefix for manual Wine commands:"
    echo "  export WINE_DIR=\"$WINE_DIR\""
    echo "  export STEAM_COMPAT_DATA_PATH=\"$WINEPREFIX\""
    echo "  export WINEPREFIX=\"$WINEPREFIX/pfx\""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# Diagnose DXVK, VKD3D-Proton, Vulkan and NVIDIA/AMD GPU support without changing profiles or prefix state.
diagnose_graphics() {
    local app_key="${1:-}"

    print_info "Graphics runtime diagnostics:"

    if [ -d "/sys/class/drm" ]; then
        for vendor_file in /sys/class/drm/card*/device/vendor; do
            [ -f "$vendor_file" ] || continue
            local vendor
            vendor=$(tr -d ' \n' <"$vendor_file")
            case "$vendor" in
                0x10de) echo "  GPU vendor: NVIDIA" ;;
                0x1002) echo "  GPU vendor: AMD" ;;
                0x8086) echo "  GPU vendor: Intel" ;;
                *) echo "  GPU vendor: $vendor" ;;
            esac
        done
    fi

    if [ -d /dev/dri ] && compgen -G "/dev/dri/renderD*" >/dev/null; then
        echo "  DRI render nodes: $(printf '%s ' /dev/dri/renderD*)"
        echo ""
    else
        print_warning "No DRI render node found"
    fi

    if command -v vulkaninfo >/dev/null 2>&1; then
        echo "  Vulkan: vulkaninfo available"
        vulkaninfo --summary 2>/dev/null \
            | grep -E '^(deviceName|apiVersion|driverInfo|driverName)' \
            | sed 's/^/    /' || true
    else
        print_warning "vulkaninfo unavailable; run: sudo apt-get install vulkan-tools"
    fi

    local _dxvk=0 _vkd3d=0
    local _dll
    for _dll in \
        "$PROTON_DIR/files/lib64/wine/dxvk/d3d11.dll" \
        "$PROTON_DIR/files/lib/wine/dxvk/d3d11.dll"; do
        [ -f "$_dll" ] && _dxvk=1
    done
    for _dll in \
        "$PROTON_DIR/files/lib64/wine/vkd3d-proton/d3d12.dll" \
        "$PROTON_DIR/files/lib/wine/vkd3d-proton/d3d12.dll"; do
        [ -f "$_dll" ] && _vkd3d=1
    done

    [ "$_dxvk" -eq 1 ] \
        && echo "  DXVK runtime: available" \
        || print_warning "DXVK runtime not found in installed GE-Proton"
    [ "$_vkd3d" -eq 1 ] \
        && echo "  VKD3D-Proton DirectX 12 runtime: available" \
        || print_warning "VKD3D-Proton runtime not found in installed GE-Proton"

    if [ -e /dev/ntsync ] || [ -d /sys/module/ntsync ]; then
        echo "  NTSync: available"
    else
        echo "  NTSync: unavailable"
    fi

    if [ -n "$app_key" ] && declare -F show_profile >/dev/null 2>&1; then
        echo ""
        show_profile "$app_key"
    fi
}

# Wipe the Wine prefix entirely.
purge() {
    print_warning "Purging Wine prefix at $WINEPREFIX..."
    if [ -d "$WINEPREFIX" ]; then
        rm -rf "$WINEPREFIX"
        print_success "Wine prefix purged"
    else
        print_info "Wine prefix not found (already clean)"
    fi
    if [ -d "$PROTON_DIR" ]; then
        print_warning "Removing GE-Proton installation at $PROTON_DIR..."
        rm -rf "$PROTON_DIR"
        print_success "GE-Proton removed (wig full will download latest)"
    fi
}

# Back up essential DLLs and winetricks packages.
backup() {
    print_info "Backing up essential packages..."

    if [ -d "$WINEPREFIX/drive_c/windows/system32" ]; then
        find "$WINEPREFIX/drive_c/windows/system32" \
            \( -name "d3d*.dll" -o -name "vcruntime*.dll" \
            -o -name "msvcp*.dll" -o -name "ucrtbase*.dll" \) 2>/dev/null \
            | xargs -I {} cp {} "$BACKUP_DIR/" 2>/dev/null || true
    fi

    if [ -d "$CACHE_DIR" ]; then
        for pkg in vcrun2019 d3dcompiler_47 dxvk vkd3d; do
            [ -d "$CACHE_DIR/$pkg" ] && cp -r "$CACHE_DIR/$pkg" "$BACKUP_DIR/" 2>/dev/null || true
        done
    fi

    print_success "Backup complete at $BACKUP_DIR"
}

# Restore DLLs from the backup directory.
restore() {
    print_info "Restoring from backup..."

    if [ ! -d "$BACKUP_DIR" ] || [ -z "$(ls -A "$BACKUP_DIR")" ]; then
        print_warning "No backup found, skipping restore"
        return 1
    fi

    [ -d "$WINEPREFIX/drive_c/windows/system32" ] \
        && cp -r "$BACKUP_DIR"/*.dll "$WINEPREFIX/drive_c/windows/system32/" 2>/dev/null || true

    print_success "Restored from backup"
    return 0
}

# Back up all launcher profile/login data from the Proton prefix.
# Stored as $BACKUP_DIR/launcher-data-YYYYMMDD-HHMMSS.tar.gz.
backup_launcher_data() {
    local prefix_c="$WINEPREFIX/pfx/drive_c"
    if [ ! -d "$prefix_c" ]; then
        print_error "Proton prefix not initialised (no drive_c)"
        return 1
    fi

    local -a data_dirs=(
        "users/steamuser/AppData/Local/GOG.com"
        "users/steamuser/AppData/Roaming/GOG.com"
        "ProgramData/GOG.com"
        "users/steamuser/AppData/Local/EpicGamesLauncher"
        "ProgramData/Epic"
        "users/steamuser/AppData/Local/Electronic Arts"
        "users/steamuser/AppData/Roaming/Electronic Arts"
        "users/steamuser/AppData/Local/Ubisoft"
        "users/steamuser/AppData/Roaming/Ubisoft"
        "users/steamuser/AppData/Local/Amazon Games"
        "users/steamuser/AppData/Roaming/Amazon Games"
        "users/steamuser/AppData/Local/Programs/legacy-games-launcher"
        "users/steamuser/AppData/Roaming/Legacy Games Launcher"
    )

    local -a present=()
    for d in "${data_dirs[@]}"; do
        [ -d "$prefix_c/$d" ] && present+=("$d")
    done

    if [ ${#present[@]} -eq 0 ]; then
        print_warning "No launcher data directories found to back up"
        return 0
    fi

    mkdir -p "$BACKUP_DIR"
    local archive="$BACKUP_DIR/launcher-data-$(date +%Y%m%d-%H%M%S).tar.gz"
    local _est
    _est=$(cd "$prefix_c" && du -sch "${present[@]}" 2>/dev/null | tail -1 | awk '{print $1}')
    print_info "Backing up ${#present[@]} launcher data directories (~${_est:-?}) — this may take a while for large libraries..."
    (cd "$prefix_c" && tar -czf "$archive" "${present[@]}" 2>/dev/null)
    local size
    size=$(du -sh "$archive" 2>/dev/null | cut -f1)
    print_success "Launcher data backed up: $archive ($size)"
    printf '    %s\n' "${present[@]}"
}

# List available launcher data backups.
list_launcher_backups() {
    local -a backups
    mapfile -t backups < <(ls -1t "$BACKUP_DIR"/launcher-data-*.tar.gz 2>/dev/null)
    if [ ${#backups[@]} -eq 0 ]; then
        print_info "No launcher data backups in $BACKUP_DIR"
        return 0
    fi
    echo "│ Launcher data backups (newest first):"
    for b in "${backups[@]}"; do
        local sz
        sz=$(du -sh "$b" 2>/dev/null | cut -f1)
        printf '  %-55s %s\n' "$(basename "$b")" "($sz)"
    done
    echo "│ Restore: wig restore-data [backup-name-fragment]"
}

# Restore launcher data from a backup archive.
# Usage: restore_launcher_data [--auto] [name-fragment]  (default: most recent)
restore_launcher_data() {
    local _auto=0
    [ "${1:-}" = "--auto" ] && {
        _auto=1; shift
    }
    local target_arg="${1:-}"
    local prefix_c="$WINEPREFIX/pfx/drive_c"
    local -a backups
    mapfile -t backups < <(ls -1t "$BACKUP_DIR"/launcher-data-*.tar.gz 2>/dev/null)

    if [ ${#backups[@]} -eq 0 ]; then
        print_error "No launcher data backups found in $BACKUP_DIR"
        return 1
    fi

    local target
    if [ -z "$target_arg" ]; then
        target="${backups[0]}"
        print_info "Using most recent backup: $(basename "$target")"
    else
        for b in "${backups[@]}"; do
            [[ "$b" == *"$target_arg"* ]] && {
                target="$b"; break
            }
        done
        if [ -z "${target:-}" ]; then
            print_error "No backup matching '$target_arg'"
            list_launcher_backups
            return 1
        fi
    fi

    if [ "$_auto" -eq 0 ]; then
        print_warning "Restoring will overwrite current launcher data from: $(basename "$target")"
        print_warning "Press Enter to continue (Ctrl-C to abort)..."
        read -r _
    fi

    mkdir -p "$prefix_c"
    tar -xzf "$target" -C "$prefix_c" || {
        print_error "Restore failed"; return 1
    }
    print_success "Launcher data restored from $(basename "$target")"
}

# Initialise a fresh Wine prefix with all required dependencies.
init() {
    if [ -d "${WINEPREFIX:-}/pfx/drive_c" ]; then
        print_info "Prefix already exists at $WINEPREFIX — re-running dependencies non-destructively"
        print_info "(Use './setup full' to start completely fresh)"
    else
        print_info "Initialising Wine prefix..."
    fi

    # Install system-level apt packages required by wine-gaming tooling.
    # icoutils:    wrestool + icotool — extract and convert .exe icons for desktop shortcuts.
    # gamemode:    gamemoderun wrapper — CPU governor + niceness tuning for games.
    # mangohud:    in-game perf overlay (FPS, frametime, GPU/CPU); also enforces fps_limit.
    print_info "Installing system dependencies (apt)..."
    if command -v apt-get &>/dev/null; then
        sudo apt-get install -y icoutils gamemode mangohud winetricks gcc-mingw-w64 vulkan-tools 2>&1 \
            | grep -v "^Reading\|^Building\|^(Reading\|^Selecting\|^Setting\|^Preparing" || true
    else
        print_warning "apt-get not available — skipping system package install"
    fi

    # Download winetricks directly if apt didn't install it (e.g. sudo auth failure).
    if ! command -v winetricks &>/dev/null; then
        print_info "winetricks not in PATH; downloading to ~/.local/bin (no sudo needed)..."
        mkdir -p "${HOME}/.local/bin"
        if wget -q -O "${HOME}/.local/bin/winetricks" \
            "https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks" \
            && chmod +x "${HOME}/.local/bin/winetricks"; then
            export PATH="${HOME}/.local/bin:${PATH}"
            print_success "winetricks installed to ~/.local/bin/winetricks"
        else
            print_warning "winetricks download failed — verb installation will be skipped"
        fi
    fi

    mkdir -p "${HOME}/.config/winetricks"

    wineboot -u 2>/dev/null

    _install_winetricks_verbs

    # Apply win10 + D3D settings to the Proton prefix (pfx); system wine targets the wrong path.
    print_info "Configuring Wine environment..."
    local _wcfg_wine="wine"
    [ -x "$PROTON_DIR/files/bin/wine64" ] && _wcfg_wine="$PROTON_DIR/files/bin/wine64"
    local _wcfg_pfx="${WINEPREFIX}/pfx"
    [ -d "$_wcfg_pfx" ] || _wcfg_pfx="$WINEPREFIX"
    WINEPREFIX="$_wcfg_pfx" "$_wcfg_wine" winecfg -v win10 >/dev/null 2>&1 || true
    WINEPREFIX="$_wcfg_pfx" "$_wcfg_wine" reg add "HKEY_CURRENT_USER\Software\Wine\Direct3D" /v "VideoMemorySize" /t REG_SZ /d "8192" /f >/dev/null 2>&1 || true
    WINEPREFIX="$_wcfg_pfx" "$_wcfg_wine" reg add "HKEY_CURRENT_USER\Software\Wine\Direct3D" /v "CSMT" /t REG_SZ /d "enabled" /f >/dev/null 2>&1 || true

    print_success "Wine prefix initialised"
    declare -F ensure_default_graphics_profile >/dev/null 2>&1 && ensure_default_graphics_profile
    _prepare_z_drive
    _prepare_drive_mappings
    _map_external_drives

    # Auto-install the wig wrapper and aliases so wine-gaming commands work globally.
    if [ -n "${SETUP_SCRIPT_PATH:-}" ] && [ -f "${SETUP_SCRIPT_PATH:-}" ]; then
        echo ""
        install_aliases
    fi
}

# Helper: install one app with local-installer preference.
_install_with_fallback() {
    local app_key="$1"
    local local_installer
    local_installer=$(find_local_installer "$app_key" 2>/dev/null)

    if [ -n "$local_installer" ] && [ -f "$local_installer" ]; then
        print_info "Found local installer: $(basename "$local_installer")"
        install_app "$app_key" "$local_installer"
    else
        install_app "$app_key"
    fi
}

# Full setup: purge → fresh Proton → pre-build prefix → init (verbs) → install all launchers.
full_setup() {
    print_info "Running full setup..."

    # Stash launcher data before purge removes the prefix.
    local _had_data=0
    local _had_prefix_state=0
    if [ -d "$WINEPREFIX/pfx/drive_c" ]; then
        print_info "Preserving launcher data before purge (instant move — no compression)..."
        _stash_launcher_data && _had_data=1 || true
        _stash_prefix_state && _had_prefix_state=1 || true
    fi

    purge # removes prefix AND existing GE-Proton installation

    # Always install latest GE-Proton after a full purge.
    install_proton latest || {
        print_error "GE-Proton install failed; cannot continue."; return 1
    }

    # Pre-build the Proton prefix ($WINEPREFIX/pfx) with a no-op so that winetricks can install verbs before any real launcher installer runs.
    print_warning "Building Proton prefix (no op command)..."
    mkdir -p "$WINE_DIR/steam-root" "$WINEPREFIX"
    STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
        STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
        PROTON_LOG=0 \
        "$PROTON_DIR/proton" run cmd.exe /c exit >/dev/null 2>&1 || true

    WIG_BULK=1 init "$@" # winetricks verbs run here — prefix now exists
    if [ "$_had_prefix_state" -eq 1 ]; then
        print_info "Restoring Wine drive and Z: state..."
        _unstash_prefix_state || true
    fi
    backup

    print_info "Installing all registered launchers..."
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    local succeeded=0 failed=0 failed_apps=""

    for app_key in "${!APP_REGISTRY[@]}"; do
        parse_app_config "$app_key" || continue
        print_info "Installing $app_key..."
        if _install_with_fallback "$app_key"; then
            ((succeeded++))
        else
            ((failed++))
            failed_apps="$failed_apps\n  - $app_key"
        fi
    done

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    print_info "Full Setup Summary: Successful=$succeeded  Failed=$failed"
    [ "$failed" -gt 0 ] && echo -e "  Failed apps:$failed_apps"

    if [ "$_had_data" -eq 1 ]; then
        print_info "Restoring launcher sessions..."
        _unstash_launcher_data || true
    fi

    print_success "Full setup complete"
}

# Quick setup: re-run dependencies non-destructively, install any missing launchers.
quick_setup() {
    local reset_prefix=0
    local arg
    for arg in "$@"; do
        case "$arg" in
            --pfx)
                reset_prefix=1
                ;;
            *)
                print_warning "Unknown quick setup option: $arg"
                return 1
                ;;
        esac
    done

    if [ "$reset_prefix" -eq 1 ]; then
        print_info "Running quick setup with prefix reset..."
        check_proton || return 1

        if declare -F kill_wine >/dev/null 2>&1; then
            kill_wine >/dev/null 2>&1 || true
        fi

        local _had_data=0
        local _had_prefix_state=0
        if [ -d "$WINEPREFIX/pfx/drive_c" ]; then
            print_info "Preserving launcher data..."
            _stash_launcher_data && _had_data=1 || true
            _stash_prefix_state && _had_prefix_state=1 || true
        fi

        rm -rf "$WINEPREFIX"
        mkdir -p "$WINEPREFIX"
        print_success "Wine prefix removed"

        print_warning "Building a fresh Proton prefix..."
        mkdir -p "$WINE_DIR/steam-root"
        STEAM_COMPAT_DATA_PATH="$WINEPREFIX" \
            STEAM_COMPAT_CLIENT_INSTALL_PATH="$WINE_DIR/steam-root" \
            PROTON_LOG=0 \
            "$PROTON_DIR/proton" run cmd.exe /c exit >/dev/null 2>&1 || true

        WIG_BULK=1 init

        if [ "$_had_prefix_state" -eq 1 ]; then
            print_info "Restoring Wine drive and Z: state..."
            _unstash_prefix_state || true
        fi

        local _succeeded=0 _failed=0 _failed_apps=""
        print_info "Reinstalling registered launchers..."
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        local app_key
        for app_key in "${!APP_REGISTRY[@]}"; do
            parse_app_config "$app_key" || continue
            print_info "Installing $app_key..."
            if _install_with_fallback "$app_key"; then
                _succeeded=$((_succeeded + 1))
            else
                _failed=$((_failed + 1))
                _failed_apps="$_failed_apps\n  - $app_key"
            fi
        done
        echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
        print_info "Quick Prefix Reset Summary: Successful=$_succeeded  Failed=$_failed"
        [ "$_failed" -gt 0 ] && echo -e "  Failed apps:$_failed_apps"

        if [ "$_had_data" -eq 1 ]; then
            print_info "Restoring launcher sessions..."
            _unstash_launcher_data || true
        fi

        ensure_default_graphics_profile
        print_success "Quick prefix reset complete"
        [ "$_failed" -eq 0 ]
        return
    fi

    print_info "Running quick setup..."
    ensure_default_graphics_profile

    if [ ! -d "$WINEPREFIX" ]; then
        print_warning "Wine prefix not found, running full setup instead"
        full_setup
        return 0
    fi

    print_info "Reinstalling Wine dependencies via winetricks (non-destructive)..."
    _install_winetricks_verbs

    print_info "Configuring Wine environment..."
    wine winecfg /v win10 >/dev/null 2>&1 || true
    wine reg add "HKEY_CURRENT_USER\Software\Wine\Direct3D" /v "VideoMemorySize" /t REG_SZ /d "8192" /f >/dev/null 2>&1 || true
    wine reg add "HKEY_CURRENT_USER\Software\Wine\Direct3D" /v "CSMT" /t REG_SZ /d "enabled" /f >/dev/null 2>&1 || true

    print_info "Installing any missing launchers..."
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    local succeeded=0 failed=0 skipped=0 failed_apps=""

    for app_key in "${!APP_REGISTRY[@]}"; do
        parse_app_config "$app_key" || continue
        if find_app_exe "$app_key" >/dev/null 2>&1; then
            print_info "$APP_NAME already installed, skipping..."
            # Re-apply registry fixes so recent patches (e.g. EOS suppression) take effect without needing a full reinstall. Runs silently — purely idempotent reg writes.
            _post_install_registry "$app_key" "" "1" >/dev/null 2>&1 || true
            ((skipped++))
            continue
        fi
        print_info "Installing: $app_key..."
        if _install_with_fallback "$app_key"; then
            ((succeeded++))
        else
            ((failed++))
            failed_apps="$failed_apps\n  - $app_key"
        fi
    done

    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    print_info "Quick Setup Summary: Installed=$succeeded  Skipped=$skipped  Failed=$failed"
    [ "$failed" -gt 0 ] && echo -e "  Failed apps:$failed_apps"
    print_success "Quick setup complete"

    # Refresh wig aliases (also updates location if the folder was moved).
    if [ -n "${SETUP_SCRIPT_PATH:-}" ] && [ -f "${SETUP_SCRIPT_PATH:-}" ]; then
        echo ""
        install_aliases
    fi
}

# Move launcher AppData/ProgramData dirs outside the prefix so purge can wipe freely. Lives at $WINE_DIR/.launcher-stash (same FS as prefix → mv is instant).
_stash_launcher_data() {
    local _pc="$WINEPREFIX/pfx/drive_c"
    [ -d "$_pc" ] || return 1
    local _stash="${1:-$WINE_DIR/.launcher-stash}"
    rm -rf "$_stash" && mkdir -p "$_stash"
    local -a _dirs=(
        "users/steamuser/AppData/Local/GOG.com"
        "users/steamuser/AppData/Roaming/GOG.com"
        "ProgramData/GOG.com"
        "users/steamuser/AppData/Local/EpicGamesLauncher"
        "ProgramData/Epic"
        "users/steamuser/AppData/Local/Electronic Arts"
        "users/steamuser/AppData/Roaming/Electronic Arts"
        "users/steamuser/AppData/Local/Ubisoft"
        "users/steamuser/AppData/Roaming/Ubisoft"
        "users/steamuser/AppData/Local/Amazon Games"
        "users/steamuser/AppData/Roaming/Amazon Games"
        "users/steamuser/AppData/Local/Programs/legacy-games-launcher"
        "users/steamuser/AppData/Roaming/Legacy Games Launcher"
    )
    local _count=0
    for _d in "${_dirs[@]}"; do
        [ -d "$_pc/$_d" ] || continue
        mkdir -p "$_stash/$(dirname "$_d")"
        mv "$_pc/$_d" "$_stash/$_d" && ((_count += 1))
    done
    if [ "$_count" -eq 0 ]; then
        rm -rf "$_stash"; return 1
    fi
    print_info "Stashed $_count launcher data directories"
}

# Merge the stash back into a freshly-built prefix. Uses cp -rT for directory merge.
_unstash_launcher_data() {
    local _stash="${1:-$WINE_DIR/.launcher-stash}"
    [ -d "$_stash" ] || return 0
    local _pc="$WINEPREFIX/pfx/drive_c"
    if [ ! -d "$_pc" ]; then
        print_warning "Prefix not ready — stash kept at $_stash"
        return 1
    fi
    cp -rT "$_stash" "$_pc" 2>/dev/null && rm -rf "$_stash" \
        && print_success "Launcher data restored from stash" \
        || print_warning "Stash restore had errors — data kept at $_stash"
}

# Preserve prefix-level Wine state that does not belong to launcher login data:
# custom drive mappings and Z: mode/target. This state survives purge + reinstall.
_stash_prefix_state() {
    local _pfx="$WINEPREFIX/pfx"
    [ -d "$_pfx" ] || return 1

    local _state="$WINE_DIR/.prefix-state-stash"
    rm -rf "$_state" && mkdir -p "$_state"
    local _count=0 _file

    for _file in \
        "$_pfx/.wg-drive-mappings" \
        "$_pfx/.wg-z-drive-mode" \
        "$_pfx/.wg-z-drive-target" \
        "$_pfx/dosdevices/.z_drive_backup"; do
        [ -f "$_file" ] || continue
        cp -f "$_file" "$_state/$(basename "$_file")" && _count=$((_count + 1))
    done

    [ "$_count" -eq 0 ] && {
        rm -rf "$_state"
        return 1
    }
    return 0
}

_unstash_prefix_state() {
    local _state="$WINE_DIR/.prefix-state-stash"
    [ -d "$_state" ] || return 0
    local _pfx="$WINEPREFIX/pfx"
    mkdir -p "$_pfx/dosdevices"

    local _file
    for _file in \
        .wg-drive-mappings \
        .wg-z-drive-mode \
        .wg-z-drive-target; do
        [ -f "$_state/$_file" ] && cp -f "$_state/$_file" "$_pfx/$_file"
    done

    [ -f "$_state/.z_drive_backup" ] \
        && cp -f "$_state/.z_drive_backup" "$_pfx/dosdevices/.z_drive_backup"

    rm -rf "$_state"
    declare -F ensure_default_graphics_profile >/dev/null 2>&1 && ensure_default_graphics_profile
    declare -F _prepare_z_drive >/dev/null 2>&1 && _prepare_z_drive
    declare -F _prepare_drive_mappings >/dev/null 2>&1 && _prepare_drive_mappings
}

# Keep Z: pointing to the host root by default. Prefixes previously sandboxed Z:
# are migrated automatically, while explicit fix/unmount/custom choices remain persistent.
_prepare_z_drive() {
    local _dd="$WINEPREFIX/pfx/dosdevices"
    local _mode_file="$WINEPREFIX/pfx/.wg-z-drive-mode"
    local _target_file="$WINEPREFIX/pfx/.wg-z-drive-target"
    [ -d "$_dd" ] || return 0

    local _mode="root"
    [ -f "$_mode_file" ] && _mode=$(tr -d '\r\n' <"$_mode_file")

    case "$_mode" in
        hidden | removed)
            rm -f "$_dd/z:" "$_dd/z::" 2>/dev/null
            return 0
            ;;
        custom)
            local _target="/"
            [ -f "$_target_file" ] && _target=$(cat "$_target_file")
            [ -d "$_target" ] || _target="/"
            ln -sfn "$_target" "$_dd/z:" 2>/dev/null || true
            ;;
        root | *)
            ln -sfn "/" "$_dd/z:" 2>/dev/null || true
            ;;
    esac
    rm -f "$_dd/z::" 2>/dev/null || true
}

# Retain the old name for wrappers and callers that predate the Z: drive migration.
_sandbox_z_drive() {
    _prepare_z_drive
}

# Preserve explicitly configured D:/E:/G: mappings across Wine/Proton restarts.
# Entries are stored as "letter|absolute-host-path", one per line.
_prepare_drive_mappings() {
    local _dd="$WINEPREFIX/pfx/dosdevices"
    local _mapping_file="$WINEPREFIX/pfx/.wg-drive-mappings"
    [ -d "$_dd" ] || return 0

    local _letter
    for _letter in d e f g h i j k l m n o p q r s t u v w x y; do
        rm -f "$_dd/${_letter}::" "$_dd/${_letter^^}::" 2>/dev/null || true

        # Migrate legacy uppercase dosdevice names created by older configure-drives runs.
        if [ -L "$_dd/${_letter^^}:" ]; then
            local _legacy_target
            _legacy_target=$(readlink -f "$_dd/${_letter^^}:" 2>/dev/null || true)
            rm -f "$_dd/${_letter^^}:"
            if [ -n "$_legacy_target" ] && [ -d "$_legacy_target" ]; then
                ln -sfn "$_legacy_target" "$_dd/${_letter}:"
                mkdir -p "$(dirname "$_mapping_file")"
                local _tmp="${_mapping_file}.tmp"
                grep -v "^${_letter}|" "$_mapping_file" 2>/dev/null >"$_tmp" || true
                printf '%s|%s\n' "$_letter" "$_legacy_target" >>"$_tmp"
                mv "$_tmp" "$_mapping_file"
            fi
        fi
    done

    [ -f "$_mapping_file" ] || return 0

    local _entry _stored_letter _target
    while IFS='|' read -r _stored_letter _target; do
        _stored_letter="${_stored_letter,,}"
        case "$_stored_letter" in
            d | e | f | g | h | i | j | k | l | m | n | o | p | q | r | s | t | u | v | w | x | y) ;;
            *) continue ;;
        esac
        [ -n "$_target" ] || continue
        _target=$(readlink -f "$_target" 2>/dev/null || true)
        [ -n "$_target" ] && [ -d "$_target" ] || continue
        rm -f "$_dd/${_stored_letter}:" "$_dd/${_stored_letter^^}:" 2>/dev/null || true
        ln -sfn "$_target" "$_dd/${_stored_letter}:"
    done <"$_mapping_file"
}

_set_drive_mapping() {
    local _letter="${1:-}"
    local _target="${2:-}"
    case "${_letter,,}" in
        d | e | f | g | h | i | j | k | l | m | n | o | p | q | r | s | t | u | v | w | x | y) ;;
        *) return 1 ;;
    esac
    [ -n "$_target" ] || return 1
    _target=$(readlink -f "$_target" 2>/dev/null || true)
    [ -n "$_target" ] && [ -d "$_target" ] || return 1

    local _mapping_file="$WINEPREFIX/pfx/.wg-drive-mappings"
    mkdir -p "$(dirname "$_mapping_file")"
    local _tmp="${_mapping_file}.tmp"
    grep -v "^${_letter,,}|" "$_mapping_file" 2>/dev/null >"$_tmp" || true
    printf '%s|%s\n' "${_letter,,}" "$_target" >>"$_tmp"
    mv "$_tmp" "$_mapping_file"
}

# Auto-detect mounted external volumes and map each to the next free drive letter
# (D: → Y:), preserving any already-assigned letters. Also reads WINE_EXTRA_DRIVES
# (colon-separated host paths). Games on NTFS/external drives must be reconfigured in their launcher settings to use the assigned letter instead of the Z: path.
_map_external_drives() {
    local _dd="$WINEPREFIX/pfx/dosdevices"
    [ -d "$_dd" ] || return 0
    _prepare_drive_mappings

    local -A _mapped=()
    for _lnk in "$_dd"/[a-y]:; do
        [ -L "$_lnk" ] || continue
        local _t
        _t=$(readlink -f "$_lnk" 2>/dev/null) && _mapped["$_t"]=1
    done

    local -a _candidates=()
    local _uid_media="/run/media/$(id -un)"
    [ -d "$_uid_media" ] && while IFS= read -r -d '' _d; do
        _candidates+=("$_d")
    done < <(find "$_uid_media" -maxdepth 1 -mindepth 1 -type d -print0 2>/dev/null)
    while IFS= read -r -d '' _d; do
        local _fs
        _fs=$(findmnt -n -o FSTYPE "$_d" 2>/dev/null)
        case "${_fs:-}" in tmpfs | sysfs | proc | devtmpfs | "") continue ;; esac
        _candidates+=("$_d")
    done < <(find /mnt -maxdepth 1 -mindepth 1 -type d -print0 2>/dev/null)
    if [ -n "${WINE_EXTRA_DRIVES:-}" ]; then
        local -a _xd
        IFS=':' read -ra _xd <<<"$WINE_EXTRA_DRIVES"
        for _p in "${_xd[@]}"; do [ -d "$_p" ] && _candidates+=("$_p"); done
    fi

    for _mnt in "${_candidates[@]}"; do
        [ -d "$_mnt" ] || continue
        local _real
        _real=$(readlink -f "$_mnt") || continue
        [[ -n "${_mapped[$_real]:-}" ]] && continue
        local _letter=""
        for _l in d e f g h i j k l m n o p q r s t u v w x y; do
            [ -L "$_dd/${_l}:" ] || {
                _letter="$_l"; break
            }
        done
        [ -z "$_letter" ] && {
            print_warning "No free Wine drive letter for: $_real"; break
        }
        ln -sfn "$_real" "$_dd/${_letter}:" 2>/dev/null \
            && _mapped["$_real"]=1 \
            && print_info "Drive ${_letter^^}: → $_real  (update game library path in launcher settings to use ${_letter^^}:)"
    done
}

# Configure Wine drive letter mappings.
# Usage: configure_wine_drives [drive_letter] [mount_path]
configure_wine_drives() {
    print_info "Configuring Wine drive mappings..."

    local dosdevices_dir="$WINEPREFIX/pfx/dosdevices"

    if [ ! -d "$dosdevices_dir" ]; then
        print_warning "Wine prefix not initialised yet, skipping drive configuration"
        return 1
    fi

    if [ -n "$1" ] && [ -n "$2" ]; then
        local drive_letter="${1:0:1}"
        local mount_path="$2"
        drive_letter="${drive_letter,,}"

        if [ ! -d "$mount_path" ]; then
            print_error "Mount path does not exist: $mount_path"
            return 1
        fi
        mount_path=$(readlink -f "$mount_path")

        if [ "$drive_letter" = "z" ]; then
            printf 'custom\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
            printf '%s\n' "$mount_path" >"$WINEPREFIX/pfx/.wg-z-drive-target"
        elif [ "$drive_letter" != "z" ]; then
            _set_drive_mapping "$drive_letter" "$mount_path"
        fi

        rm -f "$dosdevices_dir/${drive_letter^^}:" "$dosdevices_dir/${drive_letter^^}::" 2>/dev/null || true
        [ -L "$dosdevices_dir/${drive_letter}:" ] && rm "$dosdevices_dir/${drive_letter}:" \
            && print_info "Removed existing ${drive_letter}: symlink"

        ln -sfn "$mount_path" "$dosdevices_dir/${drive_letter}:"
        print_success "Created symlink: ${drive_letter^^}: -> $mount_path"
        rm -f "$dosdevices_dir/${drive_letter}::" 2>/dev/null || true
    fi

    print_info "Current Wine drive mappings:"
    ls -la "$dosdevices_dir" | grep -E "^l" | awk '{print "  " $NF " -> " $11}'

    print_info "Refreshing Wine configuration..."
    local _pfx_wineserver="$PROTON_DIR/files/bin/wineserver"
    if [ -x "$_pfx_wineserver" ]; then
        WINEPREFIX="$WINEPREFIX/pfx" "$_pfx_wineserver" -k >/dev/null 2>&1 || true
    else
        WINEPREFIX="$WINEPREFIX/pfx" wineserver -k >/dev/null 2>&1 || true
    fi
    local _pfx_wine="wine"
    [ -x "$PROTON_DIR/files/bin/wine64" ] && _pfx_wine="$PROTON_DIR/files/bin/wine64"
    [ -x "$PROTON_DIR/files/bin/wine" ] && _pfx_wine="$PROTON_DIR/files/bin/wine"
    WINEPREFIX="$WINEPREFIX/pfx" "$_pfx_wine" wineboot -r >/dev/null 2>&1 || true
    _prepare_z_drive
    _prepare_drive_mappings

    print_success "Drive configuration complete. Restart Wine apps to see changes."
}

# Permanently remove Z: drive from Wine dosdevices and registry.
fix_z_drive() {
    print_info "Removing Z: drive mount from Wine prefix..."

    [ -d "$WINEPREFIX" ] || {
        print_warning "Wine prefix not found at $WINEPREFIX"; return 1
    }

    local dosdevices_dir="$WINEPREFIX/pfx/dosdevices"

    [ -L "$dosdevices_dir/z:" ] && rm -f "$dosdevices_dir/z:" \
        && print_success "Z: drive removed from dosdevices"
    rm -f "$dosdevices_dir/z::" 2>/dev/null || true
    rm -f "$WINEPREFIX/pfx/.wg-z-drive-target" 2>/dev/null || true
    printf 'removed\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"

    wine reg delete \
        "HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2" \
        /v Z: /f 2>/dev/null || true
    _prepare_z_drive

    print_success "Z: drive removed (Wine will use only configured drive letters)"
    return 0
}

# Temporarily hide Z: drive (stops apps seeing /mnt; use mount-z to restore).
unmount_z() {
    print_info "Unmounting Z: drive from Wine..."

    [ -d "$WINEPREFIX" ] || {
        print_warning "Wine prefix not found at $WINEPREFIX"; return 1
    }

    local dosdevices_dir="$WINEPREFIX/pfx/dosdevices"

    if [ -L "$dosdevices_dir/z:" ]; then
        local _z_target
        _z_target=$(readlink -f "$dosdevices_dir/z:" 2>/dev/null || readlink "$dosdevices_dir/z:" 2>/dev/null || true)
        case "$_z_target" in
            *z-sandbox) _z_target="/" ;;
        esac
        printf '%s\n' "${_z_target:-/}" >"$dosdevices_dir/.z_drive_backup"
        rm -f "$dosdevices_dir/z:" "$dosdevices_dir/z::"
        print_success "Z: drive unmounted"
    else
        print_warning "Z: drive not found (may already be unmounted)"
    fi
    printf 'hidden\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
    rm -f "$WINEPREFIX/pfx/.wg-z-drive-target" 2>/dev/null || true

    wine reg add "HKEY_LOCAL_MACHINE\System\CurrentControlSet\Services\VxD\SMCFS" \
        /v "IgnoreSerialNumbers" /t REG_SZ /d "1" /f >/dev/null 2>&1 || true
    _prepare_z_drive

    print_info "Wine no longer sees /mnt volumes (prevents disk space warnings)"
    return 0
}

# Restore Z: drive after unmount-z.
mount_z() {
    print_info "Mounting Z: drive in Wine..."

    [ -d "$WINEPREFIX" ] || {
        print_warning "Wine prefix not found at $WINEPREFIX"; return 1
    }

    local dosdevices_dir="$WINEPREFIX/pfx/dosdevices"
    local backup_file="$dosdevices_dir/.z_drive_backup"

    if [ -f "$backup_file" ]; then
        local _z_target
        _z_target=$(tr -d '\r\n' <"$backup_file")
        case "$_z_target" in
            *z-sandbox) _z_target="/" ;;
        esac
        ln -sfn "${_z_target:-/}" "$dosdevices_dir/z:"
        rm "$backup_file"
        print_success "Z: drive mounted"
        if [ "${_z_target:-/}" = "/" ]; then
            rm -f "$WINEPREFIX/pfx/.wg-z-drive-target" 2>/dev/null || true
            printf 'root\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
        else
            printf '%s\n' "$_z_target" >"$WINEPREFIX/pfx/.wg-z-drive-target"
            printf 'custom\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
        fi
    else
        ln -sfn "/" "$dosdevices_dir/z:"
        print_success "Z: drive mounted (default: /)"
        rm -f "$WINEPREFIX/pfx/.wg-z-drive-target" 2>/dev/null || true
        printf 'root\n' >"$WINEPREFIX/pfx/.wg-z-drive-mode"
    fi
    rm -f "$dosdevices_dir/z::" 2>/dev/null || true

    return 0
}

# Suppress Z: drive serial/label warnings in Wine registry and logs.
suppress_z_warnings() {
    print_info "Suppressing Wine Z: drive serial number warnings..."

    [ -d "$WINEPREFIX" ] || {
        print_warning "Wine prefix not found at $WINEPREFIX"; return 1
    }

    wine reg add "HKEY_LOCAL_MACHINE\System\CurrentControlSet\Services\VxD\SMCFS" \
        /v "IgnoreSerialNumbers" /t REG_SZ /d "1" /f >/dev/null 2>&1
    wine reg add "HKEY_LOCAL_MACHINE\System\CurrentControlSet\Control\FileSystem" \
        /v "NtfsDisable8dot3NameCreation" /t REG_DWORD /d "1" /f >/dev/null 2>&1
    wine reg add "HKEY_CURRENT_USER\Software\Wine\Explorer" \
        /v "ShowHiddenFiles" /t REG_SZ /d "Y" /f >/dev/null 2>&1 || true

    print_success "Z: drive warnings suppressed in Wine registry"
    return 0
}

# Kill all Wine/Proton processes for this prefix.
kill_wine() {
    local _pfx="$WINEPREFIX/pfx"
    print_info "Killing all Wine/Proton processes for this prefix..."

    # Use Proton's own wineserver binary — it shares the socket convention with the running server.
    local _wineserver="wineserver"
    [ -x "$PROTON_DIR/files/bin/wineserver" ] && _wineserver="$PROTON_DIR/files/bin/wineserver"

    # Graceful shutdown first
    WINEPREFIX="$_pfx" "$_wineserver" -k 2>/dev/null || true

    # Enumerate /proc to find every process with our WINEPREFIX in its environment.
    # This catches CEF helpers, EOS host, and other orphaned children pkill -f misses.
    local _pids=()
    for _env_file in /proc/[0-9]*/environ; do
        [ -r "$_env_file" ] || continue
        # grep opens the file itself so EACCES goes to grep's stderr (suppressed), not bash's.
        if grep -qaF "WINEPREFIX=$_pfx" "$_env_file" 2>/dev/null; then
            _pids+=("$(basename "$(dirname "$_env_file")")")
        fi
    done
    [ "${#_pids[@]}" -gt 0 ] && kill -TERM "${_pids[@]}" 2>/dev/null || true

    # Also terminate by path for Proton runner processes whose env may not propagate WINEPREFIX
    pkill -TERM -f "$WINE_DIR" 2>/dev/null || true
    pkill -TERM -f "$PROTON_DIR" 2>/dev/null || true

    sleep 1

    # Force-kill anything that ignored SIGTERM
    WINEPREFIX="$_pfx" "$_wineserver" -k 2>/dev/null || true
    [ "${#_pids[@]}" -gt 0 ] && kill -9 "${_pids[@]}" 2>/dev/null || true
    pkill -9 -f "wineserver" 2>/dev/null || true
    pkill -9 -f "wine64-preloader" 2>/dev/null || true
    pkill -9 -f "wine-preloader" 2>/dev/null || true
    pkill -9 -f "$PROTON_DIR" 2>/dev/null || true

    # Remove stale POSIX socket files; lingering sockets keep phantom GNOME taskbar entries alive.
    local _uid
    _uid=$(id -u)
    rm -f "/tmp/.wine-$_uid/server-"* 2>/dev/null || true

    sleep 0.5
    print_success "Wine processes terminated"
}

# Download and install Proton-GE.
# Usage: install_proton [version|latest]  (default: latest)
# Accepts full tag (GE-Proton11-5) or short form (11-5) or latest/--latest.
install_proton() {
    local version="${1:-latest}"
    [ "$version" = "--latest" ] && version="latest"

    # Stale wineserver causes version mismatch on prefix upgrade — kill first.
    if [ -d "$PROTON_DIR" ] || [ -d "$WINEPREFIX/pfx" ]; then
        print_warning "Killing running Wine processes before Proton upgrade..."
        kill_wine
    fi

    if [ "$version" = "latest" ]; then
        print_info "Fetching latest GE-Proton release from GitHub..."
        version=$(curl -sf \
            "https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest" \
            | grep -oP '"tag_name":\s*"\K[^"]+' | head -1)
        if [ -z "$version" ]; then
            print_error "Failed to resolve latest version — specify one explicitly:"
            print_info "  wig install-proton GE-Proton11-5"
            print_info "  wig list-proton"
            return 1
        fi
        print_info "Latest release: $version"
    fi

    [[ "$version" =~ ^[0-9] ]] && version="GE-Proton${version}"
    print_info "Installing Proton-GE $version..."

    # GE-Proton11+ uses arch-suffixed tarballs; older releases used the bare tag name.
    local _arch
    _arch=$(uname -m)
    local _archives=("${version}-${_arch}.tar.gz" "${version}.tar.gz")
    mkdir -p "$PROTON_DIR"

    # Cache tarballs in $CACHE_DIR/proton so repeated wig full skips the download.
    local _pcache="$CACHE_DIR/proton"
    mkdir -p "$_pcache"

    local archive="" archive_path=""
    for _try in "${_archives[@]}"; do
        local _cached="$_pcache/${_try}"
        if [ -f "$_cached" ]; then
            if gzip -t "$_cached" 2>/dev/null; then
                print_info "Using cached Proton tarball: $_try"
                archive="$_try"
                archive_path="$_cached"; break
            else
                print_warning "Cached tarball corrupt (partial download?) — deleting and re-downloading..."
                rm -f "$_cached"
            fi
        fi
        local _url="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${version}/${_try}"
        for _attempt in 1 2 3; do
            print_info "Downloading ${_try} (attempt ${_attempt}/3)..."
            if wget -q --show-progress -O "$_cached" "$_url"; then
                archive="$_try"
                archive_path="$_cached"; break 2
            fi
            rm -f "$_cached"
            [ "$_attempt" -lt 3 ] && sleep $((_attempt * 2))
        done
    done

    # gh CLI fallback when direct download is blocked or rate-limited.
    if [ -z "$archive" ] && command -v gh &>/dev/null; then
        print_info "wget failed — trying gh CLI fallback..."
        if gh release download "$version" \
            --repo GloriousEggroll/proton-ge-custom \
            --pattern "*${_arch}.tar.gz" \
            --dir "$_pcache" --clobber 2>/dev/null; then
            archive="${version}-${_arch}.tar.gz"
            archive_path="$_pcache/$archive"
        fi
    fi

    if [ -z "$archive" ]; then
        print_error "Download failed for $version"
        print_info "Browse releases: https://github.com/GloriousEggroll/proton-ge-custom/releases"
        return 1
    fi

    print_info "Extracting Proton-GE..."
    run_without_oas tar -xf "$archive_path" -C "$PROTON_DIR" --strip-components=1
    if [ ! -x "$PROTON_DIR/proton" ]; then
        print_error "Proton extraction failed — archive may be corrupt; removing from cache"
        rm -f "$archive_path"
        return 1
    fi
    print_success "Proton-GE ${version} installed to $PROTON_DIR"
}

# Show the 10 most recent GE-Proton release tags from GitHub.
list_proton() {
    print_info "Fetching GE-Proton release list..."
    local tags
    tags=$(curl -sf \
        "https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases?per_page=10" \
        | grep -oP '"tag_name":\s*"\K[^"]+' | head -10)
    if [ -z "$tags" ]; then
        print_error "Could not fetch release list (network or rate-limit issue)"
        print_info "Browse manually: https://github.com/GloriousEggroll/proton-ge-custom/releases"
        return 1
    fi
    local _curr_ver=""
    [ -f "$PROTON_DIR/version" ] && _curr_ver=$(tr -d '[:space:]' <"$PROTON_DIR/version")
    echo "│ Available GE-Proton releases (newest first):"
    echo "$tags" | while IFS= read -r tag; do
        current_marker=""
        case "$_curr_ver" in *"$tag"*) current_marker=" ← installed" ;; esac
        echo "  $tag${current_marker}"
    done
    echo "│ Install: wig install-proton <version>  |  wig install-proton latest"
}
