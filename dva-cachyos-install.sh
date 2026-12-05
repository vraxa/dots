#!/bin/bash

# VXA Dotfiles Installation Script for CachyOS
# Installs niri and all required packages, then copies configs
#
# Based on dva-arch-install.sh, but sets up niri (config/niri) instead of
# Hyprland; the Hyprland configs in config/hypr are copied but not used,
# apart from hyprlock.conf. What else is different on CachyOS:
#   - The distro check looks for ID=cachyos (CachyOS's os-release never says "Arch Linux")
#   - paru is the AUR helper, installed from the CachyOS repo if it's missing
#   - Packages that have left the repos are skipped with a warning instead of
#     stopping the script (mesa-vdpau, powerline-common and adwaita-qt are gone)
#   - fish, CachyOS's default shell, gets the same PATH and prompt setup as bash
#   - CachyOS's gaming meta package, plus gamescope and gamemode for steamstart.sh
#   - DaVinci Resolve comes prebuilt from the CachyOS repo
#
# Usage:
#   ./dva-cachyos-install.sh           # Normal installation
#   ./dva-cachyos-install.sh --dry-run # Preview what would be installed
#   ./dva-cachyos-install.sh -n        # Same as --dry-run

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Dry run mode flag
DRY_RUN=false

# AUR helper (will be set during detection/installation)
AUR_HELPER=""

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run|-n)
            DRY_RUN=true
            shift
            ;;
        --help|-h)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --dry-run, -n    Preview what would be installed without making changes"
            echo "  --help, -h       Show this help message"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# Helper functions
log() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
    exit 1
}

dry_run_msg() {
    echo -e "${CYAN}[DRY-RUN]${NC} $1"
}

# Wrapper for commands that should be skipped in dry-run mode
run() {
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would run: $*"
    else
        "$@"
    fi
}

# Wrapper for sudo commands
run_sudo() {
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would run (sudo): $*"
    else
        sudo "$@"
    fi
}

# Package names change over time, and one name pacman can't find makes it refuse
# the whole list, which stops this script (set -e). So each name is checked
# first, and the ones that aren't in the repos are skipped with a warning.
declare -A REPO_PKGS=()
SKIPPED_PKGS=()

# Index every package name in the sync databases (one pacman call, run after
# the database refresh so new repos like multilib are included)
load_repo_index() {
    REPO_PKGS=()
    local name
    while read -r name; do
        REPO_PKGS["$name"]=1
    done < <(pacman -Slq 2>/dev/null)
}

pkg_available() {
    [[ -n "${REPO_PKGS[$1]:-}" ]] && return 0
    # Not a package name, but pacman can still install it if a package provides it
    pacman -Sp --print-format '%n' "$1" &>/dev/null
}

# Pacman install wrapper with dry-run support
pacman_install() {
    local pkg found=() missing=()
    for pkg in "$@"; do
        if pkg_available "$pkg"; then
            found+=("$pkg")
        else
            missing+=("$pkg")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        warning "Not in the repos, skipping: ${missing[*]}"
        SKIPPED_PKGS+=("${missing[@]}")
    fi

    # Nothing left to install: fail, so a caller's fallback (e.g. Flatpak) runs
    [[ ${#found[@]} -gt 0 ]] || return 1

    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would install (pacman): ${found[*]}"
    else
        sudo pacman -S --needed --noconfirm "${found[@]}"
    fi
}

# AUR install wrapper with dry-run support
aur_install() {
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would install (AUR via $AUR_HELPER): $*"
    else
        $AUR_HELPER -S --needed --noconfirm "$@"
    fi
}

# Flatpak install wrapper with dry-run support
flatpak_install() {
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would install (flatpak): $*"
    else
        flatpak install -y "$@"
    fi
}

# Check if running as root
if [[ $EUID -eq 0 ]]; then
    error "This script should not be run as root"
fi

# Check if running on CachyOS. Its /etc/os-release has ID=cachyos and
# NAME="CachyOS Linux" and never mentions "Arch Linux", which is why the Arch
# script refuses to run here.
OS_ID="$(. /etc/os-release 2>/dev/null && echo "${ID:-}")"
if [[ "$OS_ID" != "cachyos" ]]; then
    error "This script is for CachyOS (this system reports ID=${OS_ID:-unknown}). On plain Arch, use dva-arch-install.sh"
fi
if ! command -v pacman &> /dev/null; then
    error "pacman not found"
fi

if [[ "$DRY_RUN" == true ]]; then
    echo
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}    DRY RUN MODE - No changes will be made${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo
fi

log "Starting VXA dotfiles installation for CachyOS..."

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -d "$SCRIPT_DIR/config" ]]; then
    error "Config directory not found. Make sure you're running this from the dotfiles repo."
fi

if [[ ! -d "$SCRIPT_DIR/scripts" ]]; then
    error "Scripts directory not found. Make sure you're running this from the dotfiles repo."
fi

# Detect or install AUR helper
detect_aur_helper() {
    if command -v yay &> /dev/null; then
        AUR_HELPER="yay"
        log "Found AUR helper: yay"
    elif command -v paru &> /dev/null; then
        AUR_HELPER="paru"
        log "Found AUR helper: paru"
    else
        return 1
    fi
    return 0
}

# paru is CachyOS's AUR helper and comes prebuilt in the CachyOS repo, so there's
# nothing to compile. Building yay from the AUR is only the fallback.
install_aur_helper() {
    log "Installing paru AUR helper from the CachyOS repo..."
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would install paru (sudo pacman -S paru)"
        AUR_HELPER="paru"
        return 0
    fi

    if sudo pacman -S --needed --noconfirm paru; then
        AUR_HELPER="paru"
        success "paru installed successfully"
        return 0
    fi

    warning "Couldn't install paru from the repos, building yay from the AUR instead..."
    sudo pacman -S --needed --noconfirm git base-devel
    local tmp_dir
    tmp_dir=$(mktemp -d)
    git clone https://aur.archlinux.org/yay.git "$tmp_dir/yay"
    (cd "$tmp_dir/yay" && makepkg -si --noconfirm)
    rm -rf "$tmp_dir"

    AUR_HELPER="yay"
    success "yay installed successfully"
}

# Check for AUR helper
log "Checking for AUR helper..."
if ! detect_aur_helper; then
    warning "No AUR helper found"
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would prompt to install the paru AUR helper"
        AUR_HELPER="paru"
    else
        read -p "$(echo -e "${YELLOW}Install the paru AUR helper? [Y/n]:${NC} ")" -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Nn]$ ]]; then
            install_aur_helper
        else
            error "An AUR helper is required for this installation"
        fi
    fi
fi

# Enable multilib repository (required for Steam, lib32-* gaming packages).
# CachyOS turns it on during install, so this is normally a no-op.
log "Checking multilib repository..."
if grep -q "^\[multilib\]" /etc/pacman.conf; then
    log "Multilib already enabled"
else
    log "Enabling multilib repository..."
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would enable [multilib] in /etc/pacman.conf"
    else
        # Uncomment the [multilib] block (header + the next Include line)
        sudo sed -i '/^#\[multilib\]/,/^#Include = \/etc\/pacman.d\/mirrorlist/ s/^#//' /etc/pacman.conf
        if grep -q "^\[multilib\]" /etc/pacman.conf; then
            success "Multilib enabled"
        else
            warning "Could not auto-enable multilib. Edit /etc/pacman.conf manually."
        fi
    fi
fi

# Update system (after enabling multilib so the new repo is picked up)
log "Updating system packages..."
run_sudo pacman -Syu --noconfirm

# List what the repos have now, so missing packages can be skipped below
load_repo_index

# CPU microcode (assume AMD given the 9070 XT context; install both is safe — only
# the correct one will load, and the unused one is tiny).
log "Installing CPU microcode..."
if grep -q "AuthenticAMD" /proc/cpuinfo 2>/dev/null; then
    pacman_install amd-ucode || warning "amd-ucode installation failed"
elif grep -q "GenuineIntel" /proc/cpuinfo 2>/dev/null; then
    pacman_install intel-ucode || warning "intel-ucode installation failed"
fi

# AMD GPU drivers (Mesa + Vulkan-Radeon, both 64-bit and 32-bit for Steam/Proton).
# RDNA 4 (RX 9070/9070 XT) needs Mesa >= 25.0 and kernel >= 6.13 to work well;
# CachyOS ships newer than both. Its hardware detection (chwd) usually installed
# these already, in which case --needed makes this a no-op.
# libva-mesa-driver/mesa-vdpau are gone: VA-API is part of the mesa package now,
# and Mesa 25.3 dropped VDPAU entirely.
log "Installing AMD GPU drivers (Mesa + Vulkan, 64-bit and 32-bit)..."
pacman_install \
    mesa \
    lib32-mesa \
    vulkan-radeon \
    lib32-vulkan-radeon \
    vulkan-icd-loader \
    lib32-vulkan-icd-loader

# Install core dependencies first
# (libnotify provides notify-send, which several scripts in ~/scripts use)
log "Installing core system dependencies..."
pacman_install \
    xdg-desktop-portal-gtk \
    xdg-utils \
    qt6ct \
    qt5ct \
    libnotify

# Install polkit agents
log "Installing polkit authentication agents..."
pacman_install polkit polkit-gnome polkit-kde-agent lxqt-policykit || warning "Some polkit agents not available"

# Install niri and what it needs around it:
#   xwayland-satellite      - X11 apps (Steam and most games); niri starts it on demand
#   xdg-desktop-portal-gnome - screen sharing (niri's portal config prefers it)
#   gnome-keyring           - the secrets portal from the same config
#   swaybg                  - wallpaper (replaces hyprpaper)
#   hyprlock                - lock screen; works on niri and uses config/hypr/hyprlock.conf
log "Installing niri..."
pacman_install \
    niri \
    xwayland-satellite \
    xdg-desktop-portal-gnome \
    gnome-keyring \
    swaybg \
    hyprlock

# Install window manager and desktop essentials
log "Installing window manager essentials..."
pacman_install \
    waybar \
    wofi \
    kitty \
    thunar \
    mako \
    pavucontrol \
    brightnessctl \
    playerctl \
    grim \
    slurp \
    wl-clipboard

# Install audio system
log "Installing audio system..."
pacman_install \
    pipewire \
    pipewire-alsa \
    pipewire-pulse \
    wireplumber \
    easyeffects

# pipewire-jack conflicts with jack2. If jack2 is already installed, pacman
# --noconfirm answers "no" to removing it and the install fails, so skip it then.
if pacman -Qq jack2 &> /dev/null; then
    warning "jack2 is installed, so pipewire-jack was skipped. To switch, run: sudo pacman -S pipewire-jack (and allow it to remove jack2)"
else
    pacman_install pipewire-jack || warning "pipewire-jack installation failed"
fi

# Install development and system tools
# (Arch merged powerline-common into the powerline package)
log "Installing development and system tools..."
pacman_install \
    neovim \
    git \
    curl \
    wget \
    fastfetch \
    htop \
    tree \
    unzip \
    zip \
    udiskie \
    powerline \
    jq

# Install media and screenshot tools
log "Installing media and screenshot tools..."
pacman_install cava || warning "cava installation failed"

# Install satty (AUR)
log "Installing satty screenshot editor..."
aur_install satty || warning "satty installation failed"

# Install clipboard manager (AUR)
log "Installing clipse clipboard manager..."
aur_install clipse || warning "clipse installation failed"

# Install fonts
log "Installing fonts..."
pacman_install \
    ttf-jetbrains-mono \
    ttf-jetbrains-mono-nerd \
    noto-fonts \
    noto-fonts-cjk \
    noto-fonts-emoji \
    ttf-font-awesome \
    ttf-liberation \
    ttf-roboto \
    powerline-fonts

# Install themes and appearance tools
log "Installing themes and Qt styling..."
# gnome-themes-extra brings Adwaita-dark (the safe always-present fallback).
# arc-gtk-theme is in extra; arc-icon-theme is AUR only.
# kvantum + the Adwaita-Qt ports let Qt apps (pavucontrol, OBS, etc.) follow a dark style.
pacman_install \
    gnome-themes-extra \
    arc-gtk-theme \
    papirus-icon-theme \
    kvantum \
    kvantum-qt5 \
    qt5ct \
    qt6ct
# arc-icon-theme is only in the AUR — install it there
aur_install arc-icon-theme || warning "arc-icon-theme (AUR) failed; Papirus will be used as fallback"
# adwaita-qt5/adwaita-qt6 (the Adwaita-Dark style your qt5ct/qt6ct configs use)
# were dropped from the Arch repos and only exist in the AUR now
aur_install adwaita-qt5 adwaita-qt6 || warning "adwaita-qt (AUR) failed; Qt apps will use the Fusion style instead"

# Install flatpak and add Flathub
log "Setting up Flatpak..."
pacman_install flatpak
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would add Flathub repository"
else
    flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
fi

# Install applications referenced in startup config
log "Installing applications from startup config..."

# Steam (gaming) — installed from multilib. Native is strongly preferred over
# Flatpak for gamescope, MangoHud overlay, and anti-cheat compatibility.
log "Installing Steam..."
pacman_install steam || warning "Steam installation failed (is multilib enabled?)"

# CachyOS gaming meta package: Proton-CachyOS, Wine, protontricks, winetricks and
# the 32-bit libraries games need. gamescope and gamemode are what
# ~/scripts/steamstart.sh runs (gamemoderun gamescope ...).
log "Installing gaming packages..."
pacman_install cachyos-gaming-meta gamescope gamemode lib32-gamemode || warning "Gaming packages installation failed"

# Spotify (AUR or Flatpak)
log "Installing Spotify..."
aur_install spotify || {
    warning "Spotify AUR failed, trying Flatpak..."
    flatpak_install flathub com.spotify.Client || warning "Spotify installation failed"
}

# Discord
log "Installing Discord..."
pacman_install discord || {
    warning "Discord not in repos, trying Flatpak..."
    flatpak_install flathub com.discordapp.Discord || warning "Discord installation failed"
}

# Chromium browser
log "Installing Chromium browser..."
pacman_install chromium || warning "Chromium installation failed"

# CoreCtrl for GPU management
pacman_install corectrl || warning "CoreCtrl not available"

# OpenRGB
log "Installing OpenRGB..."
pacman_install openrgb || {
    flatpak_install flathub org.openrgb.OpenRGB || warning "OpenRGB installation failed"
}

# Sunshine game streaming (AUR)
aur_install sunshine || warning "Sunshine not available"

# Vorta backup
flatpak_install flathub com.borgbase.Vorta || warning "Vorta flatpak install failed"

# ============================================
# DaVinci Resolve Installation (Optional)
# ============================================
# The free version of DaVinci Resolve is prebuilt in the CachyOS repo, so it
# installs like any other package and brings its own dependencies. The manual
# route below (dependencies + a helper for Blackmagic's .run installer) is only
# used if that fails. It's also the way to install DaVinci Resolve Studio.
INSTALL_DAVINCI=false
DAVINCI_FROM_REPO=false

davinci_manual_setup() {
    # Install core DaVinci Resolve dependencies
    log "Installing DaVinci Resolve system dependencies..."
    local davinci_deps=(
        libxcrypt-compat
        curl
        mesa
        glu
        apr
        apr-util
        opencl-headers
        alsa-lib
        alsa-plugins
        libxcomposite
        libxcursor
        libxi
        libxinerama
        libxrandr
        libxrender
        libxtst
        libxscrnsaver
        libxkbcommon
        libxkbcommon-x11
        nspr
        nss
        fuse2
    )
    # An OpenCL ICD loader, unless there already is one: ocl-icd and
    # opencl-icd-loader conflict, and cachyos-gaming-meta installs the latter
    if ! pacman -Qq ocl-icd &> /dev/null && ! pacman -Qq opencl-icd-loader &> /dev/null; then
        davinci_deps+=(ocl-icd)
    fi
    pacman_install "${davinci_deps[@]}" || warning "Some DaVinci Resolve dependencies failed to install"

    # Ask user if they want to download and install DaVinci Resolve
    echo
    log "DaVinci Resolve dependencies are installed."
    echo -e "${YELLOW}NOTE:${NC} DaVinci Resolve must be downloaded manually from Blackmagic's website"
    echo -e "      due to licensing requirements."
    echo
    read -p "$(echo -e "${YELLOW}Would you like instructions on installing DaVinci Resolve? [Y/n]:${NC} ")" -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Nn]$ ]]; then
        echo
        log "=== DaVinci Resolve Installation Instructions ==="
        echo
        echo "Option 1: Install from the CachyOS repo (recommended, prebuilt)"
        echo -e "   ${GREEN}sudo pacman -S davinci-resolve${NC}"
        echo "   (For DaVinci Resolve Studio: $AUR_HELPER -S davinci-resolve-studio)"
        echo
        echo "Option 2: Manual installation"
        echo "1. Download DaVinci Resolve from:"
        echo -e "   ${BLUE}https://www.blackmagicdesign.com/products/davinciresolve${NC}"
        echo
        echo "2. Extract the downloaded .zip file"
        echo
        echo "3. Run the installer with:"
        echo -e "   ${GREEN}cd ~/Downloads/DaVinci_Resolve_*_Linux${NC}"
        echo -e "   ${GREEN}sudo SKIP_PACKAGE_CHECK=1 ./DaVinci_Resolve_*_Linux.run${NC}"
        echo
        echo "4. After installation, fix library conflicts:"
        echo -e "   ${GREEN}cd /opt/resolve/libs${NC}"
        echo -e "   ${GREEN}sudo mkdir -p disabled-libraries${NC}"
        echo -e "   ${GREEN}sudo mv libglib* disabled-libraries/${NC}"
        echo -e "   ${GREEN}sudo mv libgio* disabled-libraries/${NC}"
        echo -e "   ${GREEN}sudo mv libgmodule* disabled-libraries/${NC}"
        echo
        echo "5. Launch DaVinci Resolve from your application menu"
        echo
        
        # Create a helper script for DaVinci Resolve installation
        log "Creating DaVinci Resolve installer helper script..."
        cat > "$HOME/install-davinci-resolve.sh" << 'DAVINCI_SCRIPT'
#!/bin/bash
# DaVinci Resolve Installation Helper Script for CachyOS / Arch Linux
# Run this after downloading DaVinci Resolve from Blackmagic's website

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}=== DaVinci Resolve Installation Helper ===${NC}"
echo

# Check for AUR helper
if command -v yay &> /dev/null; then
    AUR_HELPER="yay"
elif command -v paru &> /dev/null; then
    AUR_HELPER="paru"
else
    AUR_HELPER=""
fi

if [[ -n "$AUR_HELPER" ]]; then
    echo -e "${YELLOW}AUR helper detected: $AUR_HELPER${NC}"
    read -p "Install DaVinci Resolve via AUR? (recommended) [Y/n]: " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Nn]$ ]]; then
        echo -e "${BLUE}Installing via AUR...${NC}"
        $AUR_HELPER -S davinci-resolve
        echo -e "${GREEN}=== Installation Complete ===${NC}"
        exit 0
    fi
fi

# Manual installation
echo -e "${BLUE}Proceeding with manual installation...${NC}"

# Find the DaVinci Resolve installer
RESOLVE_ZIP=$(find ~/Downloads -maxdepth 1 -name "DaVinci_Resolve_*.zip" -type f 2>/dev/null | head -1)

if [[ -z "$RESOLVE_ZIP" ]]; then
    echo -e "${RED}Error: No DaVinci Resolve .zip file found in ~/Downloads${NC}"
    echo "Please download DaVinci Resolve from:"
    echo "https://www.blackmagicdesign.com/products/davinciresolve"
    exit 1
fi

echo -e "${GREEN}Found: $RESOLVE_ZIP${NC}"
echo

# Extract
echo -e "${BLUE}Extracting...${NC}"
cd ~/Downloads
unzip -o "$RESOLVE_ZIP"

# Find the .run file
RESOLVE_RUN=$(find ~/Downloads -maxdepth 2 -name "DaVinci_Resolve_*.run" -type f 2>/dev/null | head -1)

if [[ -z "$RESOLVE_RUN" ]]; then
    echo -e "${RED}Error: Could not find .run installer${NC}"
    exit 1
fi

echo -e "${GREEN}Found installer: $RESOLVE_RUN${NC}"
echo

# Make executable and run
chmod +x "$RESOLVE_RUN"
echo -e "${BLUE}Running installer (requires sudo)...${NC}"
sudo SKIP_PACKAGE_CHECK=1 "$RESOLVE_RUN"

# Post-installation fix
echo
echo -e "${BLUE}Applying post-installation fixes...${NC}"
if [[ -d /opt/resolve/libs ]]; then
    cd /opt/resolve/libs
    sudo mkdir -p disabled-libraries
    sudo mv libglib* disabled-libraries/ 2>/dev/null || true
    sudo mv libgio* disabled-libraries/ 2>/dev/null || true
    sudo mv libgmodule* disabled-libraries/ 2>/dev/null || true
    echo -e "${GREEN}Library fixes applied${NC}"
else
    echo -e "${YELLOW}Warning: /opt/resolve/libs not found - installation may have failed${NC}"
fi

echo
echo -e "${GREEN}=== Installation Complete ===${NC}"
echo "You can now launch DaVinci Resolve from your application menu."
DAVINCI_SCRIPT
        chmod +x "$HOME/install-davinci-resolve.sh"
        success "Helper script created: ~/install-davinci-resolve.sh"
        echo "       Run it after downloading DaVinci Resolve!"
    fi
}

if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would prompt to install DaVinci Resolve"
    dry_run_msg "If accepted, would install:"
    dry_run_msg "  - davinci-resolve from the CachyOS repo (about 3 GB)"
    dry_run_msg "  - AMD: rocm-opencl-runtime, rocm-hip-runtime (if AMD GPU detected)"
    dry_run_msg "  - Intel: intel-compute-runtime (if Intel GPU detected)"
    dry_run_msg "  - ffmpeg"
    dry_run_msg "  - Only if the repo package fails: manual-install dependencies + helper script"
else
    echo
    read -p "$(echo -e "${YELLOW}Do you want to install DaVinci Resolve (free version, about 3 GB)? [y/N]:${NC} ")" -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        INSTALL_DAVINCI=true
    fi
fi

if [[ "$INSTALL_DAVINCI" == true ]]; then
    log "Installing DaVinci Resolve from the CachyOS repo..."
    if pacman_install davinci-resolve; then
        DAVINCI_FROM_REPO=true
        success "DaVinci Resolve installed"
    else
        warning "Couldn't install DaVinci Resolve from the repo, setting up the manual install instead"
    fi

    # Detect GPU type and install appropriate drivers/OpenCL
    log "Detecting GPU for DaVinci Resolve..."

    if lspci | grep -i "amd\|radeon" &>/dev/null; then
        log "AMD GPU detected - installing ROCm OpenCL support..."

        # AMD ROCm for OpenCL support (in the extra repo; paru/yay install it from there)
        aur_install rocm-opencl-runtime rocm-hip-runtime \
            || warning "ROCm OpenCL installation failed - DaVinci Resolve may not work optimally with AMD"

    elif lspci | grep -i "intel.*graphics" &>/dev/null; then
        log "Intel GPU detected - installing Intel OpenCL support..."
        pacman_install intel-compute-runtime \
            || warning "Intel OpenCL installation failed"

        warning "Intel GPU support in DaVinci Resolve is very limited"
    fi

    # Multimedia codecs (useful for video editing)
    log "Installing multimedia codecs for video editing..."
    pacman_install ffmpeg || warning "FFmpeg installation failed"

    if [[ "$DAVINCI_FROM_REPO" != true ]]; then
        davinci_manual_setup
    fi
fi

# Optional: Install additional useful packages
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would prompt for additional development packages (code, gimp, vlc, etc.)"
else
    read -p "$(echo -e "${YELLOW}Do you want to install additional development packages? (code, gimp, vlc, etc.) [y/N]:${NC} ")" -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        log "Installing additional packages..."
        
        # Install via pacman
        pacman_install \
            gimp \
            vlc \
            libreoffice-fresh \
            thunderbird \
            transmission-gtk \
            obs-studio \
            blender \
            || warning "Some additional packages failed to install"

        # Install VS Code (AUR)
        log "Installing Visual Studio Code..."
        aur_install visual-studio-code-bin || warning "VS Code installation failed"
    fi
fi

# ============================================
# Config and dotfiles installation
# ============================================

# Create config directories if they don't exist
log "Creating config directories..."
run mkdir -p ~/.config
run mkdir -p ~/.local/share

# Backup existing configs (if any)
BACKUP_DIR="$HOME/.config_backup_$(date +%Y%m%d_%H%M%S)"

# Get list of config directories to copy
CONFIG_DIRS=($(ls -1 "$SCRIPT_DIR/config" | grep -v "ok.txt"))

if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would backup and replace the following configs:"
    for dir in "${CONFIG_DIRS[@]}"; do
        if [[ -d "$SCRIPT_DIR/config/$dir" ]]; then
            echo -e "    ${CYAN}-${NC} $dir"
        fi
    done
else
    for dir in "${CONFIG_DIRS[@]}"; do
        if [[ -d "$HOME/.config/$dir" ]]; then
            log "Backing up existing $dir config..."
            mkdir -p "$BACKUP_DIR"
            mv "$HOME/.config/$dir" "$BACKUP_DIR/"
        fi
    done

    # Copy config files
    log "Copying configuration files..."
    for dir in "${CONFIG_DIRS[@]}"; do
        if [[ -d "$SCRIPT_DIR/config/$dir" ]]; then
            log "Installing $dir configuration..."
            cp -r "$SCRIPT_DIR/config/$dir" "$HOME/.config/"
            success "$dir config installed"
        fi
    done
fi

# Copy scripts folder to home directory
log "Installing scripts to home directory..."
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would copy scripts folder to ~/scripts"
else
    if [[ -d "$HOME/scripts" ]]; then
        log "Backing up existing scripts folder..."
        mv "$HOME/scripts" "$HOME/scripts_backup_$(date +%Y%m%d_%H%M%S)"
    fi
    cp -r "$SCRIPT_DIR/scripts" "$HOME/"
    success "Scripts installed to ~/scripts"
fi

# Set proper permissions
log "Setting proper permissions..."
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would set executable permissions on shell scripts"
else
    chmod +x "$HOME/.config/waybar/mediaplayer.sh" 2>/dev/null || true
    find "$HOME/.config" -name "*.sh" -exec chmod +x {} \; 2>/dev/null || true
    find "$HOME/scripts" -name "*.sh" -exec chmod +x {} \; 2>/dev/null || true
fi

# Enable and start required services
log "Enabling required services..."
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would enable pipewire, pipewire-pulse, wireplumber services"
else
    systemctl --user enable --now pipewire pipewire-pulse wireplumber 2>/dev/null || true
fi

# Set up environment variables
log "Setting up environment variables..."
ENV_FILE="$HOME/.profile"
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would add niri session environment variables to ~/.profile"
else
    # XDG_CURRENT_DESKTOP has to say niri: xdg-desktop-portal uses it to pick
    # niri's portal config, and screen sharing breaks if it says Hyprland.
    if ! grep -q "QT_QPA_PLATFORMTHEME" "$ENV_FILE" 2>/dev/null; then
        cat >> "$ENV_FILE" << 'EOF'

# niri session environment variables
export QT_QPA_PLATFORMTHEME=qt6ct
export QT_STYLE_OVERRIDE=Adwaita-Dark
export XCURSOR_SIZE=24
export XDG_CURRENT_DESKTOP=niri
export XDG_SESSION_TYPE=wayland
export XDG_SESSION_DESKTOP=niri
# Dark-mode fallback: GTK respects this if settings.ini / dconf are ignored
export GTK_THEME=Arc-Dark
EOF
    elif grep -q "XDG_CURRENT_DESKTOP=Hyprland" "$ENV_FILE"; then
        warning "~/.profile still sets XDG_CURRENT_DESKTOP=Hyprland; change it (and XDG_SESSION_DESKTOP) to niri, or screen sharing won't work"
    fi
fi

# ============================================
# Dark mode for GTK + Qt apps + Thunar default
# ============================================
# This section makes sure Thunar, pavucontrol, OBS, GIMP, and other GTK/Qt apps
# all open in dark mode. There are four places dark mode needs to be set:
#   1. ~/.config/gtk-3.0/settings.ini       — GTK3 apps (Thunar, etc.)
#   2. ~/.config/gtk-4.0/settings.ini       — GTK4 apps
#   3. ~/.gtkrc-2.0                         — legacy GTK2 apps (GIMP 2.10 etc.)
#   4. ~/.config/qt[5|6]ct/qt[5|6]ct.conf   — Qt apps (pavucontrol, OBS Qt UI)
#   5. dconf / gsettings color-scheme       — for the xdg-desktop-portal dark-mode
#                                             query (Firefox, modern GTK4 apps)
#
# gsettings is intentionally NOT called from this install script because no D-Bus
# session is running yet (the install runs in a TTY before niri starts).
# Instead we write the equivalent values to the dconf database directly, which
# gsettings reads from on first user session.

log "Configuring dark mode for GTK and Qt applications..."
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would write GTK 2/3/4 dark theme settings"
    dry_run_msg "Would write qt5ct/qt6ct dark theme configuration"
    dry_run_msg "Would set color-scheme=prefer-dark via dconf for the portal"
    dry_run_msg "Would set Thunar as default file manager via xdg-mime"
else
    mkdir -p "$HOME/.config/gtk-3.0"
    mkdir -p "$HOME/.config/gtk-4.0"
    mkdir -p "$HOME/.config/qt5ct"
    mkdir -p "$HOME/.config/qt6ct"
    mkdir -p "$HOME/.config/Thunar"
    mkdir -p "$HOME/.config/xfce4/xfconf/xfce-perchannel-xml"
    mkdir -p "$HOME/.config/dconf"

    # --- GTK 3 ---
    cat > "$HOME/.config/gtk-3.0/settings.ini" << 'EOF'
[Settings]
gtk-application-prefer-dark-theme=1
gtk-theme-name=Arc-Dark
gtk-icon-theme-name=Arc
gtk-font-name=Sans 10
gtk-cursor-theme-name=Adwaita
gtk-cursor-theme-size=24
gtk-toolbar-style=GTK_TOOLBAR_BOTH_HORIZ
gtk-toolbar-icon-size=GTK_ICON_SIZE_SMALL_TOOLBAR
gtk-button-images=0
gtk-menu-images=0
gtk-enable-event-sounds=0
gtk-enable-input-feedback-sounds=0
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=rgb
EOF

    # --- GTK 4 ---
    # GTK4 mostly ignores gtk-theme-name (libadwaita does its own thing) but it
    # DOES honor the color-scheme prefer-dark setting via the portal — so the
    # dconf write further down is what actually makes GTK4 apps dark.
    cat > "$HOME/.config/gtk-4.0/settings.ini" << 'EOF'
[Settings]
gtk-application-prefer-dark-theme=1
gtk-theme-name=Arc-Dark
gtk-icon-theme-name=Arc
gtk-font-name=Sans 10
gtk-cursor-theme-name=Adwaita
gtk-cursor-theme-size=24
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=rgb
EOF

    # --- GTK 2 ---
    cat > "$HOME/.gtkrc-2.0" << 'EOF'
gtk-theme-name="Arc-Dark"
gtk-icon-theme-name="Arc"
gtk-font-name="Sans 10"
gtk-cursor-theme-name="Adwaita"
gtk-cursor-theme-size=24
gtk-toolbar-style=GTK_TOOLBAR_BOTH_HORIZ
gtk-toolbar-icon-size=GTK_ICON_SIZE_SMALL_TOOLBAR
gtk-button-images=0
gtk-menu-images=0
gtk-enable-event-sounds=0
gtk-enable-input-feedback-sounds=0
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle="hintslight"
gtk-xft-rgba="rgb"
EOF

    # --- Qt 5 (qt5ct) ---
    # `style = Adwaita-Dark` makes Qt5 apps adopt the GTK dark palette.
    cat > "$HOME/.config/qt5ct/qt5ct.conf" << 'EOF'
[Appearance]
style=Adwaita-Dark
icon_theme=Arc
standard_dialogs=default
color_scheme_path=/usr/share/qt5ct/colors/darker.conf
custom_palette=false

[Fonts]
fixed=@Variant(\0\0\0@\0\0\0\x14\0J\0\x65\0t\0\x42\0r\0\x61\0i\0n\0s\0 \0M\0o\0n\0o@$\0\0\0\0\0\0\xff\xff\xff\xff\x5\x1\0\x32\x10)
general=@Variant(\0\0\0@\0\0\0\b\0S\0\x61\0n\0s@$\0\0\0\0\0\0\xff\xff\xff\xff\x5\x1\0\x32\x10)

[Interface]
activate_item_on_single_click=1
dialog_buttons_have_icons=1
gui_effects=@Invalid()
keyboard_scheme=2
menus_have_icons=true
show_shortcuts_in_context_menus=true
stylesheets=@Invalid()
toolbutton_style=4
underline_shortcut=1
wheel_scroll_lines=3
EOF

    # --- Qt 6 (qt6ct) ---
    cat > "$HOME/.config/qt6ct/qt6ct.conf" << 'EOF'
[Appearance]
style=Adwaita-Dark
icon_theme=Arc
standard_dialogs=default
color_scheme_path=/usr/share/qt6ct/colors/darker.conf
custom_palette=false

[Interface]
activate_item_on_single_click=1
dialog_buttons_have_icons=1
gui_effects=@Invalid()
keyboard_scheme=2
menus_have_icons=true
show_shortcuts_in_context_menus=true
stylesheets=@Invalid()
toolbutton_style=4
underline_shortcut=1
wheel_scroll_lines=3
EOF

    # --- xfconf (xsettings channel) for Thunar / Xfce-derived apps ---
    cat > "$HOME/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="Arc-Dark"/>
    <property name="IconThemeName" type="string" value="Arc"/>
    <property name="EnableEventSounds" type="bool" value="false"/>
    <property name="EnableInputFeedbackSounds" type="bool" value="false"/>
  </property>
  <property name="Gtk" type="empty">
    <property name="CursorThemeName" type="string" value="Adwaita"/>
    <property name="CursorThemeSize" type="int" value="24"/>
    <property name="FontName" type="string" value="Sans 10"/>
    <property name="ApplicationPreferDarkTheme" type="bool" value="true"/>
  </property>
  <property name="Xft" type="empty">
    <property name="Antialias" type="int" value="1"/>
    <property name="Hinting" type="int" value="1"/>
    <property name="HintStyle" type="string" value="hintslight"/>
    <property name="RGBA" type="string" value="rgb"/>
  </property>
</channel>
EOF

    # --- dconf direct write: color-scheme=prefer-dark ---
    # This is what xdg-desktop-portal-gtk hands to Firefox, GNOME apps, and
    # GTK4/libadwaita apps when they query "is the system in dark mode?".
    # We write it as a user-dconf override that takes effect on next login.
    mkdir -p "$HOME/.config/dconf"
    # Try to use dconf to write directly. If dbus isn't running, queue a
    # one-shot user systemd service to apply it on first login.
    if command -v dconf &>/dev/null && [[ -n "$DBUS_SESSION_BUS_ADDRESS" ]]; then
        dconf write /org/gnome/desktop/interface/color-scheme "'prefer-dark'" 2>/dev/null || true
        dconf write /org/gnome/desktop/interface/gtk-theme "'Arc-Dark'" 2>/dev/null || true
        dconf write /org/gnome/desktop/interface/icon-theme "'Arc'" 2>/dev/null || true
        dconf write /org/gnome/desktop/interface/cursor-theme "'Adwaita'" 2>/dev/null || true
    else
        # No D-Bus during install: the niri config (config/niri/config.kdl) runs
        # the same four gsettings commands at every login, so nothing to queue here
        log "Dark mode will be applied by niri at login (spawn-sh-at-startup gsettings ...)"
    fi

    # --- Set Thunar as default file manager ---
    xdg-mime default thunar.desktop inode/directory 2>/dev/null || true
    xdg-mime default thunar.desktop application/x-directory 2>/dev/null || true

    if [[ ! -f "$HOME/.config/mimeapps.list" ]]; then
        cat > "$HOME/.config/mimeapps.list" << 'EOF'
[Default Applications]
inode/directory=thunar.desktop
application/x-directory=thunar.desktop
EOF
    else
        if ! grep -q "inode/directory=thunar.desktop" "$HOME/.config/mimeapps.list"; then
            if grep -q "\[Default Applications\]" "$HOME/.config/mimeapps.list"; then
                sed -i '/\[Default Applications\]/a inode/directory=thunar.desktop' "$HOME/.config/mimeapps.list"
            else
                printf '\n[Default Applications]\ninode/directory=thunar.desktop\n' >> "$HOME/.config/mimeapps.list"
            fi
        fi
    fi

    success "Dark mode configured for GTK 2/3/4 and Qt 5/6; Thunar set as default file manager"
fi

# Install Neovim plugins (if lazy.nvim is used)
if [[ -f "$HOME/.config/nvim/init.lua" ]]; then
    log "Setting up Neovim..."
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would run nvim headlessly to install plugins"
    else
        nvim --headless +qall 2>/dev/null || true
    fi
fi

# Add scripts to PATH if not already there
# (fish is handled further down; grep for the literal line so re-runs don't add it twice)
log "Setting up scripts PATH..."
SCRIPTS_PATH_LINE='export PATH="$HOME/scripts:$PATH"'
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would add ~/scripts to PATH in .bashrc and .zshrc"
else
    if ! grep -qF "$SCRIPTS_PATH_LINE" "$HOME/.bashrc" 2>/dev/null; then
        echo "$SCRIPTS_PATH_LINE" >> "$HOME/.bashrc"
    fi

    if [[ -f "$HOME/.zshrc" ]] && ! grep -qF "$SCRIPTS_PATH_LINE" "$HOME/.zshrc" 2>/dev/null; then
        echo "$SCRIPTS_PATH_LINE" >> "$HOME/.zshrc"
    fi
fi

# ============================================
# Bash Terminal Configuration (Fastfetch + Powerline)
# ============================================
log "Configuring bash terminal (fastfetch + powerline)..."
if [[ "$DRY_RUN" == true ]]; then
    dry_run_msg "Would configure fastfetch to run on terminal startup"
    dry_run_msg "Would configure powerline for bash prompt"
else
    # Create powerline config directory
    mkdir -p "$HOME/.config/powerline"
    
    # Create powerline config for bash
    cat > "$HOME/.config/powerline/config.json" << 'EOF'
{
    "ext": {
        "shell": {
            "theme": "default_leftonly",
            "colorscheme": "default"
        }
    }
}
EOF

    # Add fastfetch and powerline to .bashrc if not already present
    if ! grep -q "# Powerline configuration" "$HOME/.bashrc" 2>/dev/null; then
        cat >> "$HOME/.bashrc" << 'EOF'

# ============================================
# Powerline configuration
# ============================================
if command -v powerline-daemon &> /dev/null; then
    powerline-daemon -q
    POWERLINE_BASH_CONTINUATION=1
    POWERLINE_BASH_SELECT=1
    if [[ -f /usr/share/powerline/bindings/bash/powerline.sh ]]; then
        source /usr/share/powerline/bindings/bash/powerline.sh
    fi
fi

# ============================================
# Fastfetch on terminal startup
# ============================================
if command -v fastfetch &> /dev/null; then
    # Only run in interactive shells and not in subshells/scripts
    if [[ $- == *i* ]] && [[ -z "$FASTFETCH_RAN" ]]; then
        export FASTFETCH_RAN=1
        fastfetch
    fi
fi
EOF
        success "Bash configured with powerline and fastfetch"
    else
        warning "Powerline configuration already exists in .bashrc"
    fi
fi

# ============================================
# Fish Terminal Configuration (CachyOS's default shell)
# ============================================
# CachyOS sets your login shell to fish, and fish never reads ~/.bashrc or
# ~/.profile, so without this ~/scripts wouldn't be on PATH in your terminals
# and you'd get fish's prompt instead of Powerline. fastfetch needs nothing
# here: CachyOS's fish config already runs it as the greeting, using your
# ~/.config/fastfetch/config.jsonc.
LOGIN_SHELL="$(getent passwd "$USER" | cut -d: -f7)"
FISH_SNIPPET="$HOME/.config/fish/conf.d/vxa-dots.fish"

if command -v fish &> /dev/null; then
    log "Configuring fish terminal (~/scripts on PATH + powerline)..."
    if [[ "$DRY_RUN" == true ]]; then
        dry_run_msg "Would write $FISH_SNIPPET"
    else
        mkdir -p "$(dirname "$FISH_SNIPPET")"
        cat > "$FISH_SNIPPET" << 'EOF'
# Added by dva-cachyos-install.sh (vxa dots). Delete this file to undo.

# ~/scripts on PATH (bash gets this from ~/.bashrc)
fish_add_path -g $HOME/scripts

# The same session variables the installer puts in ~/.profile. niri-session
# starts niri through your login shell, so with fish these are what niri gets.
if status is-login
    set -gx QT_QPA_PLATFORMTHEME qt6ct
    set -gx QT_STYLE_OVERRIDE Adwaita-Dark
    set -gx XCURSOR_SIZE 24
    set -gx XDG_CURRENT_DESKTOP niri
    set -gx XDG_SESSION_TYPE wayland
    set -gx XDG_SESSION_DESKTOP niri
    set -gx GTK_THEME Arc-Dark
end

# Powerline prompt, same as the bash setup
if status is-interactive; and test -f /usr/share/powerline/bindings/fish/powerline-setup.fish
    # powerline-setup reads $fish_key_bindings, which fish only sets later in
    # startup; without this every new terminal prints a "test: Missing argument" error
    set -q fish_key_bindings; or set -g fish_key_bindings fish_default_key_bindings
    command -q powerline-daemon; and powerline-daemon -q
    set -g fish_function_path $fish_function_path /usr/share/powerline/bindings/fish
    powerline-setup
end
EOF
        success "Fish configured: $FISH_SNIPPET"
    fi
fi

# Create Pictures/Screenshots directory (referenced in keybind)
run mkdir -p "$HOME/Pictures/Screenshots"

# niri ships its own login-screen entry (/usr/share/wayland-sessions/niri.desktop),
# so unlike the Hyprland script there's no session file to create here.
# Check the config once niri is installed (no running niri needed)
if [[ "$DRY_RUN" != true ]] && command -v niri &> /dev/null; then
    log "Checking the niri config..."
    niri validate -c "$HOME/.config/niri/config.kdl" || warning "niri reports a problem in ~/.config/niri/config.kdl (see above)"
fi

# Final setup instructions
echo
if [[ "$DRY_RUN" == true ]]; then
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}    DRY RUN COMPLETE${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo
    log "No changes were made. Run without --dry-run to install."
    echo
    log "Summary of what would be installed:"
    echo -e "  ${CYAN}•${NC} niri (with xwayland-satellite, portals, swaybg, hyprlock)"
    echo -e "  ${CYAN}•${NC} Waybar, Wofi, Kitty, Thunar, Mako"
    echo -e "  ${CYAN}•${NC} Audio system (PipeWire + EasyEffects)"
    echo -e "  ${CYAN}•${NC} Screenshot tools (Grim + Slurp + Satty)"
    echo -e "  ${CYAN}•${NC} Clipboard manager (Clipse)"
    echo -e "  ${CYAN}•${NC} Audio visualizer (Cava)"
    echo -e "  ${CYAN}•${NC} Thunar configured with Arc-Dark theme + set as default"
    echo -e "  ${CYAN}•${NC} Bash terminal with Powerline prompt + Fastfetch on startup"
    echo -e "  ${CYAN}•${NC} Fish terminal (CachyOS default) with ~/scripts on PATH + Powerline prompt"
    echo -e "  ${CYAN}•${NC} DaVinci Resolve from the CachyOS repo + GPU OpenCL ${YELLOW}(optional)${NC}"
    echo -e "  ${CYAN}•${NC} Fonts and themes"
    echo -e "  ${CYAN}•${NC} Applications (Steam, Spotify, Discord, etc.)"
    echo -e "  ${CYAN}•${NC} Gaming packages (cachyos-gaming-meta, gamescope, gamemode)"
    echo -e "  ${CYAN}•${NC} All configuration files from ./config"
    echo -e "  ${CYAN}•${NC} Scripts folder to ~/scripts"
    if [[ ${#SKIPPED_PKGS[@]} -gt 0 ]]; then
        echo
        warning "Not found in the repos (would be skipped): ${SKIPPED_PKGS[*]}"
    fi
else
    success "Installation completed successfully!"
    echo
    log "Setup complete! Here's what was installed:"
    echo -e "  ${GREEN}✓${NC} niri (with xwayland-satellite, portals, swaybg, hyprlock)"
    echo -e "  ${GREEN}✓${NC} Waybar status bar with custom configuration"
    echo -e "  ${GREEN}✓${NC} Kitty terminal with custom theme"
    echo -e "  ${GREEN}✓${NC} Wofi application launcher"
    echo -e "  ${GREEN}✓${NC} Mako notification daemon"
    echo -e "  ${GREEN}✓${NC} Thunar file manager (Arc-Dark theme, set as default)"
    if [[ "$DAVINCI_FROM_REPO" == true ]]; then
        echo -e "  ${GREEN}✓${NC} DaVinci Resolve (from the CachyOS repo)"
    elif [[ "$INSTALL_DAVINCI" == true ]]; then
        echo -e "  ${GREEN}✓${NC} DaVinci Resolve dependencies installed"
    fi
    echo -e "  ${GREEN}✓${NC} All configuration files"
    echo -e "  ${GREEN}✓${NC} Audio system (PipeWire + EasyEffects)"
    echo -e "  ${GREEN}✓${NC} Screenshot tools (Grim + Slurp + Satty)"
    echo -e "  ${GREEN}✓${NC} Clipboard manager (Clipse)"
    echo -e "  ${GREEN}✓${NC} Audio visualizer (Cava)"
    echo -e "  ${GREEN}✓${NC} Bash terminal (Powerline prompt + Fastfetch on startup)"
    if command -v fish &> /dev/null; then
        echo -e "  ${GREEN}✓${NC} Fish terminal (~/scripts on PATH + Powerline prompt)"
    fi
    echo -e "  ${GREEN}✓${NC} Scripts folder (~scripts)"
    echo -e "  ${GREEN}✓${NC} Fonts and themes"
    echo -e "  ${GREEN}✓${NC} Applications (Steam, Spotify, Discord, etc.)"
    echo -e "  ${GREEN}✓${NC} Gaming packages (cachyos-gaming-meta, gamescope, gamemode)"

    if [[ -d "$BACKUP_DIR" ]]; then
        warning "Your old configs were backed up to: $BACKUP_DIR"
    fi

    if [[ ${#SKIPPED_PKGS[@]} -gt 0 ]]; then
        echo
        warning "These weren't in the repos and were skipped (or installed another way, e.g. Flatpak):"
        echo "  ${SKIPPED_PKGS[*]}"
    fi

    echo
    log "To start using niri:"
    echo "  1. Log out of your current session"
    echo "  2. Select 'Niri' from your display manager (or run niri-session on a TTY)"
    echo "  3. Log in and enjoy!"
    echo
    log "Key bindings:"
    echo "  Super + Return      : Open terminal (kitty)"
    echo "  Super + Space       : Open app launcher (wofi)"
    echo "  Super + F           : Open file manager (thunar)"
    echo "  Super + E           : Open browser (chromium)"
    echo "  Super + V           : Open clipboard manager (clipse)"
    echo "  Super + L           : Lock screen"
    echo "  Super + Q           : Close window"
    echo "  Super + M           : Exit niri (asks to confirm)"
    echo "  Super + Shift + S   : Take screenshot"
    echo "  Super + 1-0         : Switch workspaces"
    echo "  Super + O           : Overview"
    echo "  Super + Shift + /   : niri's list of important hotkeys"
    echo "  Super + N           : Run daily.sh script"
    echo
    log "Check ~/.config/niri/config.kdl for all keybindings"
    log "Scripts are available in ~/scripts and added to PATH"
    echo
    if [[ "$LOGIN_SHELL" == */fish ]]; then
        log "Your login shell is fish (the CachyOS default). It's set up in $FISH_SNIPPET"
        log "  To use bash instead: chsh -s /bin/bash (then log out and back in)"
        echo
    fi
    if [[ "$INSTALL_DAVINCI" == true && "$DAVINCI_FROM_REPO" != true ]]; then
        log "To install DaVinci Resolve, run: ~/install-davinci-resolve.sh"
        log "  (or use: sudo pacman -S davinci-resolve)"
        echo
    fi

    # Easy Anti-Cheat Linux v2 (Fortnite etc.) changes Secure Boot keys and adds
    # a signed kernel with its own boot entry, so it's left for you to run
    log "Easy Anti-Cheat Linux v2 (e.g. Fortnite) isn't set up by this script."
    log "  CachyOS's tool does it: read https://wiki.cachyos.org/configuration/easy_anti_cheat/"
    log "  first (it changes Secure Boot keys), then run: sudo eac-setup"
    echo

    success "Enjoy your new niri setup! 🚀"
fi
