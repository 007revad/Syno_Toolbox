#!/bin/bash
#----------------------------------------------------------
# Syno_Toolbox package - API CGI
# Structure ported directly from CPUTemp's api.cgi (verified working
# pattern) - same header block, urldecode/parse_kv, json_response,
# run_privileged. Only the action cases differ.
#----------------------------------------------------------

# --------- 1. Common variables and path calculations -------------

PKG_NAME="Syno_Toolbox"
PKG_ROOT="/var/packages/${PKG_NAME}"
TARGET_DIR="${PKG_ROOT}/target"
BIN_DIR="${TARGET_DIR}/bin"
UI_DIR="${TARGET_DIR}/ui"

dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -ge 7 ]]; then
    VAR_DIR="${PKG_ROOT}/var"
else
    VAR_DIR="${PKG_ROOT}/etc"
fi

LOG_FILE="${VAR_DIR}/api.log"

API_SCRIPT="${BIN_DIR}/synotoolbox_api.sh"

# SRM has no python3 (and no bash on its PATH): python 2.7 is "python".
# $BASH is the full path of the bash running this script.
PYTHON_BIN="$(command -v python3 || command -v python)"

touch "${LOG_FILE}"
chmod 644 "${LOG_FILE}"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "${LOG_FILE}"
}

# --------- 2. Parsing URL-encoded parameters --------------------
# (Moved ahead of header output - which action we're serving now
# decides which Content-Type header goes out in step 3, so ACTION
# has to be known first. Nothing here changed, only its position.)

urldecode() { : "${*//+/ }"; echo -e "${_//%/\\x}"; }
declare -A PARAM
parse_kv() {
    local kv_pair key val
    IFS='&' read -ra kv_pair <<< "$1"
    for pair in "${kv_pair[@]}"; do
        IFS='=' read -r key val <<< "${pair}"
        key="$(urldecode "${key}")"
        val="$(urldecode "${val}")"
        PARAM["${key}"]="${val}"
    done
}

# --------- 2a. JSON/privilege helpers ----------------------------
# Moved ahead of the REQUEST_METHOD case below (they used to live
# further down, after header output) - receive_backup's raw-body
# intercept inside that case needs run_privileged_stdin and
# json_response available before it runs, since it has to act on the
# POST body before the generic (unsafe-for-binary) read touches it.
# Nothing about these functions changed, only their position.

json_response() {
    local ok="$1" msg="$2" data="$3"
    local msg_json
    msg_json=$(echo "$msg" | "$PYTHON_BIN" -c 'import json,sys; print(json.dumps(sys.stdin.read().strip()))')
    if [ -z "$data" ]; then
        echo "{\"success\":$ok, \"message\":$msg_json, \"result\":null}"
    else
        echo "{\"success\":$ok, \"message\":$msg_json, \"result\":$data}"
    fi
}

HELPER="${BIN_DIR}/helper/synotoolbox-helper"

run_privileged() {
    # DSM 7's package CGI runs sandboxed enough to need real escalation
    # (setuid helper); DSM 6 doesn't - confirmed against Drive Info's
    # existing dsm-version branch (sudo on >=7, plain bash on 6, for its
    # SMART script). Same split applied here, minus the helper on DSM 6
    # since it was never built/installed for that version.
    if [[ "$dsm" -ge 7 ]]; then
        RUN_OUT=$("$HELPER" "$@" 2>>"${LOG_FILE}")
    else
        RUN_OUT=$("$BASH" "$API_SCRIPT" "$@" 2>>"${LOG_FILE}")
    fi
    RUN_RC=$?
}

run_privileged_stdin() {
    # Send password via stdin so the password is not visible via ps
    local pw="$1"; shift
    if [[ "$dsm" -ge 7 ]]; then
        RUN_OUT=$(printf '%s' "$pw" | "$HELPER" "$@" 2>>"${LOG_FILE}")
    else
        RUN_OUT=$(printf '%s' "$pw" | "$BASH" "$API_SCRIPT" "$@" 2>>"${LOG_FILE}")
    fi
    RUN_RC=$?
}

# --------- 2c. Who may call this -----------------------------------
# api.cgi is reachable without being logged in to DSM, and these actions can
# read shares, scan the network and run things as root, so every action must
# be called by a logged in DSM administrator, except the ones listed in
# the gate below (and receive_backup, which is answered above and is guarded
# by its own shared secret).
#  - Who is calling: /usr/syno/synoman/webman/modules/authenticate.cgi prints
#    the logged in user's name. DSM validates the session itself, from the
#    session cookie plus the X-SYNO-TOKEN header the DSM desktop sends. With
#    no valid session it prints nothing.
#  - Is it an administrator: the name is in the "administrators" line of
#    /etc/group (world readable; the CGI user can't run synogroup).
#    Local accounts only.
#  - Any failure, or anything unexpected, is "not authorised".

is_admin() {
    # $1 = user name, any characters. It goes in through the environment, not
    # awk -v, so awk doesn't process escapes in it, and it is only compared.
    U="$1" awk -F: '
        $1=="administrators" {
            n=split($4,a,",")
            for (i=1;i<=n;i++) if (a[i]==ENVIRON["U"]) found=1
        }
        END { exit !found }' /etc/group
}

require_auth() {
    local user
    user=$(/usr/syno/synoman/webman/modules/authenticate.cgi 2>/dev/null | head -n1)

    # DSM user names can contain spaces and other characters (e.g. "DS Admin"),
    # so only reject an empty name or one with control characters.
    if [[ -n "$user" && ! "$user" =~ [[:cntrl:]] ]]; then
        if is_admin "$user"; then
            return 0
        fi
        log "[ERROR] ${ACTION}: not authorised (user=${user} is not an administrator)"
    else
        log "[ERROR] ${ACTION}: not authorised (no valid DSM session)"
    fi
    json_response false "Not authorised" ""
    exit 0
}

case "$REQUEST_METHOD" in
POST)
    # receive_backup is intercepted here, before the generic POST_DATA
    # read below - `read -r -n "$CONTENT_LENGTH"` is fine for
    # URL-encoded form fields, but bash's `read` corrupts embedded NUL
    # bytes, which a binary .dss backup file will contain. This action
    # is detected from QUERY_STRING specifically (not the body) so it
    # can be handled before the body is touched at all: it streams
    # stdin straight to a temp file via `head -c`, untouched by `read`.
    # filename/action arrive via QUERY_STRING, the shared secret via a
    # custom header (X-Toolbox-Secret) rather than a form field - same
    # reasoning, kept out of anything that assumes URL-encoded text.
    if [[ "$QUERY_STRING" == *"action=receive_backup"* ]]; then
        parse_kv "${QUERY_STRING}"
        ACTION="${PARAM[action]}"
        FILENAME="${PARAM[filename]}"
        FILENAME="${FILENAME//[[:cntrl:]]/}"   # Strip control characters
        SECRET="${HTTP_X_TOOLBOX_SECRET:-}"
        # Optional SHA-256 of the file as the sender read it (older senders
        # don't send one). Checked by receive_backup before the file is kept.
        SENDER_SHA256="${HTTP_X_TOOLBOX_SHA256:-}"

        log "Request: ACTION=${ACTION} filename=${FILENAME}"
        echo "Content-Type: application/json; charset=utf-8"
        echo ""

        if [[ -z "$FILENAME" || ! "$FILENAME" =~ ^[A-Za-z0-9._+-]+$ || "$FILENAME" == .* ]]; then
            json_response false "Invalid filename" ""
            exit 0
        fi
        if [[ -z "$SECRET" ]]; then
            json_response false "Missing shared secret" ""
            exit 0
        fi
        if [[ -n "$SENDER_SHA256" && ! "$SENDER_SHA256" =~ ^[0-9a-fA-F]{64}$ ]]; then
            json_response false "Invalid checksum header" ""
            exit 0
        fi
        SENDER_SHA256="${SENDER_SHA256,,}"

        CONTENT_LENGTH=${CONTENT_LENGTH:-0}
        if [[ "$CONTENT_LENGTH" -le 0 ]]; then
            json_response false "Empty upload" ""
            exit 0
        fi

        TMP_FILE="$(mktemp "${VAR_DIR}/recv_XXXXXX.tmp")"
        head -c "$CONTENT_LENGTH" > "$TMP_FILE"

        # If the sender's connection dropped part-way, head -c stops at EOF
        # and we would otherwise store a truncated .dss that looks like a
        # good backup. Refuse anything shorter than the declared length.
        GOT_BYTES="$(wc -c < "$TMP_FILE" | tr -d ' ')"
        if [[ "$GOT_BYTES" -ne "$CONTENT_LENGTH" ]]; then
            rm -f "$TMP_FILE" 2>/dev/null
            log "[ERROR] receive_backup ${FILENAME}: incomplete upload (${GOT_BYTES} of ${CONTENT_LENGTH} bytes)"
            json_response false "Upload incomplete: received ${GOT_BYTES} of ${CONTENT_LENGTH} bytes" ""
            exit 0
        fi

        # Secret on the first stdin line, checksum (if any) on the second -
        # neither ever appears on a command line.
        run_privileged_stdin "${SECRET}"$'\n'"${SENDER_SHA256}" receive_backup "$FILENAME" "$TMP_FILE"
        rm -f "$TMP_FILE" 2>/dev/null  # belt-and-braces - receive_backup itself moves/removes it

        if [ "$RUN_RC" -ne 0 ]; then
            log "[ERROR] receive_backup ${FILENAME} failed (rc=${RUN_RC}): ${RUN_OUT}"
            # receive_backup prints its own JSON reply before exiting 1;
            # pass that through as is instead of wrapping it in another
            # message (which made senders show "failed: {\").
            if [[ "$RUN_OUT" == "{"* ]]; then
                echo "$RUN_OUT"
            else
                json_response false "${RUN_OUT:-Failed to receive backup}" ""
            fi
        else
            echo "$RUN_OUT"
        fi
        exit 0
    fi

    CONTENT_LENGTH=${CONTENT_LENGTH:-0}
    if [ "$CONTENT_LENGTH" -gt 0 ]; then
        read -r -n "$CONTENT_LENGTH" POST_DATA
    else
        POST_DATA=""
    fi
    parse_kv "${POST_DATA}"
    ;;
GET)
    parse_kv "${QUERY_STRING}"
    ;;
*)
    log "Unsupported METHOD: ${REQUEST_METHOD}"
    echo "Content-Type: application/json; charset=utf-8"
    echo ""
    echo '{"success":false,"message":"Unsupported METHOD","result":null}'
    exit 0
    ;;
esac

ACTION="${PARAM[action]}"
ACTION="${ACTION//[[:cntrl:]]/}"   # Strip control characters
log "Request: ACTION=${ACTION}"

# --------- 3. HTTP header output --------------------------------
# pkgupdateshtml loads straight into an iframe (main.js's Packages tab),
# so it needs a real text/html document, not the JSON envelope every
# other action returns - everything else keeps the original header set.

if [[ "$ACTION" == "pkgupdateshtml" || "$ACTION" == "cpuusagehtml" ]]; then
    echo "Content-Type: text/html; charset=utf-8"
    echo ""
else
    echo "Content-Type: application/json; charset=utf-8"
    echo "Access-Control-Allow-Origin: *"
    echo "Access-Control-Allow-Methods: GET, POST"
    echo "Access-Control-Allow-Headers: Content-Type"
    echo ""
fi

# --------- 4. Action processing ----------------------------------

# Open to anyone: init (no data), pingtoolbox (how other Toolbox NAS find this
# one), and the Packages and CPU Usage tabs, which load in an iframe and so
# can't send DSM's X-SYNO-TOKEN header.
case "$ACTION" in
init|pingtoolbox|pkgupdateshtml|cpuusagehtml) ;;
*) require_auth ;;
esac


case "${ACTION}" in
init)
    log "----------------------------------------"
    log "Web UI opened/refreshed"
    echo '{"success":true,"message":"init"}'
    ;;

getstate)
    run_privileged getstate
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] getstate failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not read module state" ""
    else
        # dsm_build is a sibling to "result", not part of it - so this
        # bypasses json_response's generic shape (message/result only)
        # rather than smuggling it into synotoolbox_api.sh's own
        # getstate output, which would double-wrap once json_response
        # nests that under "result" too. Lets main.js gate config_backup's
        # "Monthly" Frequency option - DSM only gained a separate
        # Monthly repeat mode in Task Scheduler from build 64570 onward
        # (see task_setup.sh's header). Falls back to 0 (treated as
        # unsupported - the safer default) if this key isn't where
        # expected - ASSUMPTION not independently confirmed the way
        # majorversion is.
        DSM_BUILD="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildnumber 2>/dev/null)"
        [[ "$DSM_BUILD" =~ ^[0-9]+$ ]] || DSM_BUILD=0
        echo "{\"success\":true, \"message\":\"\", \"result\":${RUN_OUT}, \"dsm_build\":${DSM_BUILD}}"
    fi
    ;;

listvolumes)
    run_privileged listvolumes
    if [ "$RUN_RC" -ne 0 ]; then
        log "[ERROR] listvolumes failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not list volumes" ""
    else
        json_response true "" "${RUN_OUT}"
    fi
    ;;

listwoldevices)
    run_privileged listwoldevices
    if [ "$RUN_RC" -ne 0 ]; then
        log "[ERROR] listwoldevices failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not list WOL devices" ""
    else
        json_response true "" "${RUN_OUT}"
    fi
    ;;

discoverwol)
    run_privileged discoverwol
    if [ "$RUN_RC" -ne 0 ]; then
        log "[ERROR] discoverwol failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not start WOL device discovery" ""
    else
        json_response true "" "${RUN_OUT}"
    fi
    ;;

wolscanstatus)
    run_privileged wolscanstatus
    if [ "$RUN_RC" -ne 0 ]; then
        log "[ERROR] wolscanstatus failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not get WOL scan status" ""
    else
        json_response true "" "${RUN_OUT}"
    fi
    ;;

listsatellites)
    # Mesh satellites are SRM only (SRM's majorversion is 5)
    if [[ "$dsm" -ge 6 ]]; then
        json_response true "" "[]"
    else
        run_privileged listsatellites
        if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
            log "[ERROR] listsatellites failed (rc=${RUN_RC}): ${RUN_OUT}"
            json_response false "Could not list satellites" ""
        else
            echo "$RUN_OUT"
        fi
    fi
    ;;

satelliteinfo)
    run_privileged satelliteinfo "${PARAM[serial]}"
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] satelliteinfo failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not read satellite information" ""
    else
        echo "$RUN_OUT"
    fi
    ;;

listshares)
    run_privileged listshares
    if [ "$RUN_RC" -ne 0 ]; then
        log "[ERROR] listshares failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not list shared folders" ""
    else
        json_response true "" "${RUN_OUT}"
    fi
    ;;

listfolder)
    FOLDER_PATH="${PARAM[path]}"
    run_privileged listfolder "$FOLDER_PATH"
    if [ "$RUN_RC" -ne 0 ]; then
        log "[ERROR] listfolder ${FOLDER_PATH} failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Could not list folder" ""
    else
        json_response true "" "${RUN_OUT}"
    fi
    ;;

discovernas)
    run_privileged discovernas
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] discovernas failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Discovery failed" ""
    else
        echo "$RUN_OUT"
    fi
    ;;

pingtoolbox)
    # Unauthenticated identity probe - answered by any NAS running
    # Syno_Toolbox so other instances' discovertoolboxnas can find it.
    # Deliberately read-only and unauthenticated (like discovernas/
    # wolscanstatus): reveals nothing beyond "this package is installed
    # and reachable here", never gated behind the shared secret - that
    # only guards receive_backup's actual write.
    HOST_JSON="$(hostname 2>/dev/null | "$PYTHON_BIN" -c 'import json,sys; print(json.dumps(sys.stdin.read().strip()))')"
    echo "{\"success\":true,\"toolbox\":true,\"hostname\":${HOST_JSON}}"
    ;;

discovertoolboxnas)
    run_privileged discovertoolboxnas
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] discovertoolboxnas failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Discovery failed" ""
    else
        echo "$RUN_OUT"
    fi
    ;;

pkgupdateshtml)
    # Read directly rather than through run_privileged/the helper - this
    # is a plain file read, not a privileged operation, as long as
    # pkg_updates.sh leaves the file world-readable (see its chmod after
    # writing PKG_UPDATES_HTML). Loaded straight into main.js's Packages
    # tab iframe, so on any problem this echoes a plain HTML fallback
    # instead of the usual JSON error envelope - an iframe can't parse
    # JSON as its document.
    PKG_UPDATES_HTML="${UI_DIR}/pkg_updates.html"
    if [[ -r "$PKG_UPDATES_HTML" ]]; then
        cat "$PKG_UPDATES_HTML"
    else
        # Same spinner as main.js's own loading indicators (toolbar
        # status and the Refresh-triggered placeholder in the Packages
        # panel), so this doesn't look like a different, unrelated
        # loading state.
        log "[ERROR] pkgupdateshtml: ${PKG_UPDATES_HTML} missing or unreadable"
        echo '<!DOCTYPE html><html><head><meta charset="utf-8"><style>
body {font-family: sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; color: #888; font-size: 13px;}
img {margin-right: 10px;}
</style></head>
<body><img src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="28" height="28">Loading&hellip;</body></html>'
    fi
    ;;

cpuusagehtml)
    # Read directly rather than through run_privileged/the helper - same
    # reasoning as pkgupdateshtml: a plain file read, not a privileged
    # operation. Unlike pkg_updates.html (which lives in the world-
    # writable VAR_DIR and is only ever read here), cpu_chart.html lives
    # under TARGET_DIR specifically so it isn't sitting in a directory
    # any local account can write to - see cpu_usage.sh/generate_cpu_chart.sh
    # for that reasoning. Loaded straight into main.js's CPU Usage tab
    # iframe, so on any problem this echoes a plain HTML fallback instead
    # of the usual JSON error envelope - an iframe can't parse JSON as
    # its document.
    #
    # main.js only requests this action when cpu_usage is enabled (see
    # its id==='cpu_usage' special-casing), so the only case reaching
    # this "else" branch is: enabled, but cpu_usage.sh's Task Scheduler
    # task hasn't produced a first sample yet. Nothing on this page ever
    # triggers that sample itself, so the fallback says so plainly
    # instead of showing a spinner that implies something is about to
    # resolve on its own.
    CPU_CHART_HTML="${TARGET_DIR}/ui/cpu_chart.html"
    if [[ -r "$CPU_CHART_HTML" ]]; then
        cat "$CPU_CHART_HTML"
    else
        log "[INFO] cpuusagehtml: ${CPU_CHART_HTML} not yet generated"
        echo '<!DOCTYPE html><html><head><meta charset="utf-8"><style>
body {font-family: sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; color: #888; font-size: 13px; text-align: center; padding: 0 24px;}
</style></head>
<body>No CPU usage data yet - waiting for the first scheduled sample.</body></html>'
    fi
    ;;

seedcpuusage)
    run_privileged run cpu_usage_seed
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] seedcpuusage failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Failed to seed CPU usage log" ""
    else
        echo "$RUN_OUT"
    fi
    ;;

run)
    MODULE_ID="${PARAM[module_id]}"
    if [[ "$MODULE_ID" == "enable_ssh_root" ]]; then
        ADMIN_PW="${PARAM[admin_password]}"
        if [[ -z "$ADMIN_PW" ]]; then
            json_response false "Admin password required" ""
            exit 0
        fi
        run_privileged_stdin "$ADMIN_PW" run "$MODULE_ID"
    else
        run_privileged run "$MODULE_ID"
    fi
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] run ${MODULE_ID} failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Failed to run ${MODULE_ID}" ""
    else
        echo "$RUN_OUT"
    fi
    ;;

check)
    MODULE_ID="${PARAM[module_id]}"
    run_privileged check "$MODULE_ID"
    if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
        log "[ERROR] check ${MODULE_ID} failed (rc=${RUN_RC}): ${RUN_OUT}"
        json_response false "Failed to check ${MODULE_ID}" ""
    else
        echo "$RUN_OUT"
    fi
    ;;

getlog)
    # Read-only: the last lines of one module's own log (the three backup
    # modules and Check Access from Internet). The module id is checked against a fixed list and the file
    # name is built here, so no path from the request is ever used.
    MODULE_ID="${PARAM[module_id]}"
    case "$MODULE_ID" in
    config_backup|synoboot_backup|mtd_backup|check_internet_access) ;;
    *)
        json_response false "Unknown module" ""
        exit 0
        ;;
    esac
    MOD_LOG="${VAR_DIR}/${MODULE_ID}.log"
    if [ -r "$MOD_LOG" ]; then
        LOG_TEXT="$(tail -n 500 "$MOD_LOG" 2>/dev/null)"
    else
        LOG_TEXT=""
    fi
    LOG_JSON=$(printf '%s' "$LOG_TEXT" | "$PYTHON_BIN" -c 'import json,sys; print(json.dumps(sys.stdin.read().replace("\x00","")))')
    echo "{\"success\":true, \"message\":\"\", \"result\":{\"log\":${LOG_JSON}}}"
    ;;

save)
    # PARAM[form_json] is a JSON object string built client-side by
    # main.js from every toggle/field in the panel, e.g.
    #   {"fix_size_units_enabled":"yes","seq_io_enabled":"yes","seq_io_kb":"2048"}
    FORM_JSON="${PARAM[form_json]}"
    if [ -z "$FORM_JSON" ]; then
        json_response false "No form data submitted" ""
    else
        run_privileged save "$FORM_JSON"
        if [ "$RUN_RC" -ne 0 ] || [ -z "$RUN_OUT" ]; then
            log "[ERROR] save failed (rc=${RUN_RC}): ${RUN_OUT}"
            json_response false "${RUN_OUT:-Failed to save settings}" ""
        else
            echo "$RUN_OUT"
        fi
    fi
    ;;

*)
    log "[ERROR] Invalid action: ${ACTION}"
    json_response false "Invalid action: ${ACTION}" ""
    ;;
esac

exit 0
