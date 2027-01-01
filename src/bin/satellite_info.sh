#!/usr/bin/env bash
#--------------------------------------------------------------------
# Information about SRM mesh satellites, run as root on the main router.
#
# Usage:  satellite_info.sh list
#         satellite_info.sh info <serial>
#
# Both print JSON for api.cgi. The SSH method and mesh.conf parsing are
# the same as satellite.sh in Syno_reduce_eMMC_wear.
#--------------------------------------------------------------------

MESH=/usr/syno/etc/mesh/mesh.conf
MODE=/usr/syno/etc/mesh/mesh_mode.conf
KEY=/usr/syno/etc/mesh/ssh/privatekeys/id_rsa
PKG_DIR=/var/packages/Syno_Toolbox
BIN="$PKG_DIR/target/bin"
ETC="$PKG_DIR/etc"
TAB=$'\t'

fail() { jq -n --arg m "$1" '{success: false, message: $m}'; exit 0; }

is_main_router() { grep -q '^role=cap' "$MODE" 2>/dev/null && [[ -r $MESH ]]; }

# serial, node_id, address, model, name
satellites() {
    awk '
    function val(s) { sub(/^[^:]*:[ \t]*/, "", s); sub(/,[ \t\r]*$/, "", s); gsub(/^"|"$/, "", s); gsub(/\t/, " ", s); return s }
    /"repeater_nodes"/            { inside = 1 }
    /"wireless_backhaul_setting"/ { inside = 0 }
    !inside { next }
    /"management_addr"[ \t]*:/ { addr = val($0) }
    /"name"[ \t]*:/            { name = val($0) }
    /"node_id"[ \t]*:/         { id = val($0) }
    /"serial"[ \t]*:/          { serial = val($0) }
    /"unique"[ \t]*:/          { model = val($0) }
    /"product_version"[ \t]*:/ { if (serial != "" && addr != "")
                                     printf "%s\t%s\t%s\t%s\t%s\n", serial, id, addr, model, name
                                 serial = id = addr = model = name = "" }
    ' "$MESH"
}

# Text of one "@@name" section of the satellite's output
section() {
    printf '%s\n' "$remote_out" | awk -v want="@@$1" '/^@@/ { on = ($0 == want); next } on'
}

# Same map and rules as check_vulnerabilities in dsm_version.sh. The copy
# dsm_version.sh downloads is used if present, else the bundled one.
vulnerability_warning() {
    local build="$1" sf="$2" map b f t
    [[ $build =~ ^[0-9]+$ && $sf =~ ^[0-9]+$ ]] || return 0
    map="$ETC/synotoolbox_srm_version_map"
    [[ -s $map ]] || map="$BIN/modules/srm_version.map"
    [[ -r $map ]] || return 0
    while IFS='|' read -r b f t _; do
        [[ $b =~ ^[0-9]+$ && $f =~ ^([0-9]+|-)$ ]] || continue
        (( 10#$b == 10#$build )) || continue
        t=${t//[^0-9A-Za-z .-]/}
        [[ -n $t ]] || continue
        if [[ $f == "-" ]] || (( 10#$sf < 10#$f )); then
            echo "WARNING: At risk of critical vulnerabilities. Update to ${t:0:60} or above."
            return 0
        fi
    done < <(tr -d '\r' < "$map")
}

case "${1:-}" in
list)
    is_main_router || { echo '{"success":true,"result":[]}'; exit 0; }
    satellites | jq -R -s '{success: true, result: [
        split("\n")[] | select(length > 0) | split("\t")
        | {serial: .[0], model: .[3], name: .[4]}]}'
    ;;
info)
    serial="${2:-}"
    [[ $serial =~ ^[A-Za-z0-9]+$ ]] || fail "Bad serial number"
    is_main_router || fail "This is not the main mesh router"
    line=$(satellites | grep "^${serial}${TAB}" | head -n 1)
    [[ -n $line ]] || fail "No satellite with that serial number"
    IFS=$TAB read -r _ node_id addr _ <<< "$line"
    [[ $node_id =~ ^[0-9]+$ ]] || fail "Bad node_id in mesh.conf"
    [[ $addr =~ ^fe80:[0-9A-Fa-f:]+$ ]] || fail "Unexpected address in mesh.conf"

    # The host key is saved on first contact and must match afterwards
    hosts="$ETC/known_hosts_${serial}_${node_id}"
    strict=no
    [[ -s $hosts ]] && strict=yes
    remote_out=$(ssh -i "$KEY" -o BatchMode=yes -o ConnectTimeout=5 \
        -o ServerAliveInterval=5 -o ServerAliveCountMax=3 \
        -o UserKnownHostsFile="$hosts" -o StrictHostKeyChecking=$strict \
        "root@${addr}%lbr0" 'sh -s' < "$BIN/satellite_remote.sh" 2>/dev/null) \
        || { echo '{"success":true,"result":{"offline":true}}'; exit 0; }

    read -r build smallfix <<< "$(section build)"
    version=$(section version)
    warning=$(vulnerability_warning "$build" "$smallfix")
    [[ -n $warning ]] && version+=$'\n'"$warning"
    version+=$'\n'"$(section update)"

    jq -n --arg version "$version" \
        --arg hardware "$(section hardware)" \
        --arg partition "$(section partition)" \
        --arg varlog "$(section varlog)" \
        --arg root "$(section root)" \
        --arg created "$(section created)" \
        '{success: true, result: {offline: false, sections: [
            {name: "SRM Version", text: $version},
            {name: "Hardware Information", text: $hardware},
            {name: "SRM System Partition Information", text: $partition},
            {name: "SRM temp logs size", text: $varlog},
            {name: "root folder size", text: $root},
            {name: "Synology Created Date", text: $created}]}}'
    ;;
*)
    fail "Usage: satellite_info.sh list | info <serial>"
    ;;
esac
