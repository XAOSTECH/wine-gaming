# wine-gaming

<p align="center">
  <a href="https://github.com/XAOSTECH/wine-gaming"><img alt="GitHub repo" src="https://img.shields.io/badge/GitHub-XAOSTECH%2Fwine-gaming-181717?style=for-the-badge&logo=github"></a>
  <a href="https://github.com/XAOSTECH/wine-gaming/releases"><img alt="GitHub release" src="https://img.shields.io/github/v/release/XAOSTECH/wine-gaming?style=for-the-badge&logo=semantic-release&color=blue"></a>
  <a href="https://github.com/XAOSTECH/wine-gaming/blob/main/LICENSE"><img alt="Licence" src="https://img.shields.io/badge/licence-GPL--3.0-green?style=for-the-badge"></a>
</p>

<p align="center">
  <a href="https://github.com/xaoscience/wine-gaming/actions">
    <img alt="CI Status" src="https://github.com/xaoscience/wine-gaming/actions/workflows/bash-lint.yml/badge.svg?branch=Main">
  </a>
  <a href="https://github.com/xaoscience/wine-gaming/issues">
    <img alt="Issues" src="https://img.shields.io/github/issues/xaoscience/wine-gaming?style=flat-square&logo=github&color=yellow">
  </a>
  <a href="https://github.com/xaoscience/wine-gaming/pulls">
    <img alt="Pull Requests" src="https://img.shields.io/github/issues-pr/xaoscience/wine-gaming?style=flat-square&logo=github&color=purple">
  </a>
  <a href="https://github.com/xaoscience/wine-gaming/stargazers">
    <img alt="Stars" src="https://img.shields.io/github/stars/xaoscience/wine-gaming?style=flat-square&logo=github&color=gold">
  </a>
  <a href="https://github.com/xaoscience/wine-gaming/network/members">
    <img alt="Forks" src="https://img.shields.io/github/forks/xaoscience/wine-gaming?style=flat-square&logo=github">
  </a>
</p>

<p align="center">
  <img alt="Last Commit" src="https://img.shields.io/github/last-commit/xaoscience/wine-gaming?style=flat-square&logo=git&color=blue">
  <img alt="Repo Size" src="https://img.shields.io/github/repo-size/xaoscience/wine-gaming?style=flat-square&logo=files&color=teal">
  <img alt="Code Size" src="https://img.shields.io/github/languages/code-size/xaoscience/wine-gaming?style=flat-square&logo=files&color=orange">
  <img alt="Contributors" src="https://img.shields.io/github/contributors/xaoscience/wine-gaming?style=flat-square&logo=github&color=green">
</p>

<p align="center">
  <img alt="Stability" src="https://img.shields.io/badge/stability-experimental-orange?style=flat-square">
  <img alt="Maintenance" src="https://img.shields.io/maintenance/yes/2026?style=flat-square">
</p>

---

# Wine Proton Multi-Launcher Setup Script

Centralized bash script to manage multiple game launchers (EA Desktop, GOG Galaxy, Epic Games, Ubisoft Connect, Amazon Games, Legacy Games) in a single Wine Proton prefix on Linux.

**Features:**
- ✅ Automatic installer detection and downloading with caching
- ✅ Install/uninstall/launch launchers via single command
- ✅ Desktop shortcut creation with auto icon extraction from installer `.exe`
- ✅ Global `wig` command — runs from anywhere, survives folder moves
- ✅ Batch operations (install-all, list status)
- ✅ Wine prefix management (init, backup, restore, purge)
- ✅ Z: drive mount control (for disk space reporting fixes)
- ✅ Comprehensive robustness libraries (Lutris/Heroic compatible)
- ✅ GPU acceleration optimised (NVIDIA RTX tested)

## Quick Start

### Prerequisites
```bash
# Ubuntu/Debian
sudo apt install wine winetricks wget
# icoutils (wrestool + icotool) is auto-installed by ./setup init
cd /path/to/wine-gaming
```

### First-Time Setup
```bash
# 1. Install Proton-GE (one time only)
./setup install-proton

# 2. Initialise Wine prefix with dependencies (also installs icoutils + sets up wig)
./setup init

# 3. Activate the wig global command (or open a new terminal)
source ~/.bashrc

# 4. Install all launchers
./setup install-all

# 5. List installed apps
./setup list
```

### Daily Usage
```bash
# Using the global wig command (works from anywhere after init)
wig launch gog-galaxy
wig install ea-desktop
wig list

# Or with the full path as before
./setup launch epic-games
```

## Commands

### Wine Prefix Management
```bash
./setup purge                       # Delete prefix, start fresh
./setup purge --pfx                 # Delete prefix and clear custom drive/Z state
./setup init                        # Initialise with dependencies
./setup init --pfx                  # Keep prefix, clear custom drive/Z state
./setup full                        # Purge prefix, restore launcher data, then reinstall launchers
./setup full --pfx                  # Full regen and explicitly clear prefix drive/Z state
./setup quick                       # Quick: reinit deps + install remaining apps
./setup quick --pfx                 # Run full prefix regen instead
./setup backup                      # Backup DLLs and packages
./setup restore                     # Restore from backup
./setup install-proton              # Install Proton-GE
```

### Z: Drive Management (Disk Space Fixes)
```bash
./setup mount-z                     # Restore Z: → host root, or the previous custom target
./setup unmount-z                   # Hide Z: drive (fixes EA Desktop disk space warnings)
./setup suppress-z-warnings         # Mute Z: drive error logs
./setup fix-z-drive                 # Permanently remove Z: drive
./setup configure-drives D /path    # Create custom drive letter (e.g., D: → /mnt/DATA-NVME)
./setup configure-drives Z /path    # Map Z: to a specific host path
```

Z: maps to the host root by default. Launchers and Proton/GOG desktop wrappers preserve this mapping instead of replacing Z: with an inert sandbox. Use `fix-z-drive` or `unmount-z` only when Z: should remain hidden.

### App Management
```bash
./setup list                        # Show all launchers and install status
./setup list-installers             # Show available installers in ./installers/
./setup install <app-key>           # Install launcher
./setup install <app-key> <path>    # Install with custom installer path
./setup install-all                 # Install all registered launchers
./setup reset <app-key>             # Reinstall one launcher while preserving login/data
./setup uninstall <app-key>         # Uninstall launcher
./setup launch <app-key>            # Launch installed app
./setup launch-exe /path/Game.exe   # Launch external .exe/.msi in managed prefix
./setup prefix-info                 # Show exact prefix/env values used by this toolset
```

`wig init` and `wig quick` are non-destructive: they keep the existing prefix and profiles.

`wig full` purges the Wine prefix and Proton installation, restores launcher login/data directories, and reinstalls launchers. Prefix-level custom drive and Z: state is erased.

Use `wig full --pfx` or `wig quick --pfx` when a prefix-regeneration troubleshooting pass should explicitly clear drive/Z: state. `--pfx` does not affect launcher login/data stashes or XDG profiles.

### Desktop Shortcuts
```bash
./setup install-shortcut <app-key>  # Create .desktop file (auto-extracts icon from .exe)
./setup remove-shortcut <app-key>   # Remove shortcut
```

### Aliases & Global `wig` Command
```bash
./setup install-aliases             # Create ~/.local/bin/wig + wire aliases into ~/.bashrc
./setup remove-aliases              # Remove wig wrapper and ~/.bashrc entry
./setup show-aliases                # Show current alias targets
```

After `install-aliases` (or `init`), reload the shell (`source ~/.bashrc`) and use `wig` from any directory:
```bash
wig launch gog-galaxy
wig install ea-desktop
wig list
wig-launch ubisoft-connect          # wig-* aliases are thin wrappers around wig
```

If the wine-gaming folder is moved, re-run `./setup install-aliases` from the new location.

## Available Launchers

```
ea-desktop        → EA Desktop (Origin)
gog-galaxy        → GOG Galaxy
epic-games        → Epic Games Launcher
ubisoft-connect   → Ubisoft Connect
amazon-games      → Amazon Games
legacy-games      → Legacy Games
fl-studio         → FL Studio
```

## Common Workflows

### Use The Managed `~/.wine-gaming` Prefix Outside The Script
```bash
# Show exact environment values used by this project
./setup prefix-info

# Reuse the same managed prefix for manual Wine commands
export WINE_DIR="$HOME/.wine-gaming"
export STEAM_COMPAT_DATA_PATH="$WINE_DIR/prefix"
export WINEPREFIX="$WINE_DIR/prefix/pfx"

# Example manual launch (if needed)
wine /absolute/path/to/Game.exe
```

This prevents fallback to host defaults like `~/.wine` or accidental ad-hoc prefixes.

### Launch Any External Game EXE (Not In App Registry)
```bash
# Runs through this project's managed Proton/Wine runtime
./setup launch-exe /absolute/path/to/Game.exe

# MSI installers are also supported
./setup launch-exe /absolute/path/to/Installer.msi
```

### Fresh Installation
```bash
./setup install-proton
./setup full                        # Purge + init + install-all
./setup list
```

### Add New Launcher to Existing Setup
```bash
./setup quick                       # Reinit, preserve existing, install missing
```

### Fix Disk Space Issues (EA Desktop, etc)
```bash
./setup unmount-z                   # Hide /mnt volumes from Wine
# Run EA Desktop's verification
./setup mount-z                     # Restore Z: drive when done
```

### Download Installers Locally
1. Download from INSTALLER_LINKS.md to `./installers/`
2. Run: `./setup install <app-key>`
3. Script prefers local installers over downloads

## Configuration

### Edit App Registry
Edit the `APP_REGISTRY` array in the `setup` script to add/modify launchers:

```bash
declare -A APP_REGISTRY=(
    [my-launcher]="Display Name|Program Files/Path/app.exe|https://download.url|uninstall-path1|uninstall-path2"
)
```

Format: `[key]="Name|ExePath|DownloadURL|UninstallPath1|UninstallPath2|..."`

### Change Wine/Proton Version
Edit at top of script:
```bash
WINE_DIR="${HOME}/.wine-gaming"          # Wine prefix location
PROTON_DIR="${WINE_DIR}/proton-ge"       # Proton executable
PROTON_VERSION="GE-Proton9-18"           # Version (in install_proton function)
```

## Directories

```
~/.wine-gaming/
├── prefix/pfx/                    # Wine prefix (Windows filesystem)
├── proton-ge/                     # Proton executable
├── bin/                           # Generated launcher scripts
└── backup/                        # Backup DLLs/packages

~/.cache/wine-installers/          # Downloaded installers (cached)
~/.config/wine-gaming/             # Config dir (location file for wig)
~/.local/bin/wig                   # Global command wrapper
~/.local/share/applications/       # Desktop shortcuts (.desktop files)
~/.local/share/icons/wine-gaming/  # Extracted launcher icons (.png / .ico)
```

## Troubleshooting

### Launcher won't install
```bash
# Check if Proton is installed
ls ~/.wine-gaming/proton-ge/proton

# Manually download installer to ./installers/
./setup install <app-key> ./installers/Installer.exe

# Check logs
cat ~/.wine-gaming/proton.log | tail -50
```

### Launcher won't launch
```bash
# Check if app is installed
./setup list

# Try launching with verbose output
PROTON_LOG=1 PROTON_LOG_DIR=~/.wine-gaming ./setup launch <app-key>

# Check Proton logs
cat ~/.wine-gaming/proton.log | tail -100
```

### Disk space warnings in EA Desktop / GOG Galaxy
```bash
# Unmount Z: drive (prevents Wine from seeing /mnt)
./setup unmount-z

# Run EA Desktop's verification/repair
# Then restore Z: when done
./setup mount-z
```

### GOG Galaxy update fails at 0KB
```bash
# Issue: Z: drive permission errors on mount points
./setup suppress-z-warnings          # Mute warnings
./setup unmount-z                    # Hide /mnt from Wine
# Try update again
./setup mount-z                      # Restore when done
```

### Wine prefix corrupted
```bash
# Backup first (if you have anything important)
./setup backup

# Full reset
./setup purge
./setup full

# Restore if needed
./setup restore
```

## Wine Robustness Libraries

The script installs comprehensive dependencies used by Lutris and Heroic:

- **Graphics**: d3dcompiler, d3dx9-11, dxvk, vkd3d, d9vk
- **Audio**: directmusic, faudio, xact, directplay, directshow
- **System**: vcrun*, dotnet*, corefonts, gdiplus, physx, msctf
- **GPU**: Optimised for NVIDIA RTX (DXVK, shader cache enabled)

See `init()` function for full library list.

## Performance Tuning

### DirectX 12 and High-End Graphics
GE-Proton includes DXVK and VKD3D-Proton for DirectX 11 and DirectX 12 workloads. wine-gaming creates one balanced default profile automatically, so normal launches do not require a graphics preset choice. Presets are advanced, per-launcher overrides:
```bash
wig profile preset dx12 gog-galaxy
wig profile preset nvidia gog-galaxy
wig profile preset balanced gog-galaxy
wig profile preset fsr4 gog-galaxy

wig profile show gog-galaxy
```

Available presets:
- `dx12` - enable VKD3D-Proton DXR-aware settings, NVAPI, shader cache and NTSync where supported
- `nvidia` - enable NVAPI, NVIDIA adaptive-sync and low pre-rendered-frame settings
- `balanced` - keep frame shaders cached with a conservative DirectX 11/12 configuration
- `fsr4` - enable supported GE-Proton FSR4 upgrade and quality settings

Presets only write profile values. Unsupported features remain ignored by the game or Proton rather than being forced at installer level.

Check the installed graphics stack:
```bash
./setup diagnose-graphics gog-galaxy
```

### GPU Optimisation (for launchers with embedded browsers)
Edit `launch_app()` function to adjust:
```bash
export __GL_SHADER_DISK_CACHE=1              # Improve framerate
export __GL_THREADED_OPTIMIZATION=1          # Multi-threaded rendering
export DXVK_HUD=0                            # Hide DXVK overlay
```

### CPU Optimisation
```bash
# For faster winetricks installation, add to ~/.bashrc:
export WINETRICKS_DOWNLOAD_TIMEOUT=60
export WINETRICKS_DOWNLOADER=wget
```

## Advanced Topics

### Custom Drive Mappings
```bash
# Map /mnt/DATA-NVME as D: drive
./setup configure-drives D /mnt/DATA-NVME

# Map Z: to a specific host directory
./setup configure-drives Z /path/to/host-directory

# Map /home/user/Games as G: drive
./setup configure-drives G /home/user/Games

# List current mappings
ls -la ~/.wine-gaming/prefix/pfx/dosdevices/
```

Custom D:–Y: mappings are stored by wine-gaming and re-applied when launchers or desktop shortcuts start. Wine dosdevices entries use lower-case names (`d:`, `g:`), and ordinary filesystem drives do not get `/dev/null` device links.

### Run Wine Commands Directly
```bash
export WINEPREFIX=~/.wine-gaming/prefix/pfx
wine cmd.exe /c dir c:\\

# Or use script's environment:
WINEPREFIX=~/.wine-gaming/prefix/pfx wine reg query "HKEY_CURRENT_USER\Software\Wine\Direct3D"
```

### Check Installed Apps
```bash
find ~/.wine-gaming/prefix/pfx/drive_c/Program\ Files -name "*.exe" -type f | head -20
```

## Contributing

Want to add another launcher? 

1. Add entry to `APP_REGISTRY` at top of script
2. Ensure installer URL is direct-downloadable via wget
3. Test: `./setup install <your-key>`
4. Verify: `./setup launch <your-key>`

## Issues & Limitations

- ⚠️ **Wine drive letters in file dialogues**: Some Proton application dialogues may not refresh newly configured letters immediately; Z: is the host-root mapping and remains available across launchers
- ⚠️ **Z: drive warnings**: "Read access denied" errors are harmless; use `suppress-z-warnings` to mute
- ⚠️ **EA Desktop icon**: The installer's `.ico` contains a corrupt frame that icotool refuses; falls back to raw `.ico` — gdk-pixbuf renders it from the first valid frame (may appear small)
- ✅ **GPU acceleration**: Tested on NVIDIA RTX 2060+ (DXVK v2.4.1)
- ✅ **Disk space reporting**: Use `unmount-z` before EA Desktop's disk checks

## Licence

GPL-3 - Free to use and modify

## Changelog

### v1.1 (Apr 2026)
- ✅ Global `wig` wrapper — runs from anywhere, survives folder moves via location-file indirection
- ✅ Shell aliases (`wig-launch`, `wig-install`, etc.) auto-wired into `~/.bashrc` on `init`
- ✅ Auto icon extraction from installer `.exe` on shortcut creation (PNG-first via icoutils, `.ico` fallback)
- ✅ `icoutils` auto-installed in `./setup init`

### v1.0 (Nov 2025)
- ✅ Initial release with 6 launchers
- ✅ Automatic installer detection
- ✅ Z: drive mount/unmount management
- ✅ Comprehensive robustness libraries (Lutris-compatible)
- ✅ GPU acceleration optimised

See git history for full changelog.

<!-- TREE-VIZ-START -->

![Git Tree Visualisation](../.github/static/tree-viz/git-tree-mini.svg)

[Full SVG](../.github/static/tree-viz/git-tree.svg) · [Interactive version](../.github/static/tree-viz/git-tree.html) · [View data](../.github/static/tree-viz/git-tree-data.json)

<!-- TREE-VIZ-END -->
