#!/usr/bin/env bash
# shellcheck disable=SC2034
#------------------------------------------------------------
# Check which volume a shared folder is currently located on
#------------------------------------------------------------

PKG_NAME="Syno_Toolbox"
PKG_ROOT="/var/packages/${PKG_NAME}"

dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -ge 7 ]]; then
    VAR_DIR="${PKG_ROOT}/var"
else
    VAR_DIR="${PKG_ROOT}/etc"
fi
TOOLBOX_CONF="${VAR_DIR}/toolbox.conf"
TOOLBOX_LOG="${VAR_DIR}/toolbox.log"


# Check for flags with getopt
# DSM getopt version only parses the first -l argument if -o is missing
if options="$(getopt -o abcdefghijklmnopqrstuvwxyz0123456789 \
    -l path:,key:,check -- "$@")"; then
    eval set -- "$options"
    while true; do
        case "${1,,}" in
            --path)
                if [[ "$2" =~ ^/volume.*$ ]]; then
                    bakpath="$2"
                else
                    echo "path argument is invalid: $2" |& tee -a "$TOOLBOX_LOG"
                    exit 1
                fi
                shift
                ;;
            --key)
                key_exists="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" "$2")"
                if [[ -n "$key_exists" ]]; then
                    key="$2"
                else
                    echo "key argument is invalid: $2" |& tee -a "$TOOLBOX_LOG"
                    exit 1
                fi
                shift
                ;;
            --check)
                # Currently unused
                check="yes"
                ;;
            --)
                shift
                break
                ;;
            *)
                echo -e "Invalid option '$1'\n"
                exit 1
                ;;
        esac
        shift
    done
fi

backupshare=$(echo -n "$bakpath" | cut -d"/" -f3)
subfolder="$(echo -n "$bakpath" | cut -d"/" -f4-)"

# USB shares: The share name (usbshare1) is not the folder name on disk
# (/volumeUSB1/usbshare) so synoshare can't look it up from the path.
# There's no volume to follow, so just check the drive is still there.
if [[ "$bakpath" =~ ^/volumeUSB[0-9]+(/|$) ]]; then
    usbroot="/$(echo -n "$bakpath" | cut -d"/" -f2-3)"   # /volumeUSB1/usbshare
    if [[ -d "$usbroot" ]]; then
        exit 0
    fi
    echo "Error: USB folder $usbroot not found. $key left as $bakpath" |& tee -a "$TOOLBOX_LOG"
    exit 1
fi

# Get volume $bakpath is currently located on
buildnumber=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildnumber)
if [[ $buildnumber -gt "64570" ]]; then
    # DSM 7.2.1 and later
    # synoshare --get-real-path is case insensitive
    volshare=$(/usr/syno/sbin/synoshare --get-real-path "$backupshare")
else
    # DSM 7.2 and earlier
    # synoshare --getmap is case insensitive
    # The line to read is the "Path .......[/volume1/Backups]" one. (Grepping for
    # "volume" also matches a comment, a share name or a user name that has it.)
    #volshare=$(/usr/syno/sbin/synoshare --getmap "$backupshare" | sed -n 's/^[[:space:]]*Path[[:space:]]*\.*\[\(.*\)\][[:space:]]*$/\1/p' | head -n 1)
    #echo "DEBUG volshare --getmap: $volshare"  # debug ################################################
    # I could also have used:
    volshare=$(/usr/syno/sbin/synoshare --get "$backupshare" | tr '[]' '\n' | sed -n "9p")
    #echo "DEBUG volshare --get: $volshare"  # debug ################################################
fi

# The share is gone (renamed or deleted) or synoshare gave nothing usable:
# leave the setting alone instead of writing a made up path
if [[ ! "$volshare" =~ ^/volume[0-9]+(/.*)?$ && ! "$volshare" =~ ^/volumeUSB[0-9]+(/.*)?$ ]]; then
    echo "Error: Shared folder $backupshare not found. $key left as $bakpath" |& tee -a "$TOOLBOX_LOG"
    exit 1
fi

if [[ -n "$subfolder" ]]; then
    newpath="${volshare}/$subfolder"
else
    newpath="$volshare"
fi

if [[ "${bakpath:?}" != "${newpath:?}" ]]; then
    if /usr/syno/bin/synosetkeyvalue "$TOOLBOX_CONF" "${key:?}" "${newpath:?}"; then
        echo "Updated $key to $newpath" |& tee -a "$TOOLBOX_LOG"
    else
        echo "Error: Failed to update $key to $newpath" |& tee -a "$TOOLBOX_LOG"
        exit 1
    fi
fi

exit 0

