#!/bin/bash

# Super+Shift+W: go to the VM workspace and start the Windows VM if it isn't
# already running. Hyprland did this with an on-created-empty workspace rule;
# niri has no such hook, so the keybind runs this instead.

niri msg action focus-workspace VM

if ! virsh --connect qemu:///system domstate win11 2>/dev/null | grep -qx running; then
    ~/scripts/bootvm.sh
fi
