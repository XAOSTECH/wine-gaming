#!/bin/bash
# lib/installer.sh — Installer download with caching
# Sourced by setup; do not execute directly.
# Depends on: lib/config.sh, lib/utils.sh, lib/registry.sh

# Download installer for an app key, returning the local path.
# Cached copies in CACHE_DIR are reused without re-downloading.
# Usage: download_installer "app-key"
# Returns: path to installer file
download_installer() {
    local app_key="$1"

    parse_app_config "$app_key" || return 1

    local -a urls
    if [ "${#APP_URLS[@]}" -gt 0 ]; then
        urls=("${APP_URLS[@]}")
    elif [ -n "$APP_URL" ]; then
        urls=("$APP_URL")
    else
        print_error "No download URL configured for $APP_NAME"
        return 1
    fi

    local filename
    filename=""
    local url
    for url in "${urls[@]}"; do
        local candidate
        candidate=$(basename "$url" | cut -d'?' -f1)
        case "${candidate,,}" in
            *.exe | *.msi)
                filename="$candidate"
                break
                ;;
        esac
    done
    [ -n "$filename" ] || filename=$(basename "${urls[0]}" | cut -d'?' -f1)
    [ -n "$filename" ] || filename="${app_key}-installer"

    local cache_path="$CACHE_DIR/$filename"

    if [ -f "$cache_path" ]; then
        print_info "Using cached installer: $filename"
        echo "$cache_path"
        return 0
    fi

    print_info "Downloading installer for $APP_NAME..."
    for url in "${urls[@]}"; do
        print_info "Source: $url"

        if wget -q --show-progress -O "$cache_path" "$url"; then
            print_success "Installer downloaded: $cache_path"
            echo "$cache_path"
            return 0
        fi

        print_warning "Download failed, trying the next source..."
        rm -f "$cache_path"
    done

    print_error "Failed to download installer for $APP_NAME"
    return 1
}
