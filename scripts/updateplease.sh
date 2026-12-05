#!/bin/bash

# System update for CachyOS.
# - Snapshots: CachyOS uses snapper on Btrfs (timeshift can't be installed
#   alongside its snapper support). With snap-pac installed, pacman already takes
#   a snapshot before and after every update, so a manual one is only made
#   without it.
# - GRUB: only regenerated if GRUB is the bootloader. CachyOS defaults to Limine
#   (or systemd-boot), which update their boot entries through pacman hooks.

LOG_FILE="$HOME/update_logger.txt"

clipse -clear

if pacman -Qq snap-pac &> /dev/null; then
    : # snap-pac snapshots the update itself
elif command -v snapper &> /dev/null && sudo snapper list-configs 2> /dev/null | grep -q '^root '; then
    sudo snapper --config root create --cleanup-algorithm number --description "auto-update snapshot"
elif command -v timeshift &> /dev/null; then
    sudo timeshift --create --comments "auto-update snapshot"
fi

if sudo pacman -Syyu --noconfirm > "$LOG_FILE" 2>&1; then
    if [[ -f /boot/grub/grub.cfg ]] && command -v grub-mkconfig &> /dev/null; then
        sudo grub-mkconfig -o /boot/grub/grub.cfg >> "$LOG_FILE" 2>&1
    fi
    notify-send "Trevs Updater" "Update Completed"
else
    notify-send -u critical "Trevs Updater" "Update failed, see $LOG_FILE"
fi
