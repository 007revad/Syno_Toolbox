#!/usr/bin/env bash
#--------------------------------------------------------------------
# Show installed memory information
#--------------------------------------------------------------------

scriptver="v1.0.1-toolbox"
scriptname=memory_info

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

# Format a RAM size in MB the same way DSM's Info Center does:
# Less than 10240 MB show as MB. More than 10240 MB convert and show as GB
format_ram() {
    local mb="$1" tenths
    [[ "$mb" =~ ^[0-9]+$ ]] && [[ "$mb" -gt 0 ]] || return 1

    if [[ "$mb" -ge 10240 ]]; then
        # GB rounded to 1 decimal place (round half up, like Math.round)
        tenths=$(( (mb * 10 + 512) / 1024 ))
        if [[ $((tenths % 10)) -eq 0 ]]; then
            echo "Total Memory: $((tenths / 10)) GB"
        else
            echo "Total Memory: $((tenths / 10)).$((tenths % 10)) GB"
        fi
    else
        echo "Total Memory: $mb MB"
    fi
}

ram_mb=$(synowebapi --exec api=SYNO.Core.System method=info version=3 2>/dev/null \
    | grep '"ram_size"' | tr -dc '0-9')

format_ram "$ram_mb"

if ! which dmidecode >/dev/null; then
    #echo "This model does not have dmidecode"
    exit
fi

dmidecode -t memory | awk '
function flush() {
    if (size != "" && size !~ /No Module/) {
        n++
        label[n] = (slotlabel != "" ? slotlabel : locator)
        bank[n]  = bankloc
        ecc = "Unknown"
        if (total_w+0 > 0 && data_w+0 > 0)
            ecc = (total_w+0 > data_w+0) ? "Yes (" total_w " / " data_w ")" : "No"
        body[n] = "    Manufacturer: " manufacturer "\n" \
                  "    Part Number: " part_number "\n" \
                  "    Serial Number: " serial "\n" \
                  "    Size: " size "\n" \
                  "    Type: " mtype "\n" \
                  "    Form Factor: " form "\n" \
                  "    Buffering: " tdetail "\n" \
                  "    ECC: " ecc "\n" \
                  "    Rank: " rank "\n" \
                  "    Speed: " speed "\n" \
                  "    Configured Speed: " config_speed "\n" \
                  "    Configured Voltage: " volt
        seen[label[n]]++
    }
    locator = slotlabel = bankloc = manufacturer = part_number = serial = size = ""
    mtype = form = tdetail = rank = speed = config_speed = volt = total_w = data_w = ""
}
{
    line = $0
    sub(/^[ \t]+/, "", line)
    key = line; sub(/:.*/, "", key)
    val = line; sub(/^[^:]*:[ \t]*/, "", val)
}
/^Handle/                    { flush(); next }
key == "Locator"             { locator = val }
key == "Physical Slot Label" { slotlabel = val }
key == "Bank Locator"        { bankloc = val }
key == "Manufacturer"        { manufacturer = val }
key == "Part Number"         { part_number = val }
key == "Serial Number"       { serial = val }
key == "Size"                { size = val }
key == "Type"                { mtype = val }
key == "Form Factor"         { form = val }
key == "Type Detail"         { tdetail = val }
key == "Rank"                { rank = val }
key == "Speed"               { speed = val }
key == "Total Width"         { total_w = val }
key == "Data Width"          { data_w = val }
key == "Configured Voltage"  { volt = val }
key == "Configured Memory Speed" || key == "Configured Clock Speed" { config_speed = val }
END {
    flush()
    for (i = 1; i <= n; i++) {
        l = label[i]
        if (l == "") l = "Memory Module " i
        else if (seen[label[i]] > 1 && bank[i] != "") l = l " (" bank[i] ")"
        print l":"
        print body[i]
    }
}
'

# ECC memory error counters
ce_total=0
ue_total=0
found=0
since=""

for mc in /sys/devices/system/edac/mc/mc[0-9]*; do
    [[ -r $mc/ce_count && -r $mc/ue_count ]] || continue
    read -r ce < "$mc/ce_count"
    read -r ue < "$mc/ue_count"
    (( ce_total += ce, ue_total += ue, found = 1 ))
    if [[ -z $since && -r $mc/seconds_since_reset ]]; then
        read -r since < "$mc/seconds_since_reset"
    fi
done

if (( found )); then
    echo ""
    echo "Corrected errors: $ce_total"
    echo "Uncorrected errors: $ue_total"
    if [[ -n $since ]]; then
        echo "Counting for: $(( since / 86400 )) days $(( since % 86400 / 3600 )) hours"
    fi
else
    echo ""
    echo "ECC error counters: not available"
fi

exit


# root@Oscar:~# dmidecode -t memory
# #dmidecode 3.7
# Getting SMBIOS data from sysfs.
# SMBIOS 3.1.1 present.

# Handle 0x001E, DMI type 16, 23 bytes
# Physical Memory Array
        # Location: System Board Or Motherboard
        # Use: System Memory
        # Error Correction Type: Multi-bit ECC
        # Maximum Capacity: 64 GB
        # Error Information Handle: 0x0021
        # Number Of Devices: 2

# Handle 0x001F, DMI type 17, 40 bytes
# Memory Device
        # Array Handle: 0x001E
        # Error Information Handle: 0x0022
        # Total Width: 72 bits
        # Data Width: 64 bits
        # Size: 16 GB
        # Form Factor: SODIMM
        # Set: None
        # Locator: DIMM 0
        # Bank Locator: P0 CHANNEL A
        # Physical Slot Label: DIMM A0
        # Type: DDR4
        # Type Detail: Synchronous Unbuffered (Unregistered)
        # Speed: 3200 MT/s
        # Manufacturer: Micron Technology
        # Serial Number: 3CE77A1C
        # Asset Tag: Not Specified
        # Part Number: 9ASF2G72HZ-3G2B2
        # Rank: 1
        # Configured Memory Speed: 2400 MT/s
        # Minimum Voltage: 1.2 V
        # Maximum Voltage: 1.2 V
        # Configured Voltage: 1.2 V

# Handle 0x0020, DMI type 17, 40 bytes
# Memory Device
        # Array Handle: 0x001E
        # Error Information Handle: 0x0023
        # Total Width: 72 bits
        # Data Width: 64 bits
        # Size: 16 GB
        # Form Factor: SODIMM
        # Set: None
        # Locator: DIMM 0
        # Bank Locator: P0 CHANNEL B
        # Physical Slot Label: DIMM B0
        # Type: DDR4
        # Type Detail: Synchronous Unbuffered (Unregistered)
        # Speed: 3200 MT/s
        # Manufacturer: Micron Technology
        # Serial Number: 3CE77A38
        # Asset Tag: Not Specified
        # Part Number: 9ASF2G72HZ-3G2B2
        # Rank: 1
        # Configured Memory Speed: 2400 MT/s
        # Minimum Voltage: 1.2 V
        # Maximum Voltage: 1.2 V
        # Configured Voltage: 1.2 V

# root@Oscar:~#
