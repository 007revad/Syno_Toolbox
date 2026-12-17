#!/usr/bin/env bash
# Checks whether QuickConnect is enabled and, if so, whether DSM access via
# QuickConnect is enabled (Advanced Settings > Applications/Services > DSM).
#
# Verified on Senna (DSM 7) by toggling the checkboxes and diffing:
#   synorelayd.conf  .quickconnect.enabled        = QuickConnect on/off
#   services.conf    id "dsm_portal" .enabled     = "DSM" checkbox
#   synorelayd.conf  .service[] ids dsm_portal*   = derived list, drops the 3
#                                                   dsm_portal* ids when DSM is unticked
#   misc.conf        id "dsm_portal" .enabled     = "Enable QuiCConnect relay service" checkbox
#
# DSM 6 (verified on Webber): synorelayd.conf has no "quickconnect" key and
# synorelayd.conf, services.conf and misc.conf are identical with QuickConnect
# enabled or disabled. Diffing /usr/syno/etc and /etc found the setting in
#   /usr/syno/etc/synoservice.override/synorelayd.cfg  {"auto_start":"yes"|"no"}
# (/tmp/.synorelayd.status, which holds the daemon's "pid", also only exists while
# QuickConnect is running, and is used as a fallback if the override file is missing.)
# services.conf has the same layout as DSM 7, so the DSM checkbox check is unchanged.
#
# Prints a state token on the first line (language independent), then a message.
# Exit codes: 0 = no exposure, 1 = DSM reachable via QuickConnect, 2 = unknown

scriptver="1.0.3-toolbox"

dir=${QC_DIR:-/usr/syno/etc/synorelayd}
relay_conf="$dir/synorelayd.conf"
services_conf="$dir/services.conf"
misc_conf="$dir/misc.conf"
status_file=${QC_STATUS:-/tmp/.synorelayd.status}
svc_cfg=${QC_SVC_CFG:-/usr/syno/etc/synoservice.override/synorelayd.cfg}

os_name="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf os_name)"
if [[ -z "$os_name" ]]; then
    # DSM 7, DSM Enterprise and SRM have os_name
    # DSM 6 never had os_name. DSMUC has no package center
    os_name="DSM"
fi

dsm="$(synogetkeyvalue /etc.defaults/VERSION majorversion)"
[ "$dsm" -ge 7 ] && vardir=var || vardir=etc
toolbox_conf=/var/packages/Syno_Toolbox/"${vardir}"/toolbox.conf

#if [ "${1:-}" = check ]; then
#    enabled=$(/usr/syno/bin/synogetkeyvalue "$toolbox_conf" \
#        check_quickconnect_enabled 2>/dev/null | tr -d '"')
#    if [ "$enabled" != yes ]; then
#        echo " "  # Needed to prevent (no output) appearing on status line
#        exit 0
#    fi
#    # enabled: fall through and run the real check below
#fi

if [[ ! -f $relay_conf ]]; then
    echo "QuickConnect config not found"
    exit 2
fi

qc_enabled=$(jq -r '.quickconnect.enabled | tostring' "$relay_conf" 2>/dev/null)

if [[ $qc_enabled == "null" ]]; then
    # No "quickconnect" key = DSM 6 layout.
    # Primary: the synorelayd service override's auto_start ("yes"/"no").
    qc_enabled=""
    if [[ -f $svc_cfg ]]; then
        case "$(jq -r '.auto_start' "$svc_cfg" 2>/dev/null)" in
            yes) qc_enabled="true" ;;
            no)  qc_enabled="false" ;;
        esac
    fi
    # Fallback (override file missing or unreadable): runtime status file, and
    # require the pid in it to still be running so a stale file is ignored.
    if [[ -z $qc_enabled ]]; then
        qc_enabled="false"
        if [[ -f $status_file ]]; then
            qc_pid=$(jq -r '.pid | tostring' "$status_file" 2>/dev/null)
            if [[ $qc_pid =~ ^[0-9]+$ && -d /proc/$qc_pid ]]; then
                qc_enabled="true"
            fi
        fi
    fi
fi

if [[ $qc_enabled == "false" ]]; then
    echo "QuickConnect is disabled"
    exit 0
elif [[ $qc_enabled != "true" ]]; then
    echo "Could not read QuickConnect state"
    exit 2
fi

# Primary source: services.conf (the per-service checkboxes).
# Not using jq's // operator because it treats false as missing.
dsm_enabled=""
if [[ -f $services_conf ]]; then
    dsm_enabled=$(jq -r 'map(select(.id == "dsm_portal"))[0].enabled | tostring' \
        "$services_conf" 2>/dev/null)
fi

# Fallback: the derived service list in synorelayd.conf
if [[ $dsm_enabled != "true" && $dsm_enabled != "false" ]]; then
    if jq -e '.service | map(select(.id == "dsm_portal")) | length > 0' \
        "$relay_conf" >/dev/null 2>&1; then
        dsm_enabled="true"
    elif jq -e '.service | type == "array"' "$relay_conf" >/dev/null 2>&1; then
        dsm_enabled="false"
    else
        echo "QuickConnect is enabled but the $os_name access setting could not be read"
        exit 2
    fi
fi

# misc.conf (the relay checkbox).
# Not using jq's // operator because it treats false as missing.
relay_enabled=""
if [[ -f $misc_conf ]]; then
    relay_enabled=$(jq -e '.relay_tunnel.relay_enabled' "$misc_conf" 2>/dev/null)
fi

if [[ $dsm_enabled == "true" ]] || [[ $relay_enabled == "true" ]]; then
    if [[ $dsm_enabled == "true" ]]; then
        echo "WARNING: $os_name access via QuickConnect is enabled"
    fi
    if [[ $relay_enabled == "true" ]]; then
        echo "WARNING: QuickConnect relay is enabled which bypasses $os_name firewall and GeoIP rules"
    fi
    exit 0
fi

echo "QuickConnect is enabled. $os_name access via QuickConnect is disabled. QuickConnect relay is disabled"
exit 0
