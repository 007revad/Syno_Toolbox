#!/usr/bin/env bash
# shellcheck disable=SC2034
#------------------------------------------------------------
# Cleanup memory core dumps from crashed processes
#
# Optionally set the age in days before deleting a core dump
#   -a #, --age #   where # is number of days
#------------------------------------------------------------

scriptver="v1.2.5-toolbox"
script=Synology_Cleanup_Coredumps
repo="007revad/Synology_Cleanup_Coredumps"
scriptname=syno_cleanup_coredumps

#echo -e "Synology_cleanup_coredumps $scriptver by github.com/007revad\n"

#ding(){ 
#    printf \\a
#}

# Check script is running on a Synology NAS
if ! uname -a | grep -i synology >/dev/null; then
    #ding
    echo "This script is NOT running on a Synology NAS!"
    echo "Copy the script to a folder on the Synology and run it from there."
    exit 1
fi

# Check script is running as root
if [[ $( whoami ) != "root" ]]; then
    #ding
    echo -e "${Error}Error:${Off} This script must be run as sudo or root!"
    exit 1
fi

os_name="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf os_name)"
if [[ -z "$os_name" ]]; then
    # DSM 7, DSM Enterprise and SRM have os_name
    # DSM 6 never had os_name. DSMUC has no package center
    os_name="DSM"
fi

# Check for flags with getopt
if options="$(getopt -o abcdefghijklmnopqrstuvwxyz0123456789 -l \
    age:,check \
    -- "$@")"; then
    eval set -- "$options"
    while true; do
        case "${1,,}" in
            -a|--age)           # Only delete core dumps older than $2
                if [[ $2 =~ ^[0-9]+$ ]]; then
                    age=$2
                else
                    echo "age argument is invalid: $2"
                    exit 1
                fi
                shift
                ;;
            -c|--check)         # Show existing core dumps
                check="yes"
                ;;
            --)
                shift
                break
                ;;
            *)                  # Show usage options
                echo -e "Invalid option '$1'\n"
                exit 1
                ;;
        esac
        shift
    done
fi

# BusyBox find (SRM) has no -printf so count the core dumps and add up
# their sizes in bash. Sets $count and $sum (bytes).
get_cores(){
    local path=$1 f size
    count=0
    sum=0
    while IFS= read -r -d '' f; do
        size=$(wc -c < "$f" 2>/dev/null)
        size=${size//[!0-9]/}
        count=$((count +1))
        sum=$((sum +${size:-0}))
    done < <(find "$path" -maxdepth 1 -mmin +$((60*24*age)) \( -name "@*.core" -o -name "@*.core.gz" \) -type f -print0 2>/dev/null)
}

# Bytes to MB with 2 decimals (no awk needed)
to_mb(){
    local hundredths=$(( ($1 * 100 + 524288) / 1048576 ))
    printf "%d.%02d" $((hundredths / 100)) $((hundredths % 100))
}

clean_path(){
    local path=$1
    local label=$2   # for messages, e.g. volume name or "/var/crash"

    if [[ $age =~ [0-9]+ ]]; then
        echo -e "Deleting core dumps older than $age days on ${label}"
    else
        echo -e "Deleting all core dumps on ${label}"
    fi

    get_cores "$path"
    if [[ $count -gt 0 ]]; then
        if find "$path" -maxdepth 1 -mmin +$((60*24*age)) \( -name "@*.core" -o -name "@*.core.gz" \) -type f -delete; then
            total_mb=$(to_mb "$sum")
            #printf "Deleted %d core dumps (total %.2f MB)\n\n" "$count" "$total_mb"
            [[ $count -eq 1 ]] && dumps="core dump" || dumps="core dumps"
            printf "Deleted %d %s (total %.2f MB)\n\n" "$count" "$dumps" "$total_mb"
        else
            echo ""
        fi
        total_count=$((total_count +count))
    else
        echo -e "No core dumps to delete.\n"
        #total_count=$((total_count +count))
    fi
}


check_path(){
    local path=$1
    local label=$2   # for messages, e.g. volume name or "/var/crash"
    local older_than

    if [[ $age =~ [0-9]+ ]]; then
        older_than=" older than $age days"
    else
        older_than=""
    fi

    get_cores "$path"
    if [[ $count -gt 0 ]]; then
        total_mb=$(to_mb "$sum")
        #printf "%d core dumps (total %.2f MB)" "$count" "$total_mb"
        [[ $count -eq 1 ]] && dumps="core dump" || dumps="core dumps"
        printf "%d %s (total %.2f MB)" "$count" "$dumps" "$total_mb"
        if [[ $label == "/var/crash" ]]; then
            echo -e "$older_than in ${label}"
        else
            echo -e "$older_than on ${label}"
        fi
        total_count=$((total_count +count))
    #else
    #    echo -e "No core dumps to delete.\n"
    fi
}

shopt -s nullglob

if [[ -d /var/crash ]]; then
    # Check /var/crash for @*.core.* files
    if [[ $check == "yes" ]]; then
        check_path /var/crash "/var/crash"
    else
        clean_path /var/crash "/var/crash"
    fi

    # Inform of recent /var/crash core dumps (those newer than $age)
    if [[ $check != "yes" ]]; then
        for var_coredumps in /var/crash/@*.core*; do
            if [[ $age =~ [0-9]+ ]]; then
                if [[ -f "$var_coredumps" ]] && [[ $new != yes ]]; then
                    echo -e "Recent /var/crash core dumps less than $age days old:" && new=yes
                fi
                echo "$var_coredumps"
            fi
        done 2>/dev/null
    fi
fi

if [[ $os_name != "SRM" ]]; then
    # Check all /volume# volumes for @*.core* files
    for volume in /volume*; do
        if [[ $volume =~ /volume[0-9]{1,2}$ ]] && [[ $volume != /volume0 ]]; then
            new=""
            # Check volume is not missing
            if synostgvolume --get-device-path "$volume" >/dev/null 2>&1; then
                if [[ $check == "yes" ]]; then
                    check_path "$volume" "$volume"
                else
                    clean_path "$volume" "$volume"
                fi
            fi
            #echo ""

            # Inform of recent volume core dumps (those newer than $age)
            if [[ $check != "yes" ]]; then
                for coredumps in "$volume"/@*.core*; do
                    # Check volume is not missing
                    if synostgvolume --get-device-path "$volume" >/dev/null 2>&1; then
                        if [[ $age =~ [0-9]+ ]]; then
                            if [[ -f "$coredumps" ]] && [[ $new != yes ]]; then
                                echo -e "Recent volume core dumps less than $age days old:" && new=yes
                            fi
                            echo "$coredumps"
                        fi
                    fi
                done 2>/dev/null
                if [[ $new == yes ]]; then echo ""; fi
            fi
        fi
    done
else
    # Check all /volumeUSB# volumes for @*.core* files
    # On SRM core dumps can be in the root of /volume1 or in a usbshare folder on a volumeUSB#
    for volume in /volume*; do
        if [[ $volume =~ /volumeUSB[0-9]+$ ]] || [[ $volume == /volume1 ]]; then
            # Check volume is mounted (SRM has no synostgvolume --get-device-path). USB drives
            # mount on /volumeUSB#/usbshare so match the volume or anything under it
            if grep -q " $volume[/ ]" /proc/mounts 2>/dev/null; then
                # Folders to check: /volume1 itself, or each usbshare folder on a
                # volumeUSB# (nothing but usbshare folders exist in a volumeUSB#)
                srm_paths=()
                [[ $volume == /volume1 ]] && srm_paths+=("$volume")
                for share in "$volume"/usbshare*; do
                    [[ -d "$share" ]] && srm_paths+=("$share")
                done

                for srm_path in "${srm_paths[@]}"; do
                    new=""
                    if [[ $check == "yes" ]]; then
                        check_path "$srm_path" "$srm_path"
                    else
                        clean_path "$srm_path" "$srm_path"

                        # Inform of recent core dumps (those newer than $age)
                        if [[ $age =~ [0-9]+ ]]; then
                            for coredumps in "$srm_path"/@*.core*; do
                                if [[ -f "$coredumps" ]] && [[ $new != yes ]]; then
                                    echo -e "Recent core dumps less than $age days old:" && new=yes
                                fi
                                echo "$coredumps"
                            done 2>/dev/null
                            if [[ $new == yes ]]; then echo ""; fi
                        fi
                    fi
                done
            fi
        fi
    done
fi

shopt -u nullglob

if [[ $total_count -le 0 ]]; then
    echo "No core dumps found"
fi

# Email if new core dumps found (if scheduled task set to email on errors)
if [[ $new == yes ]]; then
    exit 1
fi


