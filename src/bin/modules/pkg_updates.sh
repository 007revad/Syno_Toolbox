#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Original script by Adama on synology-forum.de
# https://www.synology-forum.de/threads/download-station-neue-version-4-1-1-5008.141032/post-1271430
# Edited by 007revad (DaveR)
#------------------------------------------------------------------------------

PKG_NAME="Syno_Toolbox"
PKG_ROOT="/var/packages/${PKG_NAME}"
UI_DIR="${PKG_ROOT}/target/ui"

if [[ "$1" == "check" ]]; then
    check=yes
fi

dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -ge 7 ]]; then
    VAR_DIR="${PKG_ROOT}/var"
else
    VAR_DIR="${PKG_ROOT}/etc"
fi
TOOLBOX_CONF="${VAR_DIR}/toolbox.conf"
TOOLBOX_LOG="${VAR_DIR}/toolbox.log"
PKG_UPDATES_HTML="${UI_DIR}/pkg_updates.html"

EXCLUSION=$(/usr/syno/bin/synogetkeyvalue $TOOLBOX_CONF pkg_updates_exclude)

#------------------------------------------------------------------------------

# Returns 0 (true) if version $1 is newer than $2. Doesn't rely on 'sort -V'
# (not available in SRM's sort), so it works the same on DSM 6, DSM 7 and SRM.
version_gt() {
    local IFS=.
    local -a a=(${1//[-_]/.}) b=(${2//[-_]/.})
    local i x y len=${#a[@]}
    (( ${#b[@]} > len )) && len=${#b[@]}
    for ((i=0; i<len; i++)); do
        x=${a[i]:-0}; y=${b[i]:-0}
        if [[ $x =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]]; then
            (( 10#$x > 10#$y )) && return 0
            (( 10#$x < 10#$y )) && return 1
        else
            [[ "$x" > "$y" ]] && return 0
            [[ "$x" < "$y" ]] && return 1
        fi
    done
    return 1
}

#set -euo pipefail
set -eEuo pipefail
trap 'echo >&2 "Error: exited with status $? at line $LINENO: $BASH_COMMAND"' ERR
IFS=$'\n'

CURL_OPTS="-fsSL"
USER_AGENT="Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:109.0) Gecko/20100101 Firefox/113.0"
HOST=$(hostname -s)
OS_NAME="$(synogetkeyvalue /etc.defaults/synoinfo.conf os_name)"  # DSM, DSMUC,"DSM Enterprise", BSM etc
if [[ -z "$OS_NAME" ]]; then
    # DSM 7, DSM Enterprise and SRM have os_name
    # DSM 6 never had os_name at all in either file
    # DSMUC has no package center
    OS_NAME="DSM"
fi
if [[ "$OS_NAME" == "DSM Enterprise" ]]; then
    ENTERPRISE=yes
else
    ENTERPRISE=no
fi

ARCH="$(uname -a | awk '{print $NF}' | cut -d"_" -f2)"
MAJOR=$(synogetkeyvalue /etc.defaults/VERSION majorversion)
MINOR=$(synogetkeyvalue /etc.defaults/VERSION minorversion)
BUILD=$(synogetkeyvalue /etc.defaults/VERSION buildnumber)
MICRO=$(synogetkeyvalue /etc.defaults/VERSION micro); MICRO=${MICRO:-0}
NANO=$(synogetkeyvalue /etc.defaults/VERSION nano);  NANO=${NANO:-0}
UNIQUE=$(synogetkeyvalue /etc.defaults/synoinfo.conf unique)
UNIQUE_ENC=$(echo "$UNIQUE" | sed 's/+/%2B/g')
LANGUAGE=$(synogetkeyvalue /etc/synoinfo.conf maillang)
[[ "$LANGUAGE" == "def" || -z "$LANGUAGE" ]] && LANGUAGE="enu"
TIMEZONE=$(synogetkeyvalue /etc/synoinfo.conf timezone)
UPDATE_CHANNEL=$(synogetkeyvalue /etc/synoinfo.conf package_update_channel)
GROUP_ID=0

# Get installed packages list (skip system hidden packages)
if [[ "$OS_NAME" == "SRM" ]]; then
    # On SRM synopkg list --name ignores --name and the output is different
    # to DSM 6 and 7 so get installed packages list from /var/packages
    PACKAGES_TMP=()
    for d in /var/packages/*/; do
        p="$(basename "$d")"
        if [[ -f "/var/packages/${p}/INFO" ]]; then
            PACKAGES_TMP+=("$p")
        fi
    done
    if [[ -n "$EXCLUSION" ]]; then
        mapfile -t PACKAGES_TMP < <( printf '%s\n' ${PACKAGES_TMP[@]+"${PACKAGES_TMP[@]}"} | grep -E -v "$EXCLUSION" )
    fi
else
    if [[ -n "$EXCLUSION" ]]; then
        mapfile -t PACKAGES_TMP < <( synopkg list --name | grep -E -v "$EXCLUSION" | sort )
    else
        mapfile -t PACKAGES_TMP < <( synopkg list --name | sort )
    fi
fi
PACKAGES=()
# ${arr[@]+"${arr[@]}"} instead of "${arr[@]}": DSM 6's older bash treats an
# empty array as "unbound variable" under set -u and the script exits.
for p in ${PACKAGES_TMP[@]+"${PACKAGES_TMP[@]}"}; do
    # Skip hidden system packages like SupportService, SynoAnalytics and SynoOnlinePack_v2
    install_type=$(synogetkeyvalue "/var/packages/${p}/INFO" install_type)
    if [[ $install_type != "system_hidden" ]]; then
        PACKAGES+=("$p")
    fi
done

# html header
MESSAGE='<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1.0"><title>Package versions</title>
<style>body {font-family: Verdana, Arial, sans-serif; font-size: 13px; color: #333} table {text-align: left; border-collapse: collapse; table-layout: auto; width: 100%;} thead {color: white;background-color: navy;} th,td {padding: 0.3em 0.8em;} th {border: 2px solid black; white-space: nowrap;} tbody td {border: 1px solid gray;} tbody tr:nth-child(even) td {background-color: #f3f3f3;} tfoot td {border: 1px solid black;} .upd {font-weight: bold;}</style></head>
<body><style>.no-wrap {white-space: nowrap;} .notes {overflow-wrap: break-word; word-break: break-word;}</style>'


#------------------------------------------------------------------------------
# Check for packages at risk from security advisories (PHP2Shell, Plex2Shell etc.)
# The advisory data lives in pkg_advisories.sh - add new advisories there.
# https://www.synology.com/en-global/security/advisory

ADVISORIES_LIB="${PKG_ROOT}/target/bin/pkg_advisories.sh"
ADVISORIES=()
if [[ -f "$ADVISORIES_LIB" ]]; then
    # shellcheck source=/dev/null
    source "$ADVISORIES_LIB"
else
    echo "pkg_updates: ${ADVISORIES_LIB} not found - skipping advisory checks" >> "$TOOLBOX_LOG"
fi

MESSAGE_C+='<table>
<thead style="background-color: #c00000;"><tr><th>Packages at Risk</th><th>Installed</th><th>Fixed in</th><th>Vulnerability</th></tr></thead>
<tbody>'

risk_count=0
for ADVISORY in ${ADVISORIES[@]+"${ADVISORIES[@]}"}; do
    ADV_FUNC="${ADVISORY%%:*}"   # function prefix, e.g. php2shell
    ADV_NAME="${ADVISORY#*:}"    # display name, e.g. PHP2Shell

    # An advisory listed in ADVISORIES but with its functions missing or
    # commented out (e.g. Node2Shell) is skipped, not treated as an error.
    if ! declare -F "${ADV_FUNC}_packages" >/dev/null || ! declare -F "${ADV_FUNC}_fixed" >/dev/null; then
        echo "pkg_updates: advisory ${ADV_NAME}: ${ADV_FUNC}_packages/_fixed not defined - skipped" >> "$TOOLBOX_LOG"
        continue
    fi
    ADV_PACKAGES=()
    mapfile -t ADV_PACKAGES < <( "${ADV_FUNC}_packages" )
    for PACKAGE in ${ADV_PACKAGES[@]+"${ADV_PACKAGES[@]}"}; do
        [[ -f "/var/packages/${PACKAGE}/INFO" ]] || continue
        INSTALLED=$(synogetkeyvalue "/var/packages/${PACKAGE}/INFO" version)
        PACKAGE_NAME="$(synogetkeyvalue "/var/packages/${PACKAGE}/INFO" displayname)"
        [[ -z "$PACKAGE_NAME" ]] && PACKAGE_NAME="$PACKAGE"

        FIXED="$("${ADV_FUNC}_fixed" "$PACKAGE")"
        if [[ -z "$FIXED" ]]; then
            continue
        elif [[ "$FIXED" == "none" ]]; then
            FIXED_SHOW="No fix (end of life)"
        elif version_gt "$FIXED" "$INSTALLED"; then
            FIXED_SHOW="$FIXED"  # Installed is older than fixed
        else
            continue
        fi

        MESSAGE_C+='<tr><td class="no-wrap" style="width:1%">'"$PACKAGE_NAME"'</td><td class="no-wrap" style="width:1%">'"$INSTALLED"'</td><td class="no-wrap" style="width:1%">'"$FIXED_SHOW"'</td><td class="no-wrap">'"$ADV_NAME"'</td></tr>'
        risk_count=$((risk_count +1))
    done
done
MESSAGE_C+='</tbody></table><p>'

if [[ "$risk_count" -gt 0 ]]; then
    MESSAGE+="$MESSAGE_C"
fi


#------------------------------------------------------------------------------
# Check for broken packages

# Broken packages table head
MESSAGE_A+='<table>
<thead><tr><th>Broken Packages</th><th>Version</th><th class="notes">Reason</th></tr></thead>
<tbody>'

count=0
for pkg in /var/packages/*; do
    PKG_ID="$(basename "$pkg")"
    PACKAGE_NAME="$(/usr/syno/bin/synogetkeyvalue "${pkg}/INFO" displayname)"
    PACKAGE_VERSION="$(/usr/syno/bin/synogetkeyvalue "${pkg}/INFO" version)"
    if [[ -f "${pkg}/startFailed" ]]; then
        STATUS_JSON="$(synopkg status "$PKG_ID" 2>/dev/null || true)"
        REASON=""
        if [[ "$STATUS_JSON" == "{"* ]]; then
            # DSM 7 returns JSON
            REASON="$(jq -r '.aspect.error.status_description // .aspect.active.status_description // "unknown reason"' <<< "$STATUS_JSON" 2>/dev/null || true)"
        elif [[ -n "$STATUS_JSON" ]]; then
            # DSM 6 returns plain text:
            # "<pkg> package is stopped"
            # "Status: [3]"
            first_line="${STATUS_JSON%%$'\n'*}"
            #REASON="Package ${first_line#* package }"
            REASON="${first_line}"
            if [[ "$STATUS_JSON" == *$'\n'* ]]; then
                REASON+=" (${STATUS_JSON#*$'\n'})"
            fi
        fi
        [[ -z "$REASON" ]] && REASON="unknown reason"
        echo "$PACKAGE_NAME $PACKAGE_VERSION $REASON"
        MESSAGE_A+='<tr><td class="no-wrap">'"$PACKAGE_NAME"'</td><td class="no-wrap">'"$PACKAGE_VERSION"'</td><td class="notes">'"$REASON"'</td></tr>'
        count=$((count +1))
    fi
done

# Broken packages table close
MESSAGE_A+='</tbody></table><p>'

# If broken packages found
if [[ "$count" -gt 0 ]]; then
    MESSAGE+="$MESSAGE_A"
fi


#------------------------------------------------------------------------------
# Check for packages with updates available

# Packages table
MESSAGE_B+='<table>
<thead><tr><th>Package</th><th>Installed</th><th>Available</th><th class="notes">Release Notes</th></tr></thead>
<tbody>'

# Synology packages
if [[ "$OS_NAME" == "SRM" ]]; then
    pkgupdate=pkgupdate
else
    pkgupdate=pkgupdate7
fi
declare -A SYNOLOGY_ROW
while IFS=$'\t' read -r pkg row; do
    SYNOLOGY_ROW["$pkg"]="$row"
done < <(curl -sL "https://${pkgupdate}.synology.com/packagecenter/v3/getList?package_update_channel=${UPDATE_CHANNEL}&unique=${UNIQUE_ENC}&build=${BUILD}&major=${MAJOR}&language=${LANGUAGE}&micro=${MICRO}&arch=${ARCH}&minor=${MINOR}&timezone=${TIMEZONE}&group_id=${GROUP_ID}&nano=${NANO}" | jq -r '.packages[] | "\(.package)\t\(tostring)"')

# SynoCommunity packages
if [[ "$OS_NAME" == "SRM" ]]; then
    synocommunity=synocomm.007daver.workers.dev
else
    synocommunity=packages.synocommunity.com
fi
declare -A SYNOCOMMUNITY_ROW
while IFS=$'\t' read -r pkg row; do
    SYNOCOMMUNITY_ROW["$pkg"]="$row"
done < <(curl -sL "https://${synocommunity}/?package_update_channel=${UPDATE_CHANNEL}&unique=${UNIQUE_ENC}&build=${BUILD}&major=${MAJOR}&language=${LANGUAGE}&micro=${MICRO}&arch=${ARCH}&minor=${MINOR}&timezone=${TIMEZONE}&group_id=${GROUP_ID}&nano=${NANO}" | jq -r '.packages[] | "\(.package)\t\(tostring)"')

# spkrepo.007revad packages
declare -A SPKREPO_ROW
while IFS=$'\t' read -r pkg row; do
    SPKREPO_ROW["$pkg"]="$row"
done < <(curl -s "https://spkrepo.007daver.workers.dev/?package_update_channel=${UPDATE_CHANNEL}&unique=${UNIQUE_ENC}&build=${BUILD}&major=${MAJOR}&language=${LANGUAGE}&micro=${MICRO}&arch=${ARCH}&minor=${MINOR}&timezone=${TIMEZONE}&group_id=${GROUP_ID}&nano=${NANO}" | jq -r '.packages[] | "\(.package)\t\(tostring)"')

count=0
for PACKAGE in ${PACKAGES[@]+"${PACKAGES[@]}"}; do
    # 'synopkg version' takes 0.3 seconds longer than `synogetkeyvalue "/var/packages/${PKG}/INFO" version`
    # For 48 packages (on a DS1812+) that's 14 seconds longer!
    #INSTALLED=$(synopkg version "$PACKAGE")
    INSTALLED=$(synogetkeyvalue "/var/packages/${PACKAGE}/INFO" version)
    PACKAGE_NAME="$(synogetkeyvalue "/var/packages/${PACKAGE}/INFO" displayname)"
    [[ -z "$PACKAGE_NAME" ]] && PACKAGE_NAME="$PACKAGE"

    VERSION=""
    LINK=""
    CHANGELOG=""
    ROW=""
    if [[ -n "${SYNOLOGY_ROW[$PACKAGE]+x}" ]]; then
        ROW="${SYNOLOGY_ROW[$PACKAGE]}"
    elif [[ -n "${SYNOCOMMUNITY_ROW[$PACKAGE]+x}" ]]; then
        ROW="${SYNOCOMMUNITY_ROW[$PACKAGE]}"
    elif [[ -n "${SPKREPO_ROW[$PACKAGE]+x}" ]]; then
        ROW="${SPKREPO_ROW[$PACKAGE]}"
    fi

    if [[ -n "${ROW:-}" ]]; then
        VERSION=$(jq -r '.version' <<< "$ROW")
        if version_gt "$VERSION" "$INSTALLED"; then
            LINK=$(jq -r '.link' <<< "$ROW")
            CHANGELOG=$(jq -r '.changelog' <<< "$ROW")
            MESSAGE_B+='<tr><td class="no-wrap">'"$PACKAGE_NAME"'</td><td class="no-wrap">'"$INSTALLED"'</td><td class="no-wrap"><a href="'"$LINK"'">'"$VERSION"'</a></td><td class="notes">'"$CHANGELOG"'</td></tr>'
            count=$((count +1))
        fi
    fi
done

# If packages with updates found
if [[ "$count" -gt 0 ]]; then
    MESSAGE+="$MESSAGE_B"
else
    # No updates found
    MESSAGE+='No package updates found.'
fi


#------------------------------------------------------------------------------

# html footer
MESSAGE+='</tbody></table></body></html>'


echo "$MESSAGE" > "$PKG_UPDATES_HTML"
chmod 644 "$PKG_UPDATES_HTML"

