#!/usr/bin/env bash
# shellcheck disable=SC2034
#------------------------------------------------------------------------------
# Back up onboard MTD flash (RedBoot/zImage/rd.gz/vendor/FIS directory) on
# DS218-class NAS models that boot from raw NAND/NOR flash instead of a
# USB DOM, so you can recover from a corrupt/dying flash chip.
#
# Sibling to synoboot_backup.sh, not a replacement - synoboot_backup.sh
# handles /dev/synoboot* (USB DOM models), this handles /proc/mtd +
# /dev/mtdblockN (onboard flash models). A NAS only ever has one or the
# other, never both.
#
# Verified against real DS218 hardware 2026-09-09: all five partitions
# read identically across two consecutive reads (matching size and
# md5sum), confirming reliable/repeatable reads via mtdblockN. Content
# at partition start looks structurally sane for what each is meant to
# hold (RedBoot magic 0xd00dfeed, FIS directory starts with literal
# "RedBoot" string). zImage/rd.gz partitions are NOT plain
# uncompressed-zImage/gzip format on this board - they start with a
# raw LZMA stream header (0x5d property byte + 4-byte dict size + 8
# bytes of 0xff), decompressed directly by RedBoot rather than via the
# standard self-extracting zImage mechanism. This script does not
# attempt to validate that content beyond size/checksum - it's a raw
# flash dump either way.
#
# To run in a shell (replace /volume1/scripts/ with path to script):
# sudo -s /volume1/scripts/mtd_backup.sh
#------------------------------------------------------------------------------

PKG_NAME="Syno_Toolbox"
PKG_ROOT="/var/packages/${PKG_NAME}"
SCRIPT_PATH="${PKG_ROOT}/target/bin/modules/mtd_backup.sh"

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
MODULE_LOG="${VAR_DIR}/mtd_backup.log"

# This module logs only to its own file (shown by the View Log button in the
# Syno_Toolbox window). tb_log writes one timestamped line with any colour
# codes removed; tb_say shows the line as before and logs it too.
tb_log() {
    local msg esc=$'\033'
    msg="$(echo -e "$*" | sed "s/${esc}\[[0-9;]*m//g" | tr '\n' ' ')"
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${msg% }" >> "$MODULE_LOG" 2>/dev/null
}
tb_say() { echo -e "$*"; tb_log "$*"; }

# Keep the log from growing for ever: when it passes about 500 KB only the
# last 2000 lines are kept. World-readable so the Syno_Toolbox window can show it.
tb_log_trim() {
    if [[ -f $MODULE_LOG ]] && [[ $(wc -c < "$MODULE_LOG") -gt 500000 ]]; then
        tail -n 2000 "$MODULE_LOG" > "${MODULE_LOG}.tmp" && mv "${MODULE_LOG}.tmp" "$MODULE_LOG"
    fi
    chmod 644 "$MODULE_LOG" 2>/dev/null
}

# Set bakpath to suit the location to backup to
bakpath="$(/usr/syno/bin/synogetkeyvalue $TOOLBOX_CONF mtd_backup_path)"

# Check backpath volume is still correct - and fix if share has moved to another volume
if [[ -n "$bakpath" ]]; then
    "$PKG_ROOT/target/bin/check_share_volume.sh" --key=mtd_backup_path --path="${bakpath:?}"
    bakpath="$(/usr/syno/bin/synogetkeyvalue $TOOLBOX_CONF mtd_backup_path)"
fi

#------------------------------------------------------------------------------
# Push a copy of a backup file to the configured remote NAS, via that NAS's
# own Syno_Toolbox receive_backup endpoint (see synology_config_backup.sh
# for the full rationale/API details - tb_backup_upload here is the same
# function, unchanged). Only the shared secret is a global setting shared
# by all three backup tools - the remote destinations are NOT (reversed
# 2026-09: each of DSM Configuration Backup, Backup Synoboot Image and
# Backup MTD Image has its own separate pair, so this reads its own
# mtd_backup_remote_* keys rather than config_backup_remote_*).
#------------------------------------------------------------------------------

Remote_Backup="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" mtd_backup_remote_backup)"
Remote_IP="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" mtd_backup_remote_ip)"
Remote_Toolbox_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" mtd_backup_remote_toolbox_port)"
[[ -z $Remote_Toolbox_Port ]] && Remote_Toolbox_Port="5001"

Remote2_Backup="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" mtd_backup_remote2_backup)"
Remote2_IP="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" mtd_backup_remote2_ip)"
Remote2_Toolbox_Port="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" mtd_backup_remote2_toolbox_port)"
[[ -z $Remote2_Toolbox_Port ]] && Remote2_Toolbox_Port="5001"

# The one global setting shared by all three backup tools.
Shared_Secret="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" config_backup_shared_secret)"

if [[ $dsm -ge 7 ]]; then
    nmblookup_cmd="/usr/local/bin/nmblookup"
else
    nmblookup_cmd="/usr/bin/nmblookup"
fi

# Resolve remote hostnames and the same-target skip decision once up
# front, same guard added to synology_config_backup.sh - avoids
# repeating the nmblookup/duplicate-check once per partition file below
# (this script alone backs up 6 files: 5 partitions + the full chip).
if [[ $Remote_Backup == "yes" ]]; then
    Remote_Host=$(timeout 5 "$nmblookup_cmd" -A "$Remote_IP" | sed -n 2p | cut -d ' ' -f1)
    Remote_Host="${Remote_Host:1}"
fi
Remote2_Skip=no
if [[ $Remote2_Backup == "yes" ]]; then
    if [[ $Remote2_IP == "$Remote_IP" ]]; then
        Remote2_Skip=yes
        tb_say "Skipping 2nd remote backup as $Remote2_IP is the same as Remote backup $Remote_IP"
    else
        Remote2_Host=$(timeout 5 "$nmblookup_cmd" -A "$Remote2_IP" | sed -n 2p | cut -d ' ' -f1)
        Remote2_Host="${Remote2_Host:1}"
    fi
fi

# Percent-encodes a string for safe use in a URL query string - needed
# because filename can contain characters like "+" (real Synology model
# names, e.g. DS925+/DS720+) that have special meaning in a query
# string otherwise: a literal "+" is the standard convention for a
# space, and api.cgi's own urldecode() follows that convention when
# parsing QUERY_STRING - an unencoded "+" here silently becomes a space
# in the filename on the receiving end instead of surviving as "+".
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
# Upload send rate. The receiving NAS's nginx/synoscgi stalls on a large body
# that arrives too fast, and how fast is too fast depends on the sender:
#   DSM 7 NAS  2 MB/s    tested NAS to NAS (40 MiB body, full-size images)
#   SRM router 500 KB/s  what is known to work from the router
#   DSM 6 NAS  128 KB/s  tested from a DS218 on DSM 6: 128 KB/s works, 192 KB/s
#                        and above stall after about 1.2 MB
# TB_UPLOAD_RATE (curl syntax, e.g. 1m or 300k) overrides the default.
# Sets TB_RATE (for curl) and TB_RATE_BPS (bytes per second, for --max-time).
#--------------------------------------------------------------------------
tb_upload_rate() {
    local r="${TB_UPLOAD_RATE:-}" n mult=1
    if [[ -z $r ]]; then
        if [[ $os_name == "SRM" ]]; then
            r="500k"
        elif [[ $dsm -ge 7 ]]; then
            r="2m"
        else
            r="128k"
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


# Args: ip  https_port  secret  local_file_path  filename  label
# Same function as synology_config_backup.sh, with transfer timeouts and a
# capped send rate: the receiving NAS's nginx/synoscgi/api.cgi chain stalls
# when a large body arrives at full LAN speed, so uploads were being cut
# off after ~200 KB and the receiver kept the stub. --max-time is scaled to
# the file size, --speed-limit/--speed-time abort a transfer that has stopped
# moving, --connect-timeout stops a dead peer holding up the queue.
# Peers that said "backup path not set" (or folder missing) are not tried
# again for the rest of this run - every other file would be refused the same way.
TB_SKIP_PEERS=" "

tb_backup_upload() {
    [[ $TB_SKIP_PEERS == *" ${1}:${2} "* ]] && return 1
    local ip="$1" port="$2" secret="$3"
    local file_path="$4" filename="$5" label="$6"
    local url response success message size maxtime t0 rc

    if ! command -v curl >/dev/null 2>&1; then
        tb_say "${Error}Error:${Off} curl not found - required for Syno_Toolbox backup transfer"
        return 1
    fi

    if [[ -z $secret ]]; then
        tb_say "${Error}Error:${Off} No shared secret configured - set one in Syno_Toolbox's Backup Transfer Settings on both NAS"
        return 1
    fi

    url="https://${ip}:${port}/webman/3rdparty/Syno_Toolbox/api.cgi?action=receive_backup&filename=$(tb_urlencode "$filename")"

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
            tb_say "Syno_Toolbox transfer to ${label} (${ip}) stalled after $(( $(date +%s) - t0 ))s (rate limit ${rate_try}) - retrying once at 128 KB/s"
            attempt=2; rate_try="128k"; bps_try=131072
            retry_note=", retried at 128 KB/s"
            sleep 2
            continue
        fi
        break
    done
    UPLOAD_SECS=$(( $(date +%s) - t_all ))

    if [[ $rc -ne 0 ]]; then
        tb_say "${Error}Error:${Off} Syno_Toolbox transfer to ${label} (${ip}) failed: curl exit ${rc} after ${UPLOAD_SECS}s (peer not responding or transfer stalled)"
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
        tb_say "${Error}Error:${Off} Syno_Toolbox transfer to ${label} (${ip}) failed: ${message}"
        if [[ $message == *"path not set on"* || $message == "peer sent back a web page"* || $message == "Backup folder "*"not found on"* ]]; then
            TB_SKIP_PEERS+="${ip}:${port} "
            tb_log "[INFO] Skipping the rest of the files for ${label} (${ip}) in this run"
        fi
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
# "Copying to the remote NAS is still running" marker, so the Syno_Toolbox
# window can keep its spinner going until the detached copy has finished.
# The file holds "<pid> <start epoch>". The launcher writes pid 0 just before
# it starts the detached copy (counted as running for 2 minutes), and the
# detached copy then writes its own pid and removes the file when it exits.
# A marker whose process has gone (killed, power cut) is ignored and removed.
#--------------------------------------------------------------------------
COPY_MARKER="${VAR_DIR}/copying_mtd_backup"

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

# Queue a file for copying to the remote NAS(es). Nothing is sent until
# run_push_queue, so the dd/cat image creation is never competing with uploads
# and the files go one at a time (several large uploads at once to the same
# peer make the stall worse).
# Args: file_path  filename  label (for log messages)
PUSH_QUEUE=()
push_remote_copies() {
    # Called once for each image just created: write its .sha256 file next to
    # it, then queue it for the remote NAS(es).
    tb_write_sha256 "$1"
    PUSH_QUEUE+=("$1|$2|$3")
}

# Hand the queue to a detached copy of this script ("push_queue" mode below).
# Detached with setsid so it survives the caller finishing (boot module, web
# request, scheduled task), and with stdout/stderr off the caller's pipe so
# the caller is never left waiting for the transfers. Progress and errors go
# to this module's own log.
run_push_queue() {
    local qfile item
    [[ ${#PUSH_QUEUE[@]} -gt 0 ]] || return 0
    [[ $Remote_Backup == "yes" || $Remote2_Backup == "yes" ]] || return 0
    qfile="$(mktemp "${VAR_DIR}/push_queue_XXXXXX.tmp")" || return 1
    for item in "${PUSH_QUEUE[@]}"; do
        echo "$item" >> "$qfile"
    done
    tb_copy_marker_set 0
    if command -v setsid >/dev/null 2>&1; then
        setsid "$BASH" "$SCRIPT_PATH" push_queue "$qfile" </dev/null >/dev/null 2>&1 &
    else
        "$BASH" "$SCRIPT_PATH" push_queue "$qfile" </dev/null >/dev/null 2>&1 &
    fi
    disown 2>/dev/null
    echo "Copying to remote NAS in the background - see View Log for the result"
}

# push_queue mode: runs detached, one file at a time, to each target.
if [[ $1 == "push_queue" && -f $2 ]]; then
    tb_copy_marker_set "$$"
    trap tb_copy_marker_clear_own EXIT
    tb_log "[INFO] mtd_backup: remote copy START"
    while IFS='|' read -r file_path filename label; do
        [[ -f $file_path ]] || continue
        if [[ $Remote_Backup == "yes" ]]; then
            if tb_backup_upload "$Remote_IP" "$Remote_Toolbox_Port" "$Shared_Secret" \
                "$file_path" "$filename" "${Remote_Host:-$Remote_IP}"; then
                tb_say "Upload successful to ${Remote_Host:-$Remote_IP} via Syno_Toolbox (${label}, ${UPLOAD_SECS}s${UPLOAD_VERIFIED})"
            fi
        fi
        if [[ $Remote2_Backup == "yes" && $Remote2_Skip == "no" ]]; then
            if tb_backup_upload "$Remote2_IP" "$Remote2_Toolbox_Port" "$Shared_Secret" \
                "$file_path" "$filename" "${Remote2_Host:-$Remote2_IP}"; then
                tb_say "Upload successful to ${Remote2_Host:-$Remote2_IP} via Syno_Toolbox (${label}, ${UPLOAD_SECS}s${UPLOAD_VERIFIED})"
            fi
        fi
    done < "$2"
    rm -f "$2"
    tb_log "[INFO] mtd_backup: remote copy FINISH"
    exit 0
fi

scriptver="v1.0.9-toolbox"
# v1.0.9-toolbox: a web page (or other non-JSON reply) from a peer is logged as one short line.
# v1.0.8-toolbox: a peer that reports its backup path is not set is skipped for the rest of the run.
# v1.0.7-toolbox: logs only to its own mtd_backup.log (View Log button).
# v1.0.6-toolbox: an upload that stalls is retried once at 128 KB/s.
# v1.0.5-toolbox: upload send rate chosen per sender (DSM 7 2 MB/s, DSM 6 128 KB/s)
# and --max-time scaled to the file size and that rate.
# Also: one retry at 128 KB/s when an upload stalls.
script=mtd_backup

# Shell Colors
##Black='\e[0;30m'   # ${Black}
##Red='\e[0;31m'     # ${Red}
##Green='\e[0;32m'   # ${Green}
##Yellow='\e[0;33m'   # ${Yellow}
##Blue='\e[0;34m'    # ${Blue}
##Purple='\e[0;35m'  # ${Purple}
#Cyan='\e[0;36m'     # ${Cyan}
##White='\e[0;37m'   # ${White}
#Error='\e[41m'      # ${Error}
#Off='\e[0m'         # ${Off}

Cyan=""
Error=""
Off=""

# Show script version
#echo -e "$script $scriptver\ngithub.com/$repo\n"
#echo "$script $scriptver"

#ding(){ 
#    printf \\a
#}

# Check script is running as root
if [[ $(whoami) != "root" ]]; then
    #ding
    tb_say "${Error}Error:${Off} This script must be run as sudo or root!"
    exit 1
fi

# Trim this module's own log if it has grown large (not on a status check)
[[ $check == "yes" ]] || tb_log_trim

# Check script is running on a Synology NAS
if ! uname -a | grep -i synology >/dev/null; then
    #ding
    tb_say "${Error}Error:${Off} This script is NOT running on a Synology NAS!"
    tb_log "Copy the script to a folder on the Synology and run it from there."
    exit 1  # Not a Synology NAS
fi


# Get NAS model
model=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf upnpmodelname 2>/dev/null)
# Fallback for systems where upnpmodelname is unavailable
if [[ -z "$model" && -f /proc/sys/kernel/syno_hw_version ]]; then
    model=$(cat /proc/sys/kernel/syno_hw_version 2>/dev/null || echo "")
    # Check for dodgy characters after model number
    if [[ ${model,,} =~ 'pv10-j'$ ]]; then  # GitHub issue #10
        model=${model%??????}+              # replace last 6 chars with +
    elif [[ ${model} =~ '-j'$ ]]; then      # GitHub issue #2
        model=${model%??}                   # remove last 2 chars
    fi
fi
if [[ -z "$model" ]]; then
    model="Unknown_model"
fi

# Get serial number
serial=$(cat /proc/sys/kernel/syno_serial)

# Get DSM full version
productversion=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION productversion)
buildphase=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildphase)
buildnumber=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION buildnumber)
smallfixnumber=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION smallfixnumber)
#majorversion=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)

# Show DSM full version and model
if [[ $buildphase == GM ]]; then buildphase=""; fi
if [[ $smallfixnumber -gt "0" ]]; then smallfix="-U$smallfixnumber"; fi
if [[ "$check" != "yes" ]]; then
    tb_log "$model DSM $productversion-$buildnumber$smallfix $buildphase"

    tb_log "Backup path: ${bakpath}"
fi


# Check NAS has /proc/mtd (onboard flash models only - USB DOM models
# should use synoboot_backup.sh instead, they won't have this)
if [[ ! -f /proc/mtd ]]; then
    #ding
    tb_log "${Error}Error:${Off} /proc/mtd not found!"
    tb_say "This model has no onboard MTD flash. Use Backup Synoboot Image instead."
    exit
fi

# Check backup folder exists
if [[ ! -d $bakpath ]]; then
    #ding
    tb_say "${Error}Error:${Off} Backup path not found: ${bakpath}"
    exit 1
fi

# Base filename prefix shared by every partition backup and the full image
baseprefix="${model}_${serial}_${productversion}-${buildnumber}${smallfix}"

if [[ "$check" == "yes" ]]; then
    for n in _mtd_full _mtd0_redboot _mtd1_zimage _mtd2_rdgz _mtd3_vendor _mtd4_fis_directory; do
        file_name="${baseprefix}${n}.img"
        if [[ -f "${bakpath}/$file_name" ]]; then
            echo -e "$file_name already backed up"
        else
            echo -e "$file_name not backed up"
        fi
    done
    # The Syno_Toolbox window keeps checking while this line is shown
    if tb_copy_running; then
        echo "Copying to remote NAS..."
    fi
    exit
fi

# concat_parts collects the mtdblockN device paths in /proc/mtd order,
# so we can optionally cat them together into one full-chip image after
# the per-partition loop.
concat_parts=()

# Parse /proc/mtd, skipping the header line. Each line looks like:
#   mtd0: 00100000 00001000 "RedBoot"
while IFS= read -r line; do
    [[ "$line" =~ ^mtd([0-9]+):\ +([0-9a-fA-F]+)\ +([0-9a-fA-F]+)\ +\"(.*)\"$ ]] || continue
    idx="${BASH_REMATCH[1]}"
    label="${BASH_REMATCH[4]}"
    dev="/dev/mtdblock${idx}"

    # Sanitize label for use in a filename, e.g. "FIS directory" -> fis_directory
    safe_label=$(echo -n "$label" | tr '[:upper:] ' '[:lower:]_' | tr -cd '[:alnum:]_')

    if [[ ! -e "$dev" ]]; then
        tb_say "${Error}Error:${Off} $dev not found - skipping mtd${idx} \"${label}\""
        continue
    fi

    concat_parts+=("$dev")

    imgname="${baseprefix}_mtd${idx}_${safe_label}"

    if [[ ! -f "${bakpath}/${imgname}.img" ]]; then
        tb_log "Backing up ${Cyan}${imgname}.img${Off} (mtd${idx} \"${label}\")"
        dd if="$dev" of="${bakpath:?}/${imgname:?}".img
        tb_say "Backed up ${imgname}.img (mtd${idx} \"${label}\")"
        push_remote_copies "${bakpath}/${imgname}.img" "${imgname}.img" "mtd${idx} ${label}"
        echo ""
    else
        tb_say "mtd${idx} \"${label}\" backup already exists: \n${imgname}.img"
    fi
done < /proc/mtd


# Also back up the whole chip as one concatenated image, in /proc/mtd
# order. Relies on the partitions being contiguous across the chip in
# that order - true for every DS218-class /proc/mtd layout seen so far,
# but worth spot-checking against a fresh model before trusting this
# blindly on hardware that hasn't been tested yet.
fullimgname="${baseprefix}_mtd_full"

if [[ ${#concat_parts[@]} -gt 0 ]]; then
    if [[ ! -f "${bakpath}/${fullimgname}.img" ]]; then
        tb_log "Backing up ${Cyan}${fullimgname}.img${Off} (full chip, ${#concat_parts[@]} partitions concatenated)"
        cat "${concat_parts[@]}" >> "${bakpath:?}/${fullimgname:?}".img
        tb_say "Backed up ${fullimgname}.img (full chip)"
        push_remote_copies "${bakpath}/${fullimgname}.img" "${fullimgname}.img" "full chip"
        echo ""
    else
        tb_say "Full chip backup already exists: \n${fullimgname}.img"
    fi
fi

#echo -e "\nFinished\n"

run_push_queue

exit
