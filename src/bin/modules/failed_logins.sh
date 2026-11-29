#!/bin/bash
#----------------------------------------------------------
# Syno_Toolbox module: failed_logins.sh
# Failed DSM web UI / web API and SSH sign-ins in the last 24 hours, read
# from Log Center's Connection database. First argument selects the mode:
#   summary - one line for the Info row: count in the last 24 hr plus the
#             time of the most recent failed login ever recorded
#   list    - JSON for the [View] modal: the latest N failed logins however
#             old (N = second argument, 100-500, default 100), each flagged
#             as recent if it is inside the last 24 hr
#   count   - "<all-time total> <last-24-hr total>" for deciding whether
#             [View] is shown (it is shown whenever the first number > 0).
#             Counts exactly what summary and list count. If the log can't
#             be read it prints the same error text as the other modes (not
#             two integers), which main.js treats as "nothing to view".
#
# Settings History backfill: DSM resets the Connection database now and then
# (its oldest row can be hours old), taking every failed login before that
# with it. Where the Log Center package's Settings History exists
# (/usr/syno/etc/synosyslog.db, table log: id, level, time, user, event) and
# its notification rule caught a failed login, the event text still holds the
# original log line. Failed logins found there that are OLDER than the oldest
# row of the Connection database are added to the count and the list. Taking
# only older ones means the two sources never overlap, so nothing is counted
# twice (Settings History times run 0-3 sec later than the Connection log's).
# Both a missing Settings History and an unreadable one are silently ignored.
# Settings History has no uid, so "account exists" for those rows is checked
# now, not as at the time of the failed login.
#
# Always prints something and exits 0 - api.cgi's run action treats
# empty output as a failure. sqlite3/jq stderr is discarded because
# synotoolbox_api.sh merges stderr into the result.
#----------------------------------------------------------

# Get DSM major version
dsm=$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)

DB="/var/log/synolog/.SYNOCONNDB"
HDB="/usr/syno/etc/synosyslog.db"

SINCE="CAST(strftime('%s','now','-24 hours') AS INTEGER)"
WHERE="level='warning'
  AND ((protocol='DSM' AND msg LIKE '%failed to sign in to [DSM]%')
    OR (protocol='SSH' AND msg LIKE '%failed to log in via [SSH]%'))"

# [View] row limit: only the whitelisted values from Settings, else 100
limit=100
case "$2" in
    100|200|300|400|500) limit=$2 ;;
esac

if [[ ! -r "$DB" ]]; then
    echo "Cannot read $DB"
    exit 0
fi
if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "sqlite3 not found on this NAS"
    exit 0
fi

# DSM 6's sqlite3 has no -readonly or -json; use -readonly only where supported
ro=()
sqlite3 -help 2>&1 | grep -q -- '-readonly' && ro=(-readonly)

# "<all-time count>|<last-24-hr count>|<newest time, local>"
stats=$(sqlite3 "${ro[@]}" "$DB" \
    "SELECT count(*),
            coalesce(sum(time >= $SINCE),0),
            coalesce(strftime('%Y-%m-%d %H:%M',max(time),'unixepoch','localtime'),'')
     FROM logs WHERE $WHERE;" 2>/dev/null)
total=${stats%%|*}
rest=${stats#*|}
recent=${rest%%|*}
newest=${rest#*|}
if [[ ! "$total" =~ ^[0-9]+$ || ! "$recent" =~ ^[0-9]+$ ]]; then
    echo "Could not read the connection log"
    exit 0
fi
c_total=$total      # Connection database only (list mode's sanity check below)

# Settings History backfill - only failed logins older than the oldest row
# (of any kind) in the Connection database. With no rows at all, every one
# qualifies. A Settings History that is missing or fails to read adds nothing.
h_total=0
HWHERE=""
if [[ -r "$HDB" ]]; then
    conn_oldest=$(sqlite3 "${ro[@]}" "$DB" "SELECT coalesce(min(time),'') FROM logs;" 2>/dev/null)
    [[ "$conn_oldest" =~ ^[0-9]+$ ]] || conn_oldest=9999999999
    # Same shape the list parser below needs, so count and list agree
    HWHERE="(event LIKE '%Log content: [User [%] from [%] failed to sign in to [DSM]%'
        OR event LIKE '%Log content: [User [%] from [%] failed to log in via [SSH]%')
      AND time < ${conn_oldest}"
    hstats=$(sqlite3 "${ro[@]}" "$HDB" \
        "SELECT count(*),
                coalesce(sum(time >= $SINCE),0),
                coalesce(strftime('%Y-%m-%d %H:%M',max(time),'unixepoch','localtime'),'')
         FROM log WHERE $HWHERE;" 2>/dev/null)
    h_total=${hstats%%|*}
    h_rest=${hstats#*|}
    h_recent=${h_rest%%|*}
    h_newest=${h_rest#*|}
    if [[ "$h_total" =~ ^[0-9]+$ && "$h_recent" =~ ^[0-9]+$ ]]; then
        total=$(( total + h_total ))
        recent=$(( recent + h_recent ))
        # Everything in Settings History is older than the Connection log's rows
        [[ -z "$newest" ]] && newest=$h_newest
    else
        h_total=0
    fi
fi

case "$1" in
    summary)
        if (( recent == 0 )); then
            msg="No failed login attempts in the last 24 hr"
        elif (( recent == 1 )); then
            msg="WARNING: 1 failed login attempt in the last 24 hr"
        else
            msg="WARNING: ${recent} failed login attempts in the last 24 hr"
        fi
        [[ -n "$newest" ]] && msg="${msg} (latest: ${newest})"
        echo "$msg"
        ;;
    count)
        echo "$total $recent"
        ;;
    list)
        # char(31) is the field separator below - strip it from usernames so a
        # crafted username can't shift the fields and break the whole list
        rows=$(sqlite3 "${ro[@]}" -separator $'\x1f' "$DB" \
            "SELECT datetime(time,'unixepoch','localtime'), protocol,
                    replace(replace(replace(replace(substr(username,1,64),char(10),' '),char(13),' '),char(9),' '),char(31),' '),
                    ip, coalesce(uid,''), (time >= $SINCE)
             FROM logs WHERE $WHERE ORDER BY id DESC LIMIT $limit;" 2>/dev/null |
          jq -R -s -c 'split("\n") | map(select(length>0) | split("\u001f")
             | {time:.[0], service:.[1], username:.[2], ip:.[3], uid:.[4], recent:(.[5]|tonumber)})' 2>/dev/null)
        rc=$?
        [[ -z "$rows" ]] && rows="[]"
        if (( rc != 0 )) || { (( c_total > 0 )) && [[ "$rows" == "[]" ]]; }; then
            echo "Could not read the connection log"
            exit 0
        fi

        # Top up with Settings History rows (all older than every row above, so
        # appending keeps newest-first order) until the limit is reached.
        n=$(jq 'length' <<<"$rows" 2>/dev/null)
        [[ "$n" =~ ^[0-9]+$ ]] || n=$limit
        left=$(( limit - n ))
        if (( h_total > 0 && left > 0 )); then
            # Fields come from the logged text: "User [name] from [ip] failed to
            # sign in to [DSM]" / "... failed to log in via [SSH]". A row that
            # doesn't match is dropped, never guessed at.
            hrows=$(sqlite3 "${ro[@]}" -separator $'\x1f' "$HDB" \
                "SELECT datetime(time,'unixepoch','localtime'), (time >= $SINCE),
                        replace(replace(replace(replace(event,char(10),' '),char(13),' '),char(9),' '),char(31),' ')
                 FROM log WHERE $HWHERE ORDER BY id DESC LIMIT $left;" 2>/dev/null |
              jq -R -s -c 'split("\n") | map(select(length>0) | split("\u001f")
                 | {time:.[0], recent:(.[1]|tonumber), event:.[2]}
                 | . as $r
                 | ($r.event | capture("Log content: \\[User \\[(?<u>.*?)\\] from \\[(?<ip>[^\\]]*)\\] failed to (?<w>sign in to \\[DSM\\]|log in via \\[SSH\\])")) as $c
                 | {time:$r.time, service:(if ($c.w | startswith("sign")) then "DSM" else "SSH" end),
                    username:($c.u | .[0:64]), ip:$c.ip, uid:"", recent:$r.recent, history:true})' 2>/dev/null)
            if [[ -n "$hrows" ]]; then
                merged=$(jq -cn --argjson a "$rows" --argjson b "$hrows" '$a + $b' 2>/dev/null)
                [[ -n "$merged" ]] && rows=$merged
            fi
        fi

        # Is each account the log says exists enabled or disabled now?
        # `synouser --get` prints "Expired : [true]" for a disabled account and
        # "Expired : [false]" for an enabled one. One lookup per distinct
        # username (only for entries whose log uid says the account existed,
        # or that came from Settings History, which has no uid); a deleted
        # account (synouser exit 255, synoerr 0x1D00) is "deleted"; a name that
        # is not a plain username, or any other result, is "unknown" and the UI
        # falls back to a plain "Yes".
        acc="{}"
        while IFS= read -r u; do
            [[ "$u" =~ ^[A-Za-z0-9_@.][A-Za-z0-9_@.-]*$ ]] || continue
            out=$(synouser --get "$u" 2>&1)
            rc=$?
            exp=$(sed -n 's/^Expired[[:space:]]*:[[:space:]]*\[\(.*\)\].*/\1/p' <<<"$out" | head -n1)
            case "$exp" in
                true)  st="disabled" ;;
                false) st="enabled" ;;
                *)
                    # A deleted account makes synouser exit 255 with
                    # "SYNOUserGet failed. synoerr=[0x1D00]". Anything else
                    # that gives no Expired line stays "unknown".
                    if (( rc == 255 )) && [[ "$out" == *"synoerr=[0x1D00]"* ]]; then
                        st="deleted"
                    else
                        continue
                    fi
                    ;;
            esac
            acc=$(jq -c --arg u "$u" --arg s "$st" '. + {($u): $s}' <<<"$acc" 2>/dev/null) || acc="{}"
        done < <(jq -r '.[] | select(.history == true or (((.uid // "") | tostring) as $x | ($x != "" and $x != "-1"))) | .username' <<<"$rows" 2>/dev/null | sort -u)

        # Settings History rows have no uid: an account that exists now (enabled
        # or disabled) counts as existing; anything else is shown as "No".
        jq -cn --argjson rows "$rows" --argjson total "$total" --argjson recent "$recent" --argjson acc "$acc" '
            {total: $total, recent: $recent,
             history: ($rows | map(select(.history == true)) | length),
             rows: ($rows | map(
                (if .history == true
                 then (($acc[.username // ""] // "none") as $a
                       | if ($a == "enabled" or $a == "disabled") then {account: $a, known: true}
                         else {account: "none", known: false} end)
                 else (((.uid // "") | tostring) as $u | ($u != "" and $u != "-1")) as $k
                       | {account: (if $k then ($acc[.username // ""] // "unknown") else "none" end), known: $k}
                 end) as $a
                | {time, service,
                   username: (.username // ""),
                   ip: (.ip // ""),
                   recent: (.recent == 1)} + $a
             ))}' 2>/dev/null || echo "Could not read the connection log"
        ;;
    *)
        echo "Usage: failed_logins.sh summary|list [100-500]|count"
        ;;
esac

exit 0
