#!/bin/bash

# Define formatting codes for Orange text
ORANGE='\033[38;5;214m'
NC='\033[0m' # No Color

# Determine the Documents Directory path dynamically based on OS type
if [ -n "$(command -v getprop)" ]; then
    # Android target
    DOCS_DIR="/sdcard/Documents"
else
    # Linux target (defaults to user's home Documents, drops back to /root/Documents if root user)
    if [ "$EUID" -eq 0 ] && [ ! -d "$HOME/Documents" ]; then
        DOCS_DIR="/root/Documents"
    else
        DOCS_DIR="$HOME/Documents"
    fi
fi

# Ensure the Documents directory exists
mkdir -p "$DOCS_DIR"

BASE_FILE="$DOCS_DIR/firmware_baseline.dat"
REPORT_FILE="$DOCS_DIR/firmware_report.txt"
TEMP_CURRENT="/tmp/curr_fw.tmp"

# Clear prior session files
> "$TEMP_CURRENT"
> "$REPORT_FILE"

# Function to calculate a hash cleanly from a text string
get_hash() {
    echo -n "$1" | md5sum | awk '{print $1}'
}

# --- 1. GATHER DEVICE FIRMWARE INFO BASED ON ARCHITECTURE ---

if [ -n "$(command -v getprop)" ]; then
    # DEVICE TYPE: ANDROID
    
    # Baseband / Modem Firmware
    VERS=$(getprop gsm.version.baseband)
    echo "Modem_Firmware|${VERS:-Unknown}" >> "$TEMP_CURRENT"
    
    # Bootloader Version
    VERS=$(getprop ro.boot.bootloader)
    echo "Bootloader|${VERS:-Unknown}" >> "$TEMP_CURRENT"
    
    # Vendor Security Patch Layer (Vendor HAL/Drivers firmware state)
    VERS=$(getprop ro.vendor.build.security_patch)
    echo "Vendor_Firmware_Image|${VERS:-Unknown}" >> "$TEMP_CURRENT"
    
    # Kernel compiled build signature
    VERS=$(uname -r)
    echo "Kernel_Core|${VERS:-Unknown}" >> "$TEMP_CURRENT"
    
    # Fingerprint Build ID
    VERS=$(getprop ro.build.fingerprint)
    echo "Build_Fingerprint|${VERS:-Unknown}" >> "$TEMP_CURRENT"

else
    # DEVICE TYPE: LINUX PC
    
    # Motherboard UEFI/BIOS Version
    if [ -f /sys/class/dmi/id/bios_version ]; then
        echo "System_BIOS|$(cat /sys/class/dmi/id/bios_version)" >> "$TEMP_CURRENT"
    else
        echo "System_BIOS|Unknown" >> "$TEMP_CURRENT"
    fi
    
    # CPU Microcode
    if [ -f /proc/cpuinfo ]; then
        MCODE=$(grep -m 1 "microcode" /proc/cpuinfo | awk '{print $3}')
        echo "CPU_Microcode|${MCODE:-Unknown}" >> "$TEMP_CURRENT"
    fi
    
    # NVMe Solid State Drive Firmware
    if command -v nvme &> /dev/null && [ "$EUID" -eq 0 ]; then
        驱动_FW=$(nvme list 2>/dev/null | awk 'NR==3 {print $12}')
        echo "NVMe_Drive_Storage|${驱动_FW:-Unknown}" >> "$TEMP_CURRENT"
    else
        echo "NVMe_Drive_Storage|Requires_Root" >> "$TEMP_CURRENT"
    fi
    
    # Network Controller (Wi-Fi/Ethernet) Driver-Firmware link
    if command -v ethtool &> /dev/null && [ "$EUID" -eq 0 ]; then
        NET_DEV=$(ip -o link show | awk -F': ' '{print $2}' | grep -v 'lo' | head -n 1)
        if [ -n "$NET_DEV" ]; then
            NET_FW=$(ethtool -i "$NET_DEV" 2>/dev/null | grep 'firmware-version' | awk '{print $2}')
            echo "Network_Controller|${NET_FW:-Unknown}" >> "$TEMP_CURRENT"
        fi
    else
        echo "Network_Controller|Requires_Root/Ethtool" >> "$TEMP_CURRENT"
    fi
    
    # GPU Firmware
    if [ -d /sys/class/drm/card0/device ]; then
        GPU_ID=$(cat /sys/class/drm/card0/device/device 2>/dev/null)
        echo "Graphics_Processor|${GPU_ID:-Detected}" >> "$TEMP_CURRENT"
    else
        echo "Graphics_Processor|Unknown" >> "$TEMP_CURRENT"
    fi
fi

# --- 2. GENERATE AND CONSTRUCT THE ORANGE DATA TABLE ---

# Build table headers
HEADER_LINE=$(printf "| %-25s | %-30s | %-12s |\n" "HARDWARE COMPONENT" "FIRMWARE VERSION" "INTEGRITY")
SEPARATOR_LINE=$(printf "+---------------------------+--------------------------------+--------------+\n")

# Capture everything to the output file using a block wrapper
{
    echo "$SEPARATOR_LINE"
    echo "$HEADER_LINE"
    echo "$SEPARATOR_LINE"

    # Read gathered hardware info line by line
    while IFS='|' read -r component version; do
        current_hash=$(get_hash "$version")
        status="MATCH"
        
        # If no baseline file exists, we create one mapping Component -> Hash
        if [ ! -f "$BASE_FILE" ]; then
            echo "$component|$current_hash" >> "$BASE_FILE"
            status="NEW_BASELINE"
        else
            # Grab old hash from baseline file
            stored_hash=$(grep "^$component|" "$BASE_FILE" | cut -d'|' -f2)
            if [ -z "$stored_hash" ]; then
                status="NEW_ADDED"
                echo "$component|$current_hash" >> "$BASE_FILE"
            elif [ "$current_hash" != "$stored_hash" ] && [ "$version" != "Unknown" ] && [ "$version" != "Requires_Root" ]; then
                status="CHANGED!"
            fi
        fi
        
        printf "| %-25s | %-30s | %-12s |\n" "$component" "$version" "$status"
    done < "$TEMP_CURRENT"

    echo "$SEPARATOR_LINE"
} > "$REPORT_FILE"

# Clean up temp file
rm -f "$TEMP_CURRENT"

# --- 3. PRINT ALL STORED RESULTS TO TERMINAL IN ORANGE ---
echo -e "${ORANGE}"
cat "$REPORT_FILE"
echo -e "\n[✔] Execution complete. Table output and comparison results saved to:"
echo -e "$REPORT_FILE${NC}"