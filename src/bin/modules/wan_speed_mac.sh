#!/usr/bin/env bash
#--------------------------------------------------------------------
# Show WAN port's connected speed and MAC address (SRM)
#--------------------------------------------------------------------

scriptver="v1.0.0-toolbox"
scriptname=wan_speed_mac

# Check script is running on a Synology NAS
if ! uname -a | grep -i synology >/dev/null; then
    echo "This script is NOT running on a Synology NAS!"
    echo "Copy the script to a folder on the Synology and run it from there."
    exit 1
fi

# Check script is running as root
if [[ $( whoami ) != "root" ]]; then
    echo -e "This script must be run as sudo or root!"
    exit 1
fi

# On the RT2600ac eth0 is the WAN port (the only interface with its own PHY).
# Other SRM models have not been checked.
wan="eth0"

if [[ ! -d /sys/class/net/$wan ]]; then
    echo "WAN port ($wan) not found"
    exit 0
fi

mac="$(ip link show "$wan" | grep 'ether' | awk '{print $2}')"
speed="$(ethtool "$wan" | grep 'Speed:' | sed 's/^[[:space:]]*Speed:[[:space:]]*//')"

if [[ -z "$speed" ]] || [[ "${speed,,}" =~ "unknown" ]]; then
    echo "WAN not connected"
else
    echo "WAN $speed"
fi
echo "WAN MAC ${mac:-unknown}"
