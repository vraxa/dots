#!/bin/bash

# Stack Discord under Spotify on the chat workspace (7, vertical monitor) and
# give it about a third of the height. niri version: the old one used hyprctl.
# Runs at login from the niri config and on Super+Shift+D. Needs jq.

windows=$(niri msg --json windows) || exit 1

# Discord's window id, workspace and column (column 0 = floating / not tiled)
read -r id ws col < <(jq -r '
    first(.[] | select((.app_id // "") | test("^discord$"; "i")))
    | "\(.id) \(.workspace_id) \(.layout.pos_in_scrolling_layout[0] // 0)"' <<< "$windows")
[ -n "$id" ] || exit 0

# Spotify's column on the same workspace
spotify_col=$(jq -r --argjson ws "$ws" '
    first(.[] | select(.workspace_id == $ws and ((.app_id // "") | test("^spotify$"; "i"))))
    | .layout.pos_in_scrolling_layout[0] // empty' <<< "$windows")
[ -n "$spotify_col" ] && [ "$col" -ge 1 ] || exit 0

niri msg action focus-window --id "$id"

# Put Discord into Spotify's column (it lands at the bottom), unless it's there already
if [ "$spotify_col" -eq $((col - 1)) ]; then
    niri msg action consume-or-expel-window-left
elif [ "$spotify_col" -eq $((col + 1)) ]; then
    niri msg action consume-or-expel-window-right
fi

# Roughly what Hyprland's "resizeactive 0 -30%" gave: 35% of the screen height
niri msg action set-window-height 35%
