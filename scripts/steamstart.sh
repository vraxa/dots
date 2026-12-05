#!/bin/bash

# Output at the main monitor's 2560x1440 @ 180 Hz (SDR; gamescope only does HDR with --hdr-enabled)
gamemoderun gamescope -W 2560 -H 1440 -r 180 --force-grab-cursor -f -- "$@"
