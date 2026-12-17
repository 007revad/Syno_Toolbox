#!/usr/bin/env bash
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

# SRM has no Log Center and no .SYNOCONNDB. A failed DSM/SRM web UI or SSH
# sign-in is a pam_unix "authentication failure" line in /var/log/auth.log:
#   Dec 17 11:35:21 host login.cgi: pam_unix(webui:auth): authentication failure; ... rhost=192.168.20.12  user=Dave
#   Dec 17 11:35:48 host sshd[12925]: pam_unix(sshd:auth): authentication failure; ... rhost=192.168.20.12  user=Dave
# The "user=" field is only there when the account exists, so it also tells
# us "account exists". For a username that does not exist SRM logs no name.
# Log times have no year and are local time. Everything below is plain bash
# (no date -d, awk or sqlite3) so it runs on SRM's BusyBox 1.16 userland.
os_name="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf os_name)"
if [[ $os_name == "SRM" ]]; then
    AUTHLOG="/var/log/auth.log"
    if [[ ! -r "$AUTHLOG" ]]; then
        echo "Cannot read $AUTHLOG"
        exit 0
    fi

    # Days since 1970-01-01 of a civil date -> $DFC
    days_from_civil(){
        local y=$1 m=$((10#$2)) d=$((10#$3)) era yoe doy doe
        (( m <= 2 )) && y=$(( y - 1 ))
        era=$(( (y >= 0 ? y : y - 399) / 400 ))
        yoe=$(( y - era * 400 ))
        doy=$(( (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1 ))
        doe=$(( yoe * 365 + yoe / 4 - yoe / 100 + doy ))
        DFC=$(( era * 146097 + doe - 719468 ))
    }

    # "Seconds" on the local wall clock for both now and each log line, so
    # they compare directly with no time zone handling. Only a DST change
    # inside the last 24 hr could make the 24 hr cut-off an hour out.
    read -r n_y n_mo n_d n_h n_mi n_s <<< "$(date '+%Y %m %d %H %M %S')"
    days_from_civil "$n_y" "$n_mo" "$n_d"
    now_p=$(( DFC * 86400 + 10#$n_h * 3600 + 10#$n_mi * 60 + 10#$n_s ))

    declare -A MON=([Jan]=1 [Feb]=2 [Mar]=3 [Apr]=4 [May]=5 [Jun]=6
                    [Jul]=7 [Aug]=8 [Sep]=9 [Oct]=10 [Nov]=11 [Dec]=12)
    re='^([A-Z][a-z]{2})[[:space:]]+([0-9]{1,2})[[:space:]]+([0-9]{2}):([0-9]{2}):([0-9]{2})[[:space:]].*pam_unix\((sshd|webui):auth\):[[:space:]]authentication failure;.*[[:space:]]rhost=([^[:space:]]*)([[:space:]]+user=([^[:space:]]*))?'

    # Is a named account enabled, disabled or deleted now? One synouser --get
    # per distinct name (cached in ACC). Same parsing as the DSM branch: the
    # "Expired : [true|false]" line, and exit 255 with synoerr=[0x1D00] for
    # an account that no longer exists. Anything else is "unknown" and the UI
    # shows a plain "Yes". Only the Expired line is ever kept (the output
    # also holds the password hash).
    declare -A ACC
    acct_state(){
        local u=$1 out rc
        if [[ -n ${ACC[$u]+x} ]]; then ACCST=${ACC[$u]}; return; fi
        ACCST="unknown"
        if [[ $u =~ ^[A-Za-z0-9_@.][A-Za-z0-9_@.-]*$ ]]; then
            out=$(synouser --get "$u" 2>&1)
            rc=$?
            if [[ $out =~ Expired[[:space:]]*:[[:space:]]*\[([^]]*)\] ]]; then
                case ${BASH_REMATCH[1]} in
                    true)  ACCST="disabled" ;;
                    false) ACCST="enabled" ;;
                esac
            elif (( rc == 255 )) && [[ $out == *"synoerr=[0x1D00]"* ]]; then
                ACCST="deleted"
            fi
        fi
        ACC[$u]=$ACCST
    }

    # auth.log is chronological, so scan from the newest line backwards and
    # stop once past 24 hr and the [View] row limit is met - a log full of
    # brute-force attempts stays quick. $total counts every matching line.
    mapfile -t authlines < <(grep -E 'pam_unix\((sshd|webui):auth\): authentication failure' "$AUTHLOG" 2>/dev/null)
    total=${#authlines[@]}
    recent=0
    newest=""
    rows=""
    n=0
    want_rows=0
    [[ $1 == "list" ]] && want_rows=$limit
    for (( i = total - 1; i >= 0; i-- )); do
        line=${authlines[i]}
        [[ $line =~ $re ]] || continue
        mon=${MON[${BASH_REMATCH[1]}]:-}
        [[ -n $mon ]] || continue
        day=${BASH_REMATCH[2]} hh=${BASH_REMATCH[3]} mm=${BASH_REMATCH[4]} ss=${BASH_REMATCH[5]}
        y=$n_y
        days_from_civil "$y" "$mon" "$day"
        p=$(( DFC * 86400 + 10#$hh * 3600 + 10#$mm * 60 + 10#$ss ))
        if (( p > now_p + 86400 )); then
            # Not possible this year (e.g. a Dec line read in January)
            y=$(( y - 1 ))
            days_from_civil "$y" "$mon" "$day"
            p=$(( DFC * 86400 + 10#$hh * 3600 + 10#$mm * 60 + 10#$ss ))
        fi
        printf -v ts '%04d-%02d-%02d %s:%s:%s' "$y" "$mon" "$((10#$day))" "$hh" "$mm" "$ss"
        r_svc=${BASH_REMATCH[6]} r_ip=${BASH_REMATCH[7]} r_usr=${BASH_REMATCH[9]}
        [[ -z $newest ]] && newest=${ts:0:16}
        if (( p >= now_p - 86400 )); then
            rec=1
            recent=$(( recent + 1 ))
        else
            rec=0
            (( n >= want_rows )) && break
        fi
        if (( n < want_rows )); then
            if [[ $r_svc == "sshd" ]]; then svc="SSH"; else svc="SRM"; fi
            if [[ -n $r_usr ]]; then
                known=1; usr=$r_usr
                acct_state "$usr"
                acc=$ACCST
            else
                known=0; usr="(not recorded)"; acc="none"
            fi
            # Fields separated by char(31), as in the DSM branch below
            printf -v one '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' \
                "$ts" "$svc" "$usr" "$r_ip" "$rec" "$known" "$acc"
            rows+=$one
            n=$(( n + 1 ))
        fi
    done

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
            # Newest first, same JSON as the DSM branch below
            printf '%s' "$rows" | jq -R -s -c --argjson total "$total" --argjson recent "$recent" '
                {total: $total, recent: $recent, history: 0,
                 rows: (split("\n") | map(select(length>0) | split("\u001f")
                    | {time:.[0], service:.[1], username:.[2], ip:.[3],
                       recent:(.[4]=="1"), known:(.[5]=="1"), account:.[6]}))}' 2>/dev/null \
                || echo "Could not read the connection log"
            ;;
        *)
            echo "Usage: failed_logins.sh summary|list [100-500]|count"
            ;;
    esac
    exit 0
fi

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
