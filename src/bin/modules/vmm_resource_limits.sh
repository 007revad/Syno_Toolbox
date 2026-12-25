#!/bin/bash
#-----------------------------------------------------------------------
# vmm_resource_limits.sh
#
# Sets or removes two undocumented overrides in VMM's virtualization.conf:
#   vmm_cpu_commit_ratio  - vCPUs VMM allows per logical CPU thread
#   max_networks          - maximum number of virtual networks
#
# Usage:
#   vmm_resource_limits.sh check     show the values VMM is using now
#   vmm_resource_limits.sh update    apply the values saved in toolbox.conf
#   vmm_resource_limits.sh restore   put the two settings back as they were
#                                    before the first update
#
# update reads these keys from toolbox.conf (written by Syno_Toolbox's Save):
#   vmm_resource_limits_cpu_ratio
#   vmm_resource_limits_max_networks
# A key that is empty or missing means "automatic": the override is removed
# from virtualization.conf so VMM uses its own default.
#
# Everything the user needs to see is printed to stdout, because Save
# only captures stdout.
#-----------------------------------------------------------------------

PKG_ROOT="/var/packages/Syno_Toolbox"
CONFIG=/usr/syno/etc/ccc/virtualization.conf
PACKAGE_INFO=/var/packages/Virtualization/INFO
GET_KEY=/usr/syno/bin/synogetkeyvalue
SET_KEY=/usr/syno/bin/synosetkeyvalue
CPU_KEY=vmm_cpu_commit_ratio
NETWORK_KEY=max_networks
MAX_VALUE=2147483647

dsm="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)"
if [[ $dsm -lt "7" ]]; then
    echo "DSM $dsm not supported"
    exit
fi

VAR_DIR="${PKG_ROOT}/var"
TOOLBOX_CONF="${VAR_DIR}/toolbox.conf"

fail() {
    printf '%s\n' "$1"
    exit 1
}

valid_value() {
    [[ "$1" =~ ^[1-9][0-9]{0,9}$ ]] && (( 10#$1 <= MAX_VALUE ))
}

key_count() {
    LC_ALL=C awk -v key="$2" '
        $0 ~ "^[[:blank:]]*" key "[[:blank:]]*=" { count++ }
        END { print count+0 }
    ' "$1"
}

# Delete every assignment of key $2 from file $1, in place
remove_key() {
    LC_ALL=C sed -i "/^[[:blank:]]*$2[[:blank:]]*=/d" "$1"
}

# Prints "automatic" (key absent), the number, or "invalid" (bad or duplicate)
read_value() {
    local count value
    count="$(key_count "$1" "$2")" || return 1
    case "$count" in
        0) printf 'automatic\n' ;;
        1)
            value="$("$GET_KEY" "$1" "$2")" || return 1
            if valid_value "$value"; then
                printf '%s\n' "$value"
            else
                printf 'invalid\n'
            fi
            ;;
        *) printf 'invalid\n' ;;
    esac
}

cpu_threads() {
    local threads
    threads="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
    if ! [[ "$threads" =~ ^[1-9][0-9]*$ ]]; then
        threads="$(grep -c '^processor' /proc/cpuinfo 2>/dev/null)"
    fi
    [[ "$threads" =~ ^[1-9][0-9]*$ ]] || threads=0
    printf '%s\n' "$threads"
}

show_config() {
    local cpu networks threads line
    cpu="$(read_value "$1" "$CPU_KEY")" || fail "Could not read the VMM CPU commit ratio"
    networks="$(read_value "$1" "$NETWORK_KEY")" || fail "Could not read the VMM virtual network limit"
    threads="$(cpu_threads)"
    line="CPU Ratio: $cpu   CPU Threads: $threads"
    if [[ "$cpu" =~ ^[1-9][0-9]*$ && "$threads" -gt 0 ]]; then
        line+="   vCPU limit (threads x ratio): $(( threads * cpu ))"
    fi
    line+="   Max Networks: $networks"
    echo "$line"
}

# Value saved in toolbox.conf for field $1. Prints nothing when it is empty
# or missing (= automatic). Returns 1 if it is not a valid number.
conf_value() {
    local v
    v="$("$GET_KEY" "$TOOLBOX_CONF" "vmm_resource_limits_$1" 2>/dev/null)"
    v="${v//[[:space:]]/}"
    if [[ -n "$v" ]]; then
        valid_value "$v" || return 1
        printf '%s\n' "$v"
    fi
    return 0
}

# apply_settings <cpu ratio or empty> <max networks or empty> <make .orig 0|1> <message>
# Empty means automatic (override removed). The edit is staged in a temp file
# in the same folder, checked, then moved over virtualization.conf, so VMM
# only ever sees a complete file.
apply_settings() {
    local want_cpu="${1:-automatic}" want_net="${2:-automatic}" make_orig="$3" msg="$4"
    local original updated cur_cpu cur_net verified

    exec 9<"${CONFIG%/*}" || fail "Could not open the VMM configuration directory"
    flock -x -w 10 9 || fail "Could not lock the VMM configuration"
    work_dir="$(mktemp -d "${CONFIG%/*}/.toolbox-vmm.XXXXXX")" ||
        fail "Could not stage the VMM configuration"
    trap 'rm -rf -- "$work_dir"' EXIT
    trap 'exit 1' HUP INT TERM

    original="$work_dir/original"
    updated="$work_dir/updated"
    cp -p -- "$CONFIG" "$original" || fail "Could not copy the VMM configuration"
    cur_cpu="$(read_value "$original" "$CPU_KEY")" || fail "Could not read the current VMM setting"
    cur_net="$(read_value "$original" "$NETWORK_KEY")" || fail "Could not read the current VMM setting"

    if [[ "$cur_cpu" == "$want_cpu" && "$cur_net" == "$want_net" ]]; then
        echo "No change needed. $(show_config "$original")"
        return 0
    fi

    cp -p -- "$original" "$updated" || fail "Could not stage the VMM configuration"
    if [[ "$cur_cpu" != "$want_cpu" ]]; then
        remove_key "$updated" "$CPU_KEY" || fail "Could not remove the VMM override"
        if [[ "$want_cpu" != automatic ]]; then
            "$SET_KEY" "$updated" "$CPU_KEY" "$want_cpu" >/dev/null ||
                fail "Could not write the VMM override"
        fi
    fi
    if [[ "$cur_net" != "$want_net" ]]; then
        remove_key "$updated" "$NETWORK_KEY" || fail "Could not remove the VMM override"
        if [[ "$want_net" != automatic ]]; then
            "$SET_KEY" "$updated" "$NETWORK_KEY" "$want_net" >/dev/null ||
                fail "Could not write the VMM override"
        fi
    fi

    verified="$(read_value "$updated" "$CPU_KEY")" || fail "Could not verify the VMM override"
    [[ "$verified" == "$want_cpu" ]] || fail "The staged VMM setting did not pass verification"
    verified="$(read_value "$updated" "$NETWORK_KEY")" || fail "Could not verify the VMM override"
    [[ "$verified" == "$want_net" ]] || fail "The staged VMM setting did not pass verification"

    # Nothing except these two keys may differ
    if ! cp -p -- "$original" "$work_dir/unrelated-before" ||
       ! cp -p -- "$updated" "$work_dir/unrelated-after"; then
        fail "Could not stage the VMM configuration"
    fi
    remove_key "$work_dir/unrelated-before" "$CPU_KEY"
    remove_key "$work_dir/unrelated-before" "$NETWORK_KEY"
    remove_key "$work_dir/unrelated-after" "$CPU_KEY"
    remove_key "$work_dir/unrelated-after" "$NETWORK_KEY"
    cmp -s "$work_dir/unrelated-before" "$work_dir/unrelated-after" ||
        fail "The staged edit changed other VMM configuration lines"

    if ! chown --reference="$original" "$updated" || ! chmod --reference="$original" "$updated"; then
        fail "Could not preserve the VMM configuration permissions"
    fi

    cmp -s "$CONFIG" "$original" || fail "The VMM configuration changed during the edit. Try again"

    # One clean copy from before Syno_Toolbox first changed anything, kept
    # until restore. .Syno_Toolbox.bak is just the previous version.
    if [[ "$make_orig" == 1 && ! -f "${CONFIG}.orig" ]]; then
        cp -p -- "$original" "${CONFIG}.orig" || fail "Could not back up the VMM configuration"
    fi
    mv -fT -- "$original" "${CONFIG}.Syno_Toolbox.bak" || fail "Could not back up the VMM configuration"
    cmp -s "$CONFIG" "${CONFIG}.Syno_Toolbox.bak" || fail "The VMM configuration changed during the edit. Try again"
    mv -fT -- "$updated" "$CONFIG" || fail "Could not replace the VMM configuration"
    echo "$msg $(show_config "$CONFIG")"
}

[[ -r "$PACKAGE_INFO" ]] || { echo "Virtual Machine Manager is not installed"; exit; }
[[ -f "$CONFIG" && ! -L "$CONFIG" && -r "$CONFIG" ]] ||
    fail "The VMM configuration file is unavailable"
[[ -x "$GET_KEY" ]] || fail "DSM's synogetkeyvalue is unavailable"

case "${1:-}" in
    check)
        show_config "$CONFIG"
        exit 0
        ;;
    update)
        [[ -x "$SET_KEY" ]] || fail "DSM's synosetkeyvalue is unavailable"
        want_cpu="$(conf_value cpu_ratio)" ||
            fail "CPU commit ratio must be a whole number from 1 to $MAX_VALUE, or empty for automatic"
        want_net="$(conf_value max_networks)" ||
            fail "Maximum virtual networks must be a whole number from 1 to $MAX_VALUE, or empty for automatic"
        apply_settings "$want_cpu" "$want_net" 1 "VMM configuration updated."
        ;;
    restore)
        if [[ ! -f "${CONFIG}.orig" ]]; then
            echo "Nothing to restore"
            exit 0
        fi
        [[ -x "$SET_KEY" ]] || fail "DSM's synosetkeyvalue is unavailable"
        # A setting that is absent (or unusable) in the saved copy goes back
        # to automatic, i.e. its line is removed rather than set to a blank
        want_cpu="$(read_value "${CONFIG}.orig" "$CPU_KEY")"
        want_net="$(read_value "${CONFIG}.orig" "$NETWORK_KEY")"
        [[ "$want_cpu" == invalid ]] && want_cpu=automatic
        [[ "$want_net" == invalid ]] && want_net=automatic
        apply_settings "$want_cpu" "$want_net" 0 "VMM configuration restored."
        rm -f -- "${CONFIG}.orig"
        ;;
    *) fail "Unknown VMM configuration action" ;;
esac
