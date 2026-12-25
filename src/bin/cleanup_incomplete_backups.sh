#!/usr/bin/env bash
#--------------------------------------------------------------------------
# One-time clean-up of truncated synoboot backups, run from postinst.
#
# Before the receive_backup size check existed, a backup pushed to this NAS by
# another NAS could be cut off at ~200 KB (a stalled upload) and stored as if
# it were complete. Those stubs are renamed to *.incomplete here so the
# "already backed up" test no longer counts them.
#
# Deliberately NOT part of synoboot_backup.sh: if it ran on every start,
# refresh or enable, a future bug that creates small backups would be hidden.
# It runs once; incomplete_backup_cleanup_done=yes in toolbox.conf stops it
# running again. A NAS updating from an old release has no such key, so it
# runs on that update, whichever release that is.
#
# Judged by size alone: no real synoboot / synoboot1 / synoboot2 image is near
# this small (smallest seen: 15.7 MB), the stubs are ~200 KB. Renamed, not
# deleted, so nothing is lost if the floor is ever wrong.
#--------------------------------------------------------------------------

MIN_IMG_BYTES=$(( 8 * 1024 * 1024 ))
DONE_KEY="incomplete_backup_cleanup_done"

dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)
if [[ $dsm -ge 7 ]]; then
    VAR_DIR="/var/packages/Syno_Toolbox/var"
else
    VAR_DIR="/var/packages/Syno_Toolbox/etc"
fi
TOOLBOX_CONF="${VAR_DIR}/toolbox.conf"
TOOLBOX_LOG="${VAR_DIR}/toolbox.log"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] [INFO] cleanup_incomplete_backups: $*" >> "$TOOLBOX_LOG"; }

[[ -f $TOOLBOX_CONF ]] || exit 0
[[ "$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" "$DONE_KEY")" == "yes" ]] && exit 0

bakpath="$(/usr/syno/bin/synogetkeyvalue "$TOOLBOX_CONF" synoboot_backup_path)"

# No folder configured: nothing was ever stored, nothing to clean.
# Configured but not reachable right now (volume not mounted yet): leave
# the key unset so the next update tries again.
if [[ -n $bakpath ]]; then
    if [[ ! -d $bakpath ]]; then
        log "backup folder not found, skipped: $bakpath"
        exit 0
    fi
    count=0
    for f in "${bakpath}"/*_synoboot.img "${bakpath}"/*_synoboot1.img "${bakpath}"/*_synoboot2.img; do
        [[ -f $f ]] || continue
        size=$(wc -c < "$f" | tr -d ' ')
        if [[ $size -lt $MIN_IMG_BYTES ]]; then
            mv "$f" "${f}.incomplete" && log "renamed incomplete backup ($size bytes): $(basename "$f")"
            count=$(( count + 1 ))
        fi
    done
    log "done: $count incomplete synoboot backup(s) renamed in $bakpath"
fi

/usr/syno/bin/synosetkeyvalue "$TOOLBOX_CONF" "$DONE_KEY" "yes"
exit 0
