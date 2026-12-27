#!/usr/bin/env bash
# shellcheck disable=SC2034
#--------------------------------------------------------------------------
# Backup Synology system configuration and copy backup to another NAS
#         Must be run as root or scheduled to run as root
#
# Works on DMS 7 and DSM 6
#
# Author: 007revad
# Date/Version: 2026-09-27 v1.1.9
#
# Github: https://github.com/007revad/Synology_Config_Backup
# Script verified at https://www.shellcheck.net/
#--------------------------------------------------------------------------

scriptver="v1.1.18-toolbox"
# v1.1.18-toolbox: deletes old backups (keeps latest N backups for the current DSM build and
# hostname) where N is the number the user selected in Settings. Never deletes the new
# backup. "Last backup" matches this NAS's name exactly. An empty export counts as failed.
# v1.1.17-toolbox: a web page (or other non-JSON reply) from a peer is logged as one short line.
# v1.1.16-toolbox: logs only to its own config_backup.log (View Log button).
# v1.1.15-toolbox: config backups send at 500 KB/s on DSM 7 and SRM (128 KB/s on
# DSM 6), and an upload that stalls is retried once at 128 KB/s.
# v1.1.14-toolbox: send rate chosen per sender and --max-time scaled to the file
# size and that rate.
# v1.1.11-toolbox: remote copy runs detached with per-target logging and
# connect/stall timeouts, so an unresponsive peer cannot hang the caller.
# v1.1.8-toolbox: added "toolbox" remote copy method - transfers via a
# peer NAS's own Syno_Toolbox receive_backup endpoint (HTTPS + shared
# secret), no DSM account/SSH key/File Station 2FA restriction needed.

if [[ $1 == "check" ]]; then
    check=yes
fi

PKG_NAME="Syno_Toolbox"
PKG_ROOT="/var/packages/${PKG_NAME}"

os_name="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf os_name)"

dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -ge 7 ]]; then
    VAR_DIR="${PKG_ROOT}/var"
else
    VAR_DIR="${PKG_ROOT}/etc"
fi
TOOLBOX_CONF="${VAR_DIR}/toolbox.conf"

# Set where to save the exported configuration file
Target_DIR="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_target_dir)"

# Check Target_DIR volume is still correct - and fix if share has moved to another volume
if [[ $os_name != "SRM" && -n "$Target_DIR" ]]; then
    "$PKG_ROOT/target/bin/check_share_volume.sh" --key=config_backup_target_dir --path="${Target_DIR:?}"
    Target_DIR="$(/usr/syno/bin/synogetkeyvalue $TOOLBOX_CONF config_backup_target_dir)"
fi

# config_backup_remote_method: "ssh" (default, requires SSH key setup for remote user),
#                               "filestation" (uses File Station API, no SSH key needed),
#                               or "toolbox" (pushes to a peer NAS's own Syno_Toolbox
#                               receive_backup endpoint - no DSM account/SSH key needed,
#                               works with 2FA-protected DSM accounts unlike filestation)
Remote_Method="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_method)"
[[ -z $Remote_Method ]] && Remote_Method="ssh"

Remote_Backup="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_backup)"
Remote_DIR="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_dir)"
Remote_IP="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_ip)"
Remote_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_port)"
Remote_User="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_user)"
Local_User="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_local_user)"

# Only needed when config_backup_remote_method="filestation"
Remote_FS_User="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_fs_user)"
Remote_FS_Pass="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_fs_pass)"
Remote_HTTPS_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_https_port)"
[[ -z $Remote_HTTPS_Port ]] && Remote_HTTPS_Port="5001"

# Only needed when config_backup_remote_method="toolbox" - remote_toolbox_port and
# remote_ip are set by main.js's discovery dropdown, not typed by hand.
Remote_Toolbox_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote_toolbox_port)"
[[ -z $Remote_Toolbox_Port ]] && Remote_Toolbox_Port="5001"

# Single shared secret used for every "toolbox"-method remote (both
# slots) - set once via Syno_Toolbox's Backup Transfer Settings modal
# and matched on every NAS involved, same simplicity as Syno_iperf3's
# approach rather than a secret per remote pair.
Shared_Secret="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_shared_secret)"

# config_backup_remote2_method: "ssh" (default, requires SSH key setup for remote2 user),
#                                "filestation" (uses File Station API, no SSH key needed),
#                                or "toolbox" (see config_backup_remote_method above)
Remote2_Method="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_method)"
[[ -z $Remote2_Method ]] && Remote2_Method="ssh"

Remote2_Backup="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_backup)"
Remote2_DIR="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_dir)"
Remote2_IP="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_ip)"
Remote2_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_port)"
Remote2_User="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_user)"
Local2_User="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_local_user2)"

# Only needed when config_backup_remote2_method="filestation"
Remote2_FS_User="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_fs_user)"
Remote2_FS_Pass="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_fs_pass)"
Remote2_HTTPS_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_https_port)"
[[ -z $Remote2_HTTPS_Port ]] && Remote2_HTTPS_Port="5001"

# Only needed when config_backup_remote2_method="toolbox"
Remote2_Toolbox_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_remote2_toolbox_port)"
[[ -z $Remote2_Toolbox_Port ]] && Remote2_Toolbox_Port="5001"

# Number of latest backups to keep
Keep_Qty="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_keep_qty)"

# Absolute path of this script (relaunched detached for the remote copy)
SCRIPT_PATH="$PKG_ROOT/target/bin/modules/synology_config_backup.sh"

#--------------------------------------------------------------------------
# This module logs only to its own file (shown by the View Log button in the
# Syno_Toolbox window). tb_log writes one timestamped line to it.
#--------------------------------------------------------------------------
MODULE_LOG="${VAR_DIR}/config_backup.log"

tb_log() {
    local msg
    msg="$(echo -e "$*" | tr '\n' ' ')"
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${msg% }" >> "$MODULE_LOG" 2>/dev/null
}

# Keep the log from growing for ever: when it passes about 500 KB only the
# last 2000 lines are kept. World-readable so the Syno_Toolbox window can show it.
tb_log_trim() {
    if [[ -f $MODULE_LOG ]] && [[ $(wc -c < "$MODULE_LOG") -gt 500000 ]]; then
        tail -n 2000 "$MODULE_LOG" > "${MODULE_LOG}.tmp" && mv "${MODULE_LOG}.tmp" "$MODULE_LOG"
    fi
    chmod 644 "$MODULE_LOG" 2>/dev/null
}

#--------------------------------------------------------------------------
# "Copying to the remote NAS is still running" marker, so the Syno_Toolbox
# window can keep its spinner going until the detached copy has finished.
# The file holds "<pid> <start epoch>". The launcher writes pid 0 just before
# it starts the detached copy (counted as running for 2 minutes), and the
# detached copy then writes its own pid and removes the file when it exits.
# A marker whose process has gone (killed, power cut) is ignored and removed.
#--------------------------------------------------------------------------
COPY_MARKER="${VAR_DIR}/copying_config_backup"

tb_copy_marker_set() {
    echo "$1 $(date +%s)" > "$COPY_MARKER" 2>/dev/null
}

# Remove the marker only if it is ours (a second copy may have started since)
tb_copy_marker_clear_own() {
    local pid rest
    read -r pid rest < "$COPY_MARKER" 2>/dev/null
    [[ $pid == "$$" ]] && rm -f "$COPY_MARKER"
}

tb_copy_running() {
    local pid started
    [[ -f $COPY_MARKER ]] || return 1
    read -r pid started < "$COPY_MARKER"
    if [[ $pid =~ ^[0-9]+$ && $started =~ ^[0-9]+$ ]]; then
        if [[ $pid -gt 0 ]]; then
            kill -0 "$pid" 2>/dev/null && return 0
        elif (( $(date +%s) - started < 120 )); then
            return 0
        fi
    fi
    [[ $(whoami) == "root" ]] && rm -f "$COPY_MARKER"
    return 1
}


if [[ $dsm -ge 7 ]]; then
    nmblookup_cmd="/usr/local/bin/nmblookup"
else
    nmblookup_cmd="/usr/bin/nmblookup"
fi

majorversion=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
minorversion=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION minorversion)
buildnumber=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildnumber)

# Set backup filename
# Append date and time to backup file
#File_Name="$( hostname )_$( date +%F_%H%M ).dss"
File_Name="$( hostname )_$( date +%F_%H%M )_${majorversion}.${minorversion}-${buildnumber}.dss"


#--------------------------------------------------------------------------
# Show if scheduled and show the latest backup
#--------------------------------------------------------------------------
if [[ $1 == "check" ]]; then
    no_task=""
    if [[ $os_name == "SRM" ]]; then
        schedule_name="Syno_Toolbox SRM Configuration Backup"
    else
        schedule_name="Syno_Toolbox DSM Configuration Backup"
    fi
    if /var/packages/Syno_Toolbox/target/bin/task_setup.sh find \
        --name="$schedule_name" | grep '"exists":true,"id":' >/dev/null; then
        echo -n "Scheduled. "
    else
        echo "Not Scheduled"
        no_task=yes
    fi
 
    host=$( hostname )
    latest_backup=""
    # Exact NAS name, so "DiskStation" doesn't pick up "DiskStation2" backups.
    # Glob order is name order, so the last match is the newest.
    name_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{4}(_[0-9]+\.[0-9]+-[0-9]+)?\.dss$'
    for f in "$Target_DIR/${host}_"*.dss; do
        base="${f##*/}"
        rest="${base#"${host}_"}"
        [[ -f $f && $rest =~ $name_re ]] && latest_backup="$base"
    done
    if [[ -n "$latest_backup" ]]; then
        echo "Last backup: $latest_backup"
    elif [[ "$no_task" != "yes" ]]; then
        echo "No backup yet"
    fi
    # The Syno_Toolbox window keeps checking while this line is shown
    if tb_copy_running; then
        echo "Copying to remote NAS..."
    fi
    exit 0
fi


#--------------------------------------------------------------------------
# Upload a file to a remote DSM via the File Station API instead of scp/SSH.
#
# Reference: Synology File Station Official API Guide
#   SYNO.API.Auth (login/logout) and SYNO.FileStation.Upload (method=upload)
#
# Uses -k (skip TLS cert verification) since most home-lab NAS use
# self-signed certs on the DSM admin port. Remove -k if the remote NAS
# has a trusted certificate.
#
# Args: ip  https_port  account  password  dest_dir  local_file_path  label
#--------------------------------------------------------------------------
fs_backup_upload() {
    local ip="$1" port="$2" account="$3" password="$4"
    local dest_dir="$5" file_path="$6" label="$7"
    local base_url="https://${ip}:${port}/webapi"
    local login_response sid upload_response success

    if ! command -v curl >/dev/null 2>&1; then
        tb_log "Error: curl not found - required for File Station API upload"
        return 1
    fi

    if [[ -z $account || -z $password ]]; then
        tb_log "Error: File Station account/password not configured for ${label}"
        return 1
    fi

    # Step 1: log in, get a session ID
    login_response=$(curl -s -k --max-time 30 "${base_url}/auth.cgi" \
        --data-urlencode "api=SYNO.API.Auth" \
        --data-urlencode "version=3" \
        --data-urlencode "method=login" \
        --data-urlencode "account=${account}" \
        --data-urlencode "passwd=${password}" \
        --data-urlencode "session=FileStation" \
        --data-urlencode "format=sid")

    sid=$(echo "$login_response" | grep -o '"sid":"[^"]*"' | cut -d'"' -f4)

    if [[ -z $sid ]]; then
        tb_log "Error: File Station login failed for ${label} (${ip})\n${login_response}"
        return 1
    fi

    # Step 2: upload the file (multipart/form-data; file part must be last)
    upload_response=$(curl -s -k --max-time 300 "${base_url}/entry.cgi" \
        -F "api=SYNO.FileStation.Upload" \
        -F "version=2" \
        -F "method=upload" \
        -F "path=${dest_dir}" \
        -F "create_parents=true" \
        -F "overwrite=true" \
        -F "_sid=${sid}" \
        -F "file=@${file_path}")

    success=$(echo "$upload_response" | grep -o '"success":[a-z]*' | cut -d':' -f2)

    # Step 3: log out regardless of upload result
    curl -s -k --max-time 15 "${base_url}/auth.cgi" \
        --data-urlencode "api=SYNO.API.Auth" \
        --data-urlencode "version=1" \
        --data-urlencode "method=logout" \
        --data-urlencode "session=FileStation" \
        --data-urlencode "_sid=${sid}" >/dev/null

    if [[ $success != "true" ]]; then
        tb_log "Error: File Station upload failed for ${label} (${ip})\n${upload_response}"
        return 1
    fi

    return 0
}


#--------------------------------------------------------------------------
# Percent-encodes a string for safe use in a URL query string - needed
# because filename can contain characters like "+" (real Synology model
# names, e.g. DS925+/DS720+) that have special meaning in a query
# string otherwise: a literal "+" is the standard convention for a
# space, and api.cgi's own urldecode() follows that convention when
# parsing QUERY_STRING - an unencoded "+" here silently becomes a space
# in the filename on the receiving end instead of surviving as "+".
#--------------------------------------------------------------------------
tb_urlencode() {
    local string="$1" length="${#1}" pos c encoded="" hex
    for (( pos=0; pos<length; pos++ )); do
        c="${string:$pos:1}"
        case "$c" in
            [a-zA-Z0-9.~_-]) encoded+="$c" ;;
            *) printf -v hex '%%%02X' "'$c"
               encoded+="$hex" ;;
        esac
    done
    printf '%s' "$encoded"
}

#--------------------------------------------------------------------------
# SHA-256 of a file, printed as 64 lowercase hex characters (nothing is
# printed if it can't be worked out). Uses sha256sum where there is one (DSM)
# and otherwise the python that ships on SRM, which has neither sha256sum nor
# md5sum. Both give identical output (checked on SRM 1.3 against the SHA-256
# test vector for "abc").
#--------------------------------------------------------------------------
tb_sha256() {
    local f="$1" out="" py
    if command -v sha256sum >/dev/null 2>&1; then
        out="$(sha256sum "$f" 2>/dev/null)"
        out="${out%% *}"
    else
        py="$(command -v python3 || command -v python)"
        if [[ -n $py ]]; then
            out="$("$py" -c 'import hashlib,sys
h=hashlib.sha256()
f=open(sys.argv[1],"rb")
b=f.read(1048576)
while b:
    h.update(b)
    b=f.read(1048576)
print(h.hexdigest())' "$f" 2>/dev/null)"
        fi
    fi
    [[ $out =~ ^[0-9a-f]{64}$ ]] && printf '%s' "$out"
}

# Write "<file>.sha256" next to a backup, in sha256sum's own format
# ("<hash>  <filename>") so `sha256sum -c`, `shasum -a 256 -c` and Windows
# tools such as OpenHashTab can verify it. Does nothing if no hash is available.
tb_write_sha256() {
    local f="$1" hash
    hash="$(tb_sha256 "$f")"
    [[ -n $hash ]] || return 0
    printf '%s  %s\n' "$hash" "${f##*/}" > "${f}.sha256"
    chown admin:administrators "${f}.sha256" 2>/dev/null
}

#--------------------------------------------------------------------------
# Upload send rate. The receiving NAS's nginx/synoscgi sometimes stalls on a
# large body that arrives too fast, and how fast is too fast depends on the
# sender. A config backup is only about 1 MB, so a low rate costs a few
# seconds:
#   DSM 7 NAS and SRM router  500 KB/s  (worked every time; 2 MB/s stalled in
#                             3 of 6 router copies)
#   DSM 6 NAS                 128 KB/s  (tested from a DS218 on DSM 6: 128 KB/s
#                             works, 192 KB/s and above stall after ~1.2 MB)
# TB_UPLOAD_RATE (curl syntax, e.g. 1m or 300k) overrides the default. An
# upload that still stalls is retried once at 128 KB/s (see tb_backup_upload).
# Sets TB_RATE (for curl) and TB_RATE_BPS (bytes per second, for --max-time).
#--------------------------------------------------------------------------
tb_upload_rate() {
    local r="${TB_UPLOAD_RATE:-}" n mult=1
    if [[ -z $r ]]; then
        if [[ $os_name != "SRM" && $dsm -lt 7 ]]; then
            r="128k"
        else
            r="500k"
        fi
    fi
    case "$r" in
        *[kK]) mult=1024 ;;
        *[mM]) mult=1048576 ;;
        *[gG]) mult=1073741824 ;;
    esac
    n="${r%[kKmMgG]}"
    if ! [[ $n =~ ^[0-9]+$ ]] || [[ $n -eq 0 ]]; then  # unusable override
        r="128k"; n=128; mult=1024
    fi
    TB_RATE="$r"
    TB_RATE_BPS=$(( n * mult ))
}


#--------------------------------------------------------------------------
# Upload a file to a peer NAS running Syno_Toolbox, via that package's own
# receive_backup endpoint (api.cgi) - a plain HTTPS POST of the raw file
# bytes, authenticated by a shared secret (set once in Syno_Toolbox's
# Backup Transfer Settings modal, matched on every NAS involved). No DSM
# account, no SSH key, and unlike Plan B's File Station API this works
# fine even if the peer's DSM account has 2FA enabled - there's no DSM
# login involved at all, only Syno_Toolbox's own package-scoped secret.
#
# Deliberately NOT multipart: api.cgi's receive_backup intercepts the
# raw POST body directly (see its own comments) rather than parsing a
# multipart boundary, since bash's normal request parsing can't safely
# handle binary content anyway. filename/action travel in the query
# string, the secret in a custom header - never in the body itself.
#
# Args: ip  https_port  secret  local_file_path  filename  label
#--------------------------------------------------------------------------
tb_backup_upload() {
    local ip="$1" port="$2" secret="$3"
    local file_path="$4" filename="$5" label="$6"
    local url response success message size maxtime

    if ! command -v curl >/dev/null 2>&1; then
        tb_log "Error: curl not found - required for Syno_Toolbox backup transfer"
        return 1
    fi

    if [[ -z $secret ]]; then
        tb_log "Error: No shared secret configured - set one in Syno_Toolbox's Backup Transfer Settings on both NAS"
        return 1
    fi

    url="https://${ip}:${port}/webman/3rdparty/Syno_Toolbox/api.cgi?action=receive_backup&filename=$(tb_urlencode "$filename")"

    # --connect-timeout stops a dead peer holding us for the full max-time;
    # --speed-limit/--speed-time abort a transfer that has stalled (less than
    # 1 KB/s for 20 s) without capping a slow-but-moving one, so --max-time
    # can stay generous.
    local t0 rc
    tb_upload_rate
    size=$(wc -c < "$file_path" | tr -d ' ')
    maxtime=$(( size / TB_RATE_BPS * 3 / 2 + 60 ))
    # Send the file's SHA-256 so the receiver can check what it got before it
    # keeps it. An older receiver ignores the header (no check, still stored).
    local sha hdr=()
    sha="$(tb_sha256 "$file_path")"
    [[ -n $sha ]] && hdr=(-H "X-Toolbox-Sha256: ${sha}")
    # --limit-rate: see tb_upload_rate. --max-time is the time the file needs at
    # that rate plus 50% and a minute, so a slow-but-moving upload is not cut off.
    local attempt=1 retry_note="" rate_try="$TB_RATE" bps_try="$TB_RATE_BPS" t_all
    t_all=$(date +%s)
    while :; do
        maxtime=$(( size / bps_try * 3 / 2 + 60 ))
        t0=$(date +%s)
        response=$(curl -s -k --connect-timeout 10 --max-time "$maxtime" \
            --limit-rate "$rate_try" \
            --speed-limit 1024 --speed-time 20 -X POST \
            -H "X-Toolbox-Secret: ${secret}" \
            ${hdr[@]+"${hdr[@]}"} \
            --data-binary "@${file_path}" \
            "$url")
        rc=$?
        # curl exit 28 = timed out or stalled. The receiver's nginx/synoscgi
        # sometimes stalls a body that arrives too fast, and it discards an
        # incomplete upload, so one retry at a slow rate is safe.
        if [[ $rc -eq 28 && $attempt -eq 1 && $bps_try -gt 131072 ]]; then
            tb_log "Syno_Toolbox transfer to ${label} (${ip}) stalled after $(( $(date +%s) - t0 ))s (rate limit ${rate_try}) - retrying once at 128 KB/s"
            attempt=2; rate_try="128k"; bps_try=131072
            retry_note=", retried at 128 KB/s"
            sleep 2
            continue
        fi
        break
    done
    UPLOAD_SECS=$(( $(date +%s) - t_all ))

    if [[ $rc -ne 0 ]]; then
        tb_log "Error: Syno_Toolbox transfer to ${label} (${ip}) failed: curl exit ${rc} after ${UPLOAD_SECS}s (peer not responding or transfer stalled)"
        return 1
    fi

    success=$(echo "$response" | grep -o '"success":[a-z]*' | cut -d':' -f2)

    if [[ $success != "true" ]]; then
        message=$(echo "$response" | grep -o '"message":"[^"]*"' | cut -d'"' -f4)
        if [[ -z $message ]]; then
            if [[ ${response,,} == *"<html"* || ${response,,} == *"<!doctype"* ]]; then
                message="peer sent back a web page, not a Syno_Toolbox reply - is Syno_Toolbox installed (and up to date) on it?"
            else
                # Not JSON we understand: show a short one-line sample only
                message="unexpected reply: $(echo "$response" | tr -s '[:space:]' ' ' | cut -c1-120)"
            fi
        fi
        tb_log "Error: Syno_Toolbox transfer to ${label} (${ip}) failed: ${message}"
        return 1
    fi

    # What the log should say about the checksum
    if [[ -z $sha ]]; then
        UPLOAD_VERIFIED=", no sha256 sent (no sha256 tool here)"
    elif [[ $response == *"verified"* ]]; then
        UPLOAD_VERIFIED=", sha256 verified"
    else
        UPLOAD_VERIFIED=", NOT verified by receiver (older Syno_Toolbox?)"
    fi
    UPLOAD_VERIFIED+="$retry_note"

    return 0
}


#--------------------------------------------------------------------------
# Copy the exported file to the remote NAS(es). Called in a detached copy of
# this script ("remote_copy" mode below) - all output goes to this module's own log.

nmb_lookup() {
    # nmblookup can hang for many seconds on an unreachable host
    if command -v timeout >/dev/null 2>&1; then
        if [[ $os_name == "SRM" ]]; then
            timeout -t 5 "$nmblookup_cmd" -A "$1"
        else
            timeout 5 "$nmblookup_cmd" -A "$1"
        fi
    else
        "$nmblookup_cmd" -A "$1"
    fi
}

remote_copy_all() {
    tb_log "[INFO] config_backup: remote copy START ${File_Name}"
    if [[ $dsm -ge 7 ]]; then
        nmblookup_cmd="/usr/local/bin/nmblookup"
    else
        nmblookup_cmd="/usr/bin/nmblookup"
    fi

    # Remote backup
    if [[ $Remote_Backup == "yes" ]]; then
        # Get remote NAS hostname
        Remote_Host=$(nmb_lookup "$Remote_IP" | sed -n 2p | cut -d ' ' -f1)
        Remote_Host="${Remote_Host:1}"

        #if [[ $Remote_Host ]]; then
        #    echo -e "\nCopying backup to ${Remote_Host}"
        #else
        #    echo -e "\nCopying backup to ${Remote_IP}"
        #fi

        if [[ $Remote_Method == "filestation" ]]; then
            if fs_backup_upload "$Remote_IP" "$Remote_HTTPS_Port" "$Remote_FS_User" \
                "$Remote_FS_Pass" "$Remote_DIR" "${Target_DIR}/${File_Name}" \
                "${Remote_Host:-$Remote_IP}"; then
                tb_log "Upload successful to ${Remote_Host:-$Remote_IP} via File Station API"
            fi
        elif [[ $Remote_Method == "toolbox" ]]; then
            if tb_backup_upload "$Remote_IP" "$Remote_Toolbox_Port" "$Shared_Secret" \
                "${Target_DIR}/${File_Name}" "$File_Name" "${Remote_Host:-$Remote_IP}"; then
                tb_log "Upload successful to ${Remote_Host:-$Remote_IP} via Syno_Toolbox (${UPLOAD_SECS}s${UPLOAD_VERIFIED})"
            fi
        else
            # Push backup to other device (safer for other device to pull backup from read only share)
            sudo -u "${Local_User}" scp -P "${Remote_Port}" "${Target_DIR}/${File_Name}" "${Remote_User}@${Remote_IP}:'${Remote_DIR}/'"
        fi
    fi

    # 2nd remote backup
    if [[ $Remote2_Backup == "yes" ]]; then
        if [[ $Remote2_IP != "$Remote_IP" ]]; then
            # Get remote NAS hostname
            Remote2_Host=$(nmb_lookup "$Remote2_IP" | sed -n 2p | cut -d ' ' -f1)
            Remote2_Host="${Remote2_Host:1}"

            #if [[ $Remote2_Host ]]; then
            #    echo -e "\nCopying backup to ${Remote2_Host}"
            #else
            #    echo -e "\nCopying backup to ${Remote2_IP}"
            #fi

            if [[ $Remote2_Method == "filestation" ]]; then
                if fs_backup_upload "$Remote2_IP" "$Remote2_HTTPS_Port" "$Remote2_FS_User" \
                    "$Remote2_FS_Pass" "$Remote2_DIR" "${Target_DIR}/${File_Name}" \
                    "${Remote2_Host:-$Remote2_IP}"; then
                    tb_log "Upload successful to ${Remote2_Host:-$Remote2_IP} via File Station API"
                fi
            elif [[ $Remote2_Method == "toolbox" ]]; then
                if tb_backup_upload "$Remote2_IP" "$Remote2_Toolbox_Port" "$Shared_Secret" \
                    "${Target_DIR}/${File_Name}" "$File_Name" "${Remote2_Host:-$Remote2_IP}"; then
                    tb_log "Upload successful to ${Remote2_Host:-$Remote2_IP} via Syno_Toolbox (${UPLOAD_SECS}s${UPLOAD_VERIFIED})"
                fi
            else
                # Push backup to other device (safer for other device to pull backup from read only share)
                sudo -u "${Local2_User}" scp -P "${Remote2_Port}" "${Target_DIR}/${File_Name}" "${Remote2_User}@${Remote2_IP}:'${Remote2_DIR}/'"
            fi
        else
            tb_log "Skipping 2nd remote backup as $Remote2_IP the same as Remote backup $Remote_IP"
        fi
    fi
    tb_log "[INFO] config_backup: remote copy FINISH ${File_Name}"
}


#--------------------------------------------------------------------------
# Keep the newest $3 config backups with the same NAS name and DSM version-build
# as the new backup $2, in folder $1 (0 = unlimited)
tb_prune_backups() {

    # NOTE: If you edit this also edit tb_prune_backups() in synotoolbox_api.cgi

    local dir="$1" new="$2" keep="$3" host ver f base i
    local re='^(.+)_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{4}_([0-9]+\.[0-9]+-[0-9]+)\.dss$'
    local mine=()
    [[ -d $dir && $keep =~ ^[1-9][0-9]*$ && $new =~ $re ]] || return 0
    host="${BASH_REMATCH[1]}" ver="${BASH_REMATCH[2]}"
    # Glob order is name order, which is date order for one hostname
    for f in "$dir/${host}_"*"_${ver}.dss"; do
        base="${f##*/}"
        [[ -f $f && $base =~ $re && ${BASH_REMATCH[1]} == "$host" ]] && mine+=("$f")
    done
    for (( i = 0; i < ${#mine[@]} - keep; i++ )); do
        # Never delete the new backup, even if the clock was wrong and it sorts first
        [[ ${mine[i]##*/} == "$new" ]] && continue
        if rm -f -- "${mine[i]}"; then
            rm -f -- "${mine[i]}.sha256"
            tb_log "config_backup: deleted old backup: ${mine[i]##*/} (keeping ${keep} for ${ver})"
        else
            tb_log "[ERROR] config_backup: could not delete: ${mine[i]##*/}"
        fi
    done
}


#--------------------------------------------------------------------------
# Check that script is running as root

if [[ $( whoami ) != "root" ]]; then
	echo -e "Error: This script must be run as sudo or root!"
	tb_log "[ERROR] config_backup: must be run as root"
	# Abort script because it isn't being run by root
	exit 255
fi

# Trim this module's own log if it has grown large
tb_log_trim


#--------------------------------------------------------------------------
# remote_copy mode: launched (detached) by the export below - skips the export
# and only copies the already-exported file to the remote NAS(es).

if [[ $1 == "remote_copy" ]]; then
    tb_copy_marker_set "$$"
    trap tb_copy_marker_clear_own EXIT
    Target_DIR="$(dirname "$2")"
    File_Name="$(basename "$2")"
    if [[ ! -f "$2" ]]; then
        tb_log "[ERROR] config_backup: remote copy: file not found: $2"
        exit 255
    fi
    remote_copy_all
    exit 0
fi


#--------------------------------------------------------------------------
# Export Synology configuration to a Synology directory

#echo -e "Starting backup of Synology configuration on $( hostname )\n"

if [[ ! -d "$Target_DIR" ]]; then
	#echo -e "\nBackup path does not exist: \n${Target_DIR}"
	echo -e "Backup path does not exist: ${Target_DIR}"
	tb_log "[ERROR] config_backup: backup path does not exist: ${Target_DIR}"
	exit 255
fi

cd "${Target_DIR}" || exit 255
if [[ -f "${Target_DIR}/${File_Name}" ]]; then
	#echo -e "Error: Backup file already exists: \n${Target_DIR}/${File_Name}"
	echo -e "Error: Backup file already exists: ${Target_DIR}/${File_Name}"
	echo "Backup already exists: ${File_Name}"
	tb_log "config_backup: backup already exists: ${File_Name}"
	#exit 255
	exit
else
    /usr/syno/bin/synoconfbkp export --filepath="${Target_DIR}/${File_Name}" >/dev/null
    chown admin:administrators "${Target_DIR}/${File_Name}"
    #chmod 770 "${Target_DIR}/${File_Name}"
fi

# Check exported file created
if [[ ! -s "${Target_DIR}/${File_Name}" ]]; then
	rm -f -- "${Target_DIR}/${File_Name}"  # remove an empty export
	#echo -e "Error: Backup file not created: \n${Target_DIR}/${File_Name}"
	echo -e "Error: Backup file not created: ${Target_DIR}/${File_Name}"
	tb_log "[ERROR] config_backup: backup file not created: ${Target_DIR}/${File_Name}"
	exit 255
else
	#echo "Synology configuration exported to $File_Name on $( hostname )"
	#echo "Exported Synology configuration on $( hostname )"
	#echo "Export successful on $( hostname )"
	echo "Backup successful on $( hostname ): $File_Name"
	tb_log "config_backup: backup successful: $File_Name"
	# Checksum file next to the backup (<name>.dss.sha256)
	tb_write_sha256 "${Target_DIR}/${File_Name}"
fi


# Prune old backups
if [[ $Keep_Qty -gt 0 ]]; then
    tb_prune_backups "$Target_DIR" "$File_Name" "$Keep_Qty"
fi


#--------------------------------------------------------------------------
# Copy backup to remote NAS
#
# Runs detached (see remote_copy_all above) so a slow or unreachable peer
# can never hold up the caller - the Syno_Toolbox web request has only about
# a minute before the browser reports "Request to api.cgi failed". Results
# are written to this module's own log (View Log).

if [[ $Remote_Backup == "yes" || $Remote2_Backup == "yes" ]]; then
    tb_copy_marker_set 0
    if command -v setsid >/dev/null 2>&1; then
        setsid "$BASH" "$SCRIPT_PATH" remote_copy "${Target_DIR}/${File_Name}" \
            </dev/null >>"$MODULE_LOG" 2>&1 &
    else
        "$BASH" "$SCRIPT_PATH" remote_copy "${Target_DIR}/${File_Name}" \
            </dev/null >>"$MODULE_LOG" 2>&1 &
    fi
    disown 2>/dev/null
    echo "Copying backup to remote NAS in the background - see View Log for the result"
    tb_log "config_backup: copying backup to remote NAS in the background"
fi


#--------------------------------------------------------------------------
# Finished

#echo -e "\nSynology configuration backup complete"

exit
