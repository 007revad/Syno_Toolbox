#!/bin/bash

CONFIG=/usr/syno/etc/ccc/virtualization.conf
PACKAGE_INFO=/var/packages/Virtualization/INFO
GET_KEY=/usr/syno/bin/synogetkeyvalue
SET_KEY=/usr/syno/bin/synosetkeyvalue
CPU_KEY=vmm_cpu_commit_ratio
NETWORK_KEY=max_networks

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

valid_value() {
    [[ "$1" =~ ^[1-9][0-9]{0,9}$ ]] && (( 10#$1 <= 2147483647 ))
}

key_count() {
    LC_ALL=C awk -v key="$2" '
        $0 ~ "^[[:blank:]]*" key "[[:blank:]]*=" { count++ }
        END { print count+0 }
    ' "$1"
}

without_key() {
    LC_ALL=C sed "/^[[:blank:]]*$2[[:blank:]]*=/d" "$1"
}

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

show_config() {
    local cpu networks threads
    cpu="$(read_value "$1" "$CPU_KEY")" || fail "Could not read the VMM CPU commit ratio."
    networks="$(read_value "$1" "$NETWORK_KEY")" || fail "Could not read the VMM virtual network limit."
    threads="$(getconf _NPROCESSORS_ONLN 2>/dev/null)" || threads=0
    [[ "$threads" =~ ^[1-9][0-9]*$ ]] || threads=0
    printf '{"cpu_ratio":"%s","max_networks":"%s","cpu_threads":%s}\n' "$cpu" "$networks" "$threads"
}

[[ -r "$PACKAGE_INFO" ]] || fail "Virtual Machine Manager is not installed."
[[ -f "$CONFIG" && ! -L "$CONFIG" && -r "$CONFIG" ]] ||
    fail "The VMM configuration file is unavailable."
[[ -x "$GET_KEY" ]] || fail "The DSM configuration reader is unavailable."

case "$1" in
    check)
        show_config "$CONFIG"
        exit 0
        ;;
    update)
        IFS=' ' read -r key value extra || fail "No VMM setting was submitted."
        [[ -z "$extra" ]] || fail "Invalid VMM setting request."
        ;;
    *) fail "Unknown VMM configuration action." ;;
esac

case "$key" in
    "$CPU_KEY"|"$NETWORK_KEY") ;;
    *) fail "Unknown VMM setting." ;;
esac
if [[ "$value" != automatic ]]; then
    valid_value "$value" || fail "Enter a whole number from 1 to 2147483647."
    [[ -x "$SET_KEY" ]] || fail "The DSM configuration writer is unavailable."
fi

# Lock the configuration directory for Toolbox edits. Keep the staged file
# on the same filesystem so VMM readers see either complete version.
exec 9<"${CONFIG%/*}" || fail "Could not open the VMM configuration directory."
flock -x -w 10 9 || fail "Could not lock the VMM configuration."
work_dir="$(mktemp -d "${CONFIG%/*}/.toolbox-vmm.XXXXXX")" ||
    fail "Could not stage the VMM configuration."
trap 'rm -f -- "$work_dir/original" "$work_dir/updated" "$work_dir/unrelated-before" "$work_dir/unrelated-after"; rmdir -- "$work_dir"' EXIT
trap 'exit 1' HUP INT TERM

original="$work_dir/original"
updated="$work_dir/updated"
cp -p -- "$CONFIG" "$original" || fail "Could not copy the VMM configuration."
current="$(read_value "$original" "$key")" || fail "Could not read the current VMM setting."
if [[ "$current" == "$value" ]]; then
    show_config "$original"
    exit 0
fi

cp -p -- "$original" "$updated" || fail "Could not stage the VMM configuration."
if [[ "$value" == automatic || "$current" == invalid ]]; then
    # Remove only assignments to the selected key, including any duplicates.
    without_key "$original" "$key" > "$updated" ||
        fail "Could not remove the VMM override."
fi
if [[ "$value" != automatic ]]; then
    "$SET_KEY" "$updated" "$key" "$value" >/dev/null ||
        fail "Could not write the VMM override."
fi
verified="$(read_value "$updated" "$key")" || fail "Could not verify the VMM override."
[[ "$verified" == "$value" ]] || fail "The staged VMM setting did not pass verification."
if ! without_key "$original" "$key" > "$work_dir/unrelated-before" ||
   ! without_key "$updated" "$key" > "$work_dir/unrelated-after" ||
   ! cmp -s "$work_dir/unrelated-before" "$work_dir/unrelated-after"; then
    fail "The staged edit changed other VMM configuration lines."
fi
chown --reference="$original" "$updated" && chmod --reference="$original" "$updated" ||
    fail "Could not preserve the VMM configuration permissions."
result="$(show_config "$updated")" || exit 1

cmp -s "$CONFIG" "$original" || fail "The VMM configuration changed during the edit. Try again."
backup="${CONFIG}.Syno_Toolbox.bak"
mv -fT -- "$original" "$backup" || fail "Could not back up the VMM configuration."
cmp -s "$CONFIG" "$backup" || fail "The VMM configuration changed during the edit. Try again."
mv -fT -- "$updated" "$CONFIG" || fail "Could not replace the VMM configuration."
printf '%s\n' "$result"
