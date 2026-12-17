#!/usr/bin/env bash
# run_boot_modules.sh
# Called from start-stop-status on "start" (already running as root -
# no sudo needed here, unlike synotoolbox_api.sh which is reached via
# the unprivileged CGI).
#
# Runs every enabled module whose manifest trigger is "boot" or
# "scheduled" (scheduled modules also get a run-once-at-boot pass;
# their recurring cadence is handled separately via task_setup.sh,
# not here).

set -u

PKG_DEST="/var/packages/Syno_Toolbox/target"
MANIFEST="${PKG_DEST}/conf/modules.json"

dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -ge 7 ]]; then
    VAR_DIR="/var/packages/Syno_Toolbox//var"
else
    VAR_DIR="/var/packages/Syno_Toolbox//etc"
fi
LOG_FILE="${VAR_DIR}/toolbox.log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "${LOG_FILE}"
}

log "run_boot_modules.sh invoked"

# shellcheck source=/dev/null
source "${PKG_DEST}/bin/conf_lib.sh"
tb_init || exit 1

if ! command -v jq >/dev/null 2>&1; then
    echo "ERROR: jq not found, cannot parse modules.json" >&2
    exit 1
fi

MODULE_COUNT=$(jq '.modules | length' "$MANIFEST")

for (( i=0; i<MODULE_COUNT; i++ )); do
    id=$(jq -r ".modules[$i].id" "$MANIFEST")
    trigger=$(jq -r ".modules[$i].trigger" "$MANIFEST")
    script=$(jq -r ".modules[$i].script" "$MANIFEST")

    [[ "$trigger" == "boot" || "$trigger" == "scheduled" ]] || continue
    [[ "$(jq -r ".modules[$i].disabled // false" "$MANIFEST")" == "true" ]] && continue
    tb_requirements_unmet "$MANIFEST" "$i" && continue
    tb_is_enabled "$id" || continue

    args_json=$(jq -c ".modules[$i].run_args // []" "$MANIFEST")
    [[ "$args_json" == "null" ]] && args_json="[]"

    args=()
    while IFS= read -r arg; do
        while [[ "$arg" =~ \{([a-z_]+)\} ]]; do
            field="${BASH_REMATCH[1]}"
            value="$(tb_get "${id}_${field}" "")"
            arg="${arg//\{${field}\}/${value}}"
        done
        args+=("$arg")
    done < <(echo "$args_json" | jq -r '.[]')

    script_path="${PKG_DEST}/${script}"
    if [[ -x "$script_path" ]]; then
        # Explicit count check instead of "${args[@]:-}": the latter was
        # assumed safe on bash < 4.4 but still throws "unbound variable"
        # under set -u on Webber's DSM 6 bash for a genuinely empty
        # array - confirmed 2026-08-30. ${#arr[@]} is always safe to
        # expand under set -u regardless of bash version, even when the
        # array is empty or never populated.
        if (( ${#args[@]} )); then
            log "Running $script_path ${args[*]}"
            #echo "Syno_Toolbox: running $id ($script ${args[*]})"
            "$script_path" "${args[@]}" 2>&1
        else
            log "Running $script_path"
            #echo "Syno_Toolbox: running $id ($script)"
            "$script_path" 2>&1
        fi
    else
        log "WARNING $script_path missing or not executable"
        #echo "Syno_Toolbox: WARNING $script_path missing or not executable"
    fi
done
