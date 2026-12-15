#!/usr/bin/env bash
#--------------------------------------------------------------------
# Show current /root size and largest files if total size > 150 MB
#--------------------------------------------------------------------

scriptver="v1.0.1-toolbox"
scriptname=root_size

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

root_size="$(du -sh /root | awk '{print $1}')"

total_num=${root_size%?}
num_unit="${root_size: -1}B"

echo "/root current size is $total_num $num_unit"

# -a is required here (unlike /var/log): /root usually holds loose
# files dropped straight into it (scripts, isos, backups), not
# subdirectories. Plain `du -h` only prints a line per subdirectory
# plus one grand-total line for /root itself, so a big file sitting
# directly in /root would be invisible and the grand-total line
# would be the only line - which head -n -1 then strips, leaving
# nothing. -a makes du emit a line per file too.
#
# -d 1 caps it to direct children only: each top-level file gets its
# own line, each top-level subdirectory gets one aggregated line, but
# du never descends further. Without this, a subdirectory's total and
# its own nested files both show up as separate lines - the same bytes
# counted twice and listed as if they were two different big consumers.
#
# Show the 9 largest items, adding a trailing / to folders.
# head -n -1 removes du's final total line for /root itself.
show_largest(){
    local size path
    du -ah -d 1 /root | awk -v pat="$1" '$1 ~ pat' | head -n -1 | sort -rh | head -n 9 |\
    while IFS=$'\t' read -r size path; do
        if [[ -d $path ]]; then path="$path/"; fi
        printf '%s\t%s\n' "$size" "$path"
    done
}

if [[ "${total_num%.*}" -ge 150 ]] && [[ "$num_unit" == "MB" ]]; then
    show_largest 'M$'

elif [[ "${total_num%.*}" -ge 1 ]] && [[ "$num_unit" == "GB" ]]; then
    show_largest '[MG]$'

fi
