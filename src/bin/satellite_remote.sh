#!/bin/sh
#--------------------------------------------------------------------
# Runs ON a mesh satellite, sent over SSH by satellite_info.sh
# (ssh ... 'sh -s'). Must stay POSIX sh: a satellite has no bash.
#
# Output is sections, each started by a line "@@name".
#--------------------------------------------------------------------

PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/syno/bin:/usr/syno/sbin"

getkey() { synogetkeyvalue "$1" "$2" 2>/dev/null; }

# Serial number date characters: 0-9, then A=10 ... V=31
decode() {
    case "$1" in
        [0-9]) echo "$1" ;;
        A) echo 10 ;; B) echo 11 ;; C) echo 12 ;; D) echo 13 ;;
        E) echo 14 ;; F) echo 15 ;; G) echo 16 ;; H) echo 17 ;;
        I) echo 18 ;; J) echo 19 ;;
    esac
}

created_date() {
    first=$(printf '%s' "$serial" | cut -c1)
    case "$first" in
        [0-9]) if [ "${#serial}" -gt 10 ]; then format=current; else format=old; fi ;;
        *)     format=old ;;
    esac
    if [ "$format" = current ]; then
        year=$(printf '%s' "$serial" | cut -c1-2)
        month=$(decode "$(printf '%s' "$serial" | cut -c3)")
    else
        year=$(decode "$first")
        month=$(decode "$(printf '%s' "$serial" | cut -c2)")
        case "$year" in [0-9]) year="0$year" ;; esac
    fi
    case "$month" in
        1) month=Jan ;; 2) month=Feb ;; 3) month=Mar ;; 4) month=Apr ;;
        5) month=May ;; 6) month=Jun ;; 7) month=Jul ;; 8) month=Aug ;;
        9) month=Sep ;; 10) month=Oct ;; 11) month=Nov ;; 12) month=Dec ;;
        *) echo "Unknown serial number format: $serial"; return ;;
    esac
    echo "$model $serial Date Created: 20$year $month"
}

# /var/log or /root size, with the largest items if it is 150 MB or more
folder_size() {
    kb=$(du -sk "$1" 2>/dev/null | awk '{print $1}')
    [ -n "$kb" ] || { echo "Unable to read $1"; return; }
    echo "$1 current size is $(awk -v k="$kb" 'BEGIN{ if (k < 1024) printf "%.1f KB", k; else printf "%.1f MB", k/1024 }')"
    [ "$kb" -ge 153600 ] || return 0
    du -ak "$1" 2>/dev/null | sort -rn | awk -F'\t' -v top="$1" \
        '$2 != top && $1 >= 1024 && n < 10 { printf "%.1f MB\t%s\n", $1/1024, $2; n++ }'
}

main() {
    model=$(getkey /etc.defaults/synoinfo.conf upnpmodelname)
    [ -n "$model" ] || model=$(cat /proc/sys/kernel/syno_hw_version 2>/dev/null)
    serial=$(cat /proc/sys/kernel/syno_serial 2>/dev/null)
    os_name=$(getkey /etc.defaults/synoinfo.conf os_name)
    version=$(getkey /etc.defaults/VERSION productversion)
    smallfix=$(getkey /etc.defaults/VERSION smallfixnumber)
    case "$smallfix" in ''|*[!0-9]*) smallfix=0 ;; esac

    echo "@@build"
    echo "$(getkey /etc.defaults/VERSION buildnumber) $smallfix"

    echo "@@version"
    line="${os_name:-SRM} $version"
    [ "$smallfix" -gt 0 ] && line="$line Update $smallfix"
    echo "$line"

    echo "@@update"
    synoupgrade --check >/dev/null 2>&1
    if [ -f /run/checkNewDSM.available ]; then
        echo "Update available: $(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' /run/checkNewDSM.available)"
    elif [ -f /run/checkNewDSM.unavailable ]; then
        echo "No update available"
    else
        echo "Unable to retrieve update information"
    fi

    platform=$(uname -a)
    platform=${platform##*synology_}
    platform=${platform%%_*}
    echo "@@hardware"
    echo "Model:    $model"
    echo "CPU:      $(grep 'model name' /proc/cpuinfo | tail -n 1 | sed 's/^[^:]*:[[:space:]]*//')"
    echo "Platform: $platform"
    echo "Arch:     $(uname -m)"
    echo "Kernel:   $(uname -r)  $(uname -v)"
    echo "Serial:   $serial"
    echo "Hostname: $(uname -n)"

    echo "@@partition"
    df -h / | tail -n +2 | tr '\n' ' ' |
        awk '{print "Size: " $2 "  Used: " $3 " " $5 "  Available: " $4}'

    echo "@@varlog"
    folder_size /var/log

    echo "@@root"
    folder_size /root

    echo "@@created"
    created_date
}

# The script arrives on stdin, so keep commands from reading the rest of it
main </dev/null
