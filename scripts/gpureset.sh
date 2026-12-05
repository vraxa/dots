#!/bin/bash

# Configuration
GPU_ADDRESS="0000:0a:00.0"
GPU_AUDIO_ADDRESS="0000:0a:00.1"
SUSPEND_DURATION=3
DISPLAY_MANAGER_SERVICE="display-manager.service"
LOG_FILE="/var/log/libvirt/qemu_hooks.log"
# Where the CPU governor in use before the VM started is remembered
GOVERNOR_STATE="/run/vfio-cpu-governor"

# Logging function
log() {
    local level="$1" msg="$2"
    local timestamp=$(date +"%Y-%m-%d %H:%M:%S")
    echo "$timestamp [$level] $msg" >> "$LOG_FILE"
}

# Put back the governor that was in use before the VM started. CachyOS's
# kernels drive the CPU with amd-pstate/intel_pstate, which only offer
# "performance" and "powersave", so the old hardcoded "ondemand" failed and
# left the CPU in performance mode after the VM shut down.
restore_governor() {
    local governor available
    governor=$(cat "$GOVERNOR_STATE" 2>/dev/null)
    available=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors 2>/dev/null)
    if [[ -z "$governor" || " $available " != *" $governor "* ]]; then
        for governor in schedutil ondemand powersave; do
            [[ " $available " == *" $governor "* ]] && break
        done
    fi
    log "INFO" "Setting CPU governor to $governor"
    echo "$governor" | tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor > /dev/null
}

prepare() {
    cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor > "$GOVERNOR_STATE" 2>/dev/null
    log "INFO" "Setting CPU governor to performance"
    echo "performance" | tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor > /dev/null

    log "INFO" "Stopping display manager"
    systemctl stop "$DISPLAY_MANAGER_SERVICE"

    log "INFO" "Unloading amdgpu driver"
    modprobe -r amdgpu

    log "INFO" "Suspending to RAM for GPU reset"
    rtcwake -m mem -s "$SUSPEND_DURATION"
}

release() {
    log "INFO" "Suspending to RAM for GPU reset"
    rtcwake -m mem -s "$SUSPEND_DURATION"

    log "INFO" "Loading amdgpu driver"
    modprobe amdgpu

    log "INFO" "Starting display manager"
    systemctl start "$DISPLAY_MANAGER_SERVICE"

    restore_governor
}

# Main - Executes based on Libvirt hook action
VM_NAME="$1"
OPERATION="$2"

case "$OPERATION" in
    "prepare")
        log "INFO" "Preparing $VM_NAME"
        prepare
        ;;
    "release")
        log "INFO" "Releasing $VM_NAME"
        release
        ;;
    *)
        log "WARN" "Unknown operation $OPERATION for $VM_NAME"
        ;;
esac
