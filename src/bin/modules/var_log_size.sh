#!/usr/bin/env bash
#--------------------------------------------------------------------
# Show current /var/log size and largest logs if total size > 150 MB
#--------------------------------------------------------------------

scriptver="v1.0.1-toolbox"
scriptname=var_log_size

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

var_log_size="$(du -sh /var/log | awk '{print $1}')"

total_num=${var_log_size%?}
num_unit="${var_log_size: -1}B"

# /var/log is capped around 200-250MB on most models, but DSM 7 enforces
# it in two different ways depending on the storage stack:
#  - ext4-based models: a small dedicated device/overlay, visible via
#    `df -h /var/log` (e.g. 200M on DS1821+/DS720+/DS218)
#  - btrfs-based models: a qgroup max_rfer limit on the /var/log
#    subvolume, invisible to `df` since df reports the much larger
#    parent volume (e.g. 220MiB qgroup limit on DS925+, while df shows
#    the whole 7.7G root partition)
quota_mb=""
quota_display=""
quota_confirmed=""

fs_type="$(awk '$2=="/" {print $3}' /proc/mounts)"

if [[ "$fs_type" == "btrfs" ]]; then
    subvol_id="$(btrfs subvolume show /var/log 2>/dev/null | awk '/Subvolume ID:/{print $3}')"
    if [[ -n "$subvol_id" ]]; then
        max_rfer="$(btrfs qgroup show -pcre / 2>/dev/null | awk -v id="0/$subvol_id" '$1==id{print $4}')"
        if [[ -n "$max_rfer" && "$max_rfer" != "none" ]]; then
            if [[ "$max_rfer" == *GiB ]]; then
                quota_mb=$(awk -v v="${max_rfer%GiB}" 'BEGIN{printf "%d", v*1024}')
            else
                quota_mb="${max_rfer%MiB}"
                quota_mb="${quota_mb%.*}"
            fi
            quota_display="$quota_mb MB"
            quota_confirmed=1
        fi
    fi
fi

# Fallback: no confirmed btrfs qgroup limit, so infer from df. This is a
# guess, not a detected quota - df's Size column is just the whole root
# partition on most models, so only treat it as a "limit" when it looks
# like a real tight quota (e.g. 200M), not a NAS's actual root fs size.
if [[ -z "$quota_mb" ]]; then
    quota_size="$(df -h /var/log | awk 'NR==2 {print $2}')"
    if [[ "$quota_size" == *G ]]; then
        quota_mb=$(awk -v v="${quota_size%G}" 'BEGIN{printf "%d", v*1024}')
    else
        quota_mb="${quota_size%M}"
    fi
    quota_display="${quota_size%?} ${quota_size: -1}B"
fi

if [[ -n "$quota_mb" ]] && { [[ -n "$quota_confirmed" ]] || [[ "$quota_mb" -le 500 ]]; }; then
    echo "/var/log size limit is $quota_display"
fi
echo "/var/log current size is $total_num $num_unit"

# Show the 9 largest items, adding a trailing / to folders.
# -d 1 lists direct children only (loose files under /var/log get
# their own line, each subdirectory gets one aggregated line) rather
# than recursing further - otherwise a subdirectory's total and its
# own nested files both appear as separate lines, the same bytes
# counted twice and shown as if they were two different big consumers.
# head -n -1 removes du's final total line for /var/log itself.
show_largest(){
    local size path
    du -ah -d 1 /var/log | awk -v pat="$1" '$1 ~ pat' | head -n -1 | sort -rh | head -n 9 |\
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
