#!/usr/bin/env bash
# shellcheck disable=SC2034
# Check if DSM is accessible from the internet (warn if it is)
#
# Checks, all in parallel:
#   - DSM http and https ports (from synow3.sc, then DSM.json)  -> WARNING
#   - Ports 80 and 443 (from synow3.sc http and https sections)  -> NOTICE
#   - Extra ports from toolbox.conf check_internet_access_extra_ports -> NOTICE
#     e.g. check_internet_access_extra_ports="5000 8080"

scriptver="1.0.3-toolbox"

dsm="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/VERSION majorversion)"
os_name="$(/usr/syno/bin/synogetkeyvalue /etc.defaults/synoinfo.conf os_name)"
if [[ -z "$os_name" ]]; then
    # DSM 7, DSM Enterprise and SRM have os_name
    # DSM 6 never had os_name at all in either file
    # DSMUC has no package center
    os_name="DSM"
elif [[ "$os_name" == "DSM Enterprise" ]]; then
    # Just use DSM
    os_name="DSM"
fi

[ "$dsm" -ge 7 ] && vardir=var || vardir=etc
toolbox_conf=/var/packages/Syno_Toolbox/"${vardir}"/toolbox.conf

if [ "${1:-}" = check ]; then
    enabled=$(/usr/syno/bin/synogetkeyvalue "$toolbox_conf" \
        check_internet_access_enabled 2>/dev/null | tr -d '"')
    if [ "$enabled" != yes ]; then
        echo " "  # Needed to prevent (no output) appearing on status line
        exit 0
    fi
    # enabled: fall through and run the real check below
fi

sc=/usr/syno/etc/services.d/synow3.sc
json=/usr/syno/etc/www/DSM.json
conf=/etc/synoinfo.conf
checker="https://nas-exposure-check.007daver.workers.dev/check-port"

get_https_port(){
    # Get host's https DSM port
    local port section

    if [[ "$os_name" == "SRM" ]]; then
        # Is SRM
        port=$(/usr/syno/bin/synogetkeyvalue "$conf" secure_admin_port 2>/dev/null)
        if [[ $port =~ ^[0-9]+$ ]]; then
            echo "$port"; return 0
        fi
    else
        # Is DSM or DSM Enterprise
        
        # Try section:key:value file (check the typo'd and corrected section names)
        if [[ -f $sc ]]; then
            # Synology misspelt dsm as dms so try both in case they fix it in future
            for section in dms_https dsm_https; do
                port=$(/usr/syno/bin/get_section_key_value "$sc" "$section" dst.ports 2>/dev/null)
                port=${port%%/*}  # Remove /tcp from 5001/tcp -> 5001
                if [[ $port =~ ^[0-9]+$ ]]; then
                    echo "$port"; return 0
                fi
            done
        fi

        # Fallback: DSM.json, "port" inside the "ssl" block only
        if [[ -f $json ]]; then
            port=$(awk '
                /"ssl"[[:space:]]*:/ {in_ssl=1}
                in_ssl && /"port"[[:space:]]*:/ {
                    gsub(/[^0-9]/,"",$0); print; exit
                }' "$json")
            if [[ $port =~ ^[0-9]+$ ]]; then
                echo "$port"; return 0
            fi
        fi
    fi

    return 1
}

get_http_port(){
    # Get host's http DSM port
    local port section

    if [[ "$os_name" == "SRM" ]]; then
        # Is SRM
        port=$(/usr/syno/bin/synogetkeyvalue "$conf" admin_port 2>/dev/null)
        if [[ $port =~ ^[0-9]+$ ]]; then
            echo "$port"; return 0
        fi
    else
        # Is DSM or DSM Enterprise
        
        # Try section:key:value file (check the typo'd and corrected section names)
        if [[ -f $sc ]]; then
            # Synology misspelt dsm as dms so try both in case they fix it in future
            for section in dms dsm; do
                port=$(/usr/syno/bin/get_section_key_value "$sc" "$section" dst.ports 2>/dev/null)
                port=${port%%/*}  # Remove /tcp from 5000/tcp -> 5000
                if [[ $port =~ ^[0-9]+$ ]]; then
                    echo "$port"; return 0
                fi
            done
        fi

        # Fallback: DSM.json
        if [[ -f $json ]]; then
            port=$(awk '/"port"[[:space:]]*:/ {gsub(/[^0-9]/,"",$0); print; exit}' "$json")
            if [[ $port =~ ^[0-9]+$ ]]; then
                echo "$port"; return 0
            fi
        fi
    fi

    return 1
}

get_sc_port(){
    # Get a port from a synow3.sc section. $1 = section name (http or https)
    # Silently fails if the file or section is missing (e.g. SRM)
    local port
    [[ -f $sc ]] || return 1
    port=$(/usr/syno/bin/get_section_key_value "$sc" "$1" dst.ports 2>/dev/null)
    port=${port%%/*}  # Remove /tcp from 443/tcp -> 443
    if [[ $port =~ ^[0-9]+$ ]]; then
        echo "$port"; return 0
    fi
    return 1
}

# Port list. ports[] and kinds[] are parallel arrays.
# kinds: dsm_https, dsm_http, https, http, extra
ports=()
kinds=()

add_port(){
    # $1 = port, $2 = kind. Skips duplicates (first one added keeps its kind)
    local p="$1" k="$2" e
    [[ $p =~ ^[0-9]+$ ]] && [ "$p" -ge 1 ] && [ "$p" -le 65535 ] || return 0
    for e in "${ports[@]}"; do
        [[ "$e" == "$p" ]] && return 0
    done
    ports+=("$p")
    kinds+=("$k")
}

no_ports=0
# DSM/SRM https port
if https_port=$(get_https_port); then
    add_port "$https_port" dsm_https
else
    echo "Could not determine DSM HTTPS port" >&2
    no_ports=$((no_ports +1))
fi
if [[ "$os_name" != "SRM" ]] && [[ "$https_port" != "5001" ]]; then
    add_port 5001 dsm_https_default
fi
if [[ "$os_name" == "SRM" ]] && [[ "$https_port" != "8001" ]]; then
    add_port 8001 dsm_https_default
fi

# DSM/SRM http port
if http_port=$(get_http_port); then
    add_port "$http_port" dsm_http
else
    echo "Could not determine DSM HTTP port" >&2
    no_ports=$((no_ports +1))
fi
if [[ "$os_name" != "SRM" ]] && [[ "$http_port" != "5000" ]]; then
    add_port 5000 dsm_http_default
fi
if [[ "$os_name" == "SRM" ]] && [[ "$http_port" != "8000" ]]; then
    add_port 8000 dsm_http_default
fi

if [ "$no_ports" -ge 2 ]; then exit 1; fi

# Ports 80 and 443 (not on SRM, which has no http/https sections)
if [[ "$os_name" != "SRM" ]]; then
    if p=$(get_sc_port https); then add_port "$p" https; fi
    if p=$(get_sc_port http); then add_port "$p" http; fi
fi

# Port 6690 (if Synology Drive or Cloud Station are installed)
readarray -t pkgs_installed < <(/usr/syno/bin/synopkg list --name 2>/dev/null)
#  BusyBox grep (SRM) has no -x so anchor the pattern instead
if printf '%s\n' "${pkgs_installed[@]}" | grep -q "^CloudStation$"; then
    add_port 6690 cloudstation
fi
if printf '%s\n' "${pkgs_installed[@]}" | grep -q "^SynologyDrive$"; then
    add_port 6690 synodrive
fi


#[ $dsm -ge 7 ] && add_port 6690 synodrive     # debug ###########################################
#[ $dsm -le 6 ] && add_port 6690 cloudstation  # debug ###########################################


# Check SMB
smb_enabled=$(synowebapi --exec api="SYNO.Core.FileServ.SMB" method="get" version="2" 2>/dev/null | grep -oE '"enable_samba"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
if [[ $smb_enabled == "true" ]]; then
    add_port 445 smb
    add_port 139 smb_old
fi

# Check Telnet
telnet_enabled=$(synowebapi --exec api="SYNO.Core.Terminal" method="get" version="2" 2>/dev/null | grep -oE '"enable_telnet"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
if [[ $telnet_enabled == "true" ]]; then
    add_port 23 telnet
fi

# Check SSH
ssh_enabled=$(synowebapi --exec api="SYNO.Core.Terminal" method="get" version="2" 2>/dev/null | grep -oE '"enable_ssh"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
if [[ $ssh_enabled == "true" ]]; then
    ssh_port=$(synowebapi --exec api="SYNO.Core.Terminal" method="get" version="2" 2>/dev/null | grep -oE '"ssh_port"[[:space:]]*:[[:space:]]*[1-9][0-9]+' | grep -oE '[1-9][0-9]+')
    #add_port "$ssh_port" ssh
    if grep -qE '^PermitRootLogin yes' /etc/ssh/sshd_config; then
        ssh_root=true
        ssh_root_msg=", as ROOT!!!"
    fi
fi

# Check SFTP
sftp_enabled=$(synowebapi --exec api="SYNO.Core.FileServ.FTP.SFTP" method="get" version="1" 2>/dev/null | grep -oE '"enable"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
if [[ $sftp_enabled == "true" ]]; then
    sftp_port=$(synowebapi --exec api="SYNO.Core.FileServ.FTP.SFTP" method="get" version="1" 2>/dev/null | grep -oE '"portnum"[[:space:]]*:[[:space:]]*[1-9][0-9]+' | grep -oE '[1-9][0-9]+')
    #add_port "$sftp_port" sftp
fi

# Dedupe SSH SFTP if ports the same
if [[ $ssh_port -eq "$sftp_port" ]]; then
    add_port "$ssh_port" ssh_sftp
else
    if [[ $ssh_enabled == "true" ]] && [[ -n $ssh_port ]]; then
        add_port "$ssh_port" ssh
    fi
    if [[ $sftp_enabled == "true" ]] && [[ -n $sftp_port ]]; then
        add_port "$sftp_port" sftp
    fi
fi


#echo "Debug: ssh_enabled: $ssh_enabled"        # debug ##################################################
#echo "Debug: telnet_enabled: $telnet_enabled"  # debug ##################################################
#echo "Debug: ssh_port: $ssh_port"              # debug ##################################################
#echo "Debug: ssh_root: $ssh_root"              # debug ##################################################


# Check rsync
if [[ $dsm -ge 7 ]]; then
    if systemctl status rsyncd >/dev/null; then
        rsync_enabled=yes
        rsync_sshd_port=$(/usr/syno/bin/synogetkeyvalue /etc/synoinfo.conf rsync_sshd_port)
        add_port 873 rsync
        if [[ -n $rsync_sshd_port ]]; then
            add_port "$rsync_sshd_port" rsync_ssh
        fi
    fi
else
    if synoservice --status rsyncd >/dev/null 2>&1; then
        rsync_enabled=yes
        rsync_sshd_port=$(/usr/syno/bin/synogetkeyvalue /etc/synoinfo.conf rsync_sshd_port)
        add_port 873 rsync
        if [[ -n $rsync_sshd_port ]]; then
            add_port "$rsync_sshd_port" rsync_ssh
        fi
    fi
fi

# Check FTP
ftp_enabled=$(synowebapi --exec api="SYNO.Core.FileServ.FTP" method="get" version="2" 2>/dev/null | grep -oE '"enable_ftp"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
ftps_enabled=$(synowebapi --exec api="SYNO.Core.FileServ.FTP" method="get" version="2" 2>/dev/null | grep -oE '"enable_ftps"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
if [[ $ftp_enabled == "true" ]] || [[ $ftps_enabled == "true" ]]; then
    ftp_port=$(synowebapi --exec api="SYNO.Core.FileServ.FTP" method="get" version="2" 2>/dev/null | grep -oE '"portnum"[[:space:]]*:[[:space:]]*[1-9][0-9]+' | grep -oE '[1-9][0-9]+')
    if [[ -n $ftp_port ]]; then
        add_port "$ftp_port" ftp
    fi
fi


#echo "Debug: ftp_enabled: $ftp_enabled"    # debug ##################################################
#echo "Debug: ftps_enabled: $ftps_enabled"  # debug ##################################################
#echo "Debug: ftp_port: $ftp_port"          # debug ##################################################
#echo "Debug: sftp_enabled: $sftp_enabled"  # debug ##################################################
#echo "Debug: sftp_port: $sftp_port"        # debug ##################################################


# Check NFS
nfs_enabled=$(synowebapi --exec api="SYNO.Core.FileServ.NFS" method="get" version="1" 2>/dev/null | grep -oE '"enable_nfs"[[:space:]]*:[[:space:]]*(true|false)' | grep -oE '(true|false)')
nfs_custom_enabled=$(synowebapi --exec api="SYNO.Core.FileServ.NFS.AdvancedSetting" method="get" version="1" 2>/dev/null | grep -oE '"custom_port_enable"[[:space:]]*:[[:space:]]*(1|0)' | grep -oE '(1|0)')
if [[ $nfs_enabled == "true" ]]; then
    add_port 2049 nfs
    add_port 111 nfs   # portmapper
    add_port 892 nfs   # mountd
    if [[ $nfs_custom_enabled == "1" ]]; then
        nfs_statd_port=$(synowebapi --exec api="SYNO.Core.FileServ.NFS.AdvancedSetting" method="get" version="1" 2>/dev/null | grep -oE '"statd_port"[[:space:]]*:[[:space:]]*[1-9][0-9]+' | grep -oE '[1-9][0-9]+')
        nfs_lockd_port=$(synowebapi --exec api="SYNO.Core.FileServ.NFS.AdvancedSetting" method="get" version="1" 2>/dev/null | grep -oE '"nlm_port"[[:space:]]*:[[:space:]]*[1-9][0-9]+' | grep -oE '[1-9][0-9]+')
        if [[ -n $nfs_statd_port ]]; then
            add_port "$nfs_statd_port" nfs
        else
            add_port 662 nfs
        fi
        if [[ -n $nfs_lockd_port ]]; then
            add_port "$nfs_lockd_port" nfs
        else
            add_port 4045 nfs
        fi
    else
        add_port 662 nfs
        add_port 4045 nfs
    fi
fi

# Extra ports from toolbox.conf (space or comma separated)
extra=$(/usr/syno/bin/synogetkeyvalue "$toolbox_conf" \
    check_internet_access_extra_ports 2>/dev/null | tr -d '"')
extra=${extra//,/ }
for p in $extra; do
    add_port "$p" extra
done

# SRM's BusyBox has no mktemp
tmp_dir="$(mktemp -d 2>/dev/null)" || {
    tmp_dir="/tmp/check_internet_access.$$"
    mkdir -m 700 "$tmp_dir" || exit 1
}
trap 'rm -rf "$tmp_dir"' EXIT

# Check all ports in parallel. The worker knows the Synology's Internet IP
# address from the curl request.
# Each port is checked over IPv4 and over IPv6, because curl uses IPv6 by
# default when the host has it, which would leave IPv4 (port forwards) untested.
for i in "${!ports[@]}"; do
    curl -4 -k -s --max-time 10 "${checker}?port=${ports[$i]}" \
        > "$tmp_dir/$i.4" 2>/dev/null &
    curl -6 -k -s --max-time 10 "${checker}?port=${ports[$i]}" \
        > "$tmp_dir/$i.6" 2>/dev/null &
done
wait

# Log of every port checked (overwritten each run), next to toolbox.conf
log_file="$(dirname "$toolbox_conf")/check_internet_access.log"
if ! { : > "$log_file"; } 2>/dev/null; then log_file=/dev/null; fi
#echo -e "\nCheck run $(date '+%Y-%m-%d %H:%M:%S'): ${#ports[@]} ports to check over IPv4 and IPv6" >> "$log_file"
echo "Check run $(date '+%Y-%m-%d %H:%M:%S'): ${#ports[@]} ports to check over IPv4 and IPv6" >> "$log_file"

# Per address family counts and the IP address the checker saw
declare -A n_ok=() n_open=() fam_ip=()

# Show results in the order the ports were added. Ports that are not
# accessible are only logged and counted, exposed ports are shown.
no_checker=0
for i in "${!ports[@]}"; do
  for fam in 4 6; do
    port="${ports[$i]}"
    kind="${kinds[$i]}"
    response=$(cat "$tmp_dir/$i.$fam" 2>/dev/null)

    #response='{"ip":"1.2.3.4","port":5000,"reachable":true}'   # debug ################################
    #response='{"ip":"1.2.3.4","port":5000,"reachable":false}'  # debug ################################
    #response=""                                                # debug ################################

    if [ -n "$response" ] && echo "$response" | jq -e . >/dev/null 2>&1; then
        ip=$(echo "$response" | jq -r '.ip')
        reachable=$(echo "$response" | jq -r '.reachable')

        case "$kind" in
            dsm_https)         label="HTTPS $os_name port $port" ;;
            dsm_http)          label="HTTP $os_name port $port" ;;
            dsm_https_default) label="HTTPS $os_name port $port" ;;
            dsm_http_default)  label="HTTP $os_name port $port" ;;
            https)             label="HTTPS port $port" ;;
            http)              label="HTTP port $port" ;;
            ssh)               label="SSH port $port" ;;
            sftp)              label="SFTP port $port" ;;
            ssh_sftp)          label="SSH/SFTP port $port" ;;
            ftp)               label="FTP/FTPS port $port" ;;
            telnet)            label="Telnet port $port" ;;
            smb)               label="SMB port $port" ;;
            smb_old)           label="SMB port $port" ;;
            nfs)               label="NFS port $port" ;;
            cloudstation)      label="Cloud Station port $port";;
            synodrive)         label="Synology Drive Server sync port $port";;
            *)                 label="Port $port" ;;
        esac

        if [[ "$reachable" == "true" ]]; then
            case "$kind" in
                ssh|telnet)
                    echo "WARNING: IP $ip $label is accessible from the Internet$ssh_root_msg"
                    ;;
                dsm_https|dsm_http|smb|smb_old|ftp|sftp)
                    echo "WARNING: IP $ip $label is accessible from the Internet"
                    ;;
                *)
                    echo "NOTICE: IP $ip $label is accessible from the Internet. Check that the $os_name login is not exposed through it"
                    ;;
            esac
            n_open[$fam]=$(( ${n_open[$fam]:-0} + 1 ))
            echo "IPv$fam $ip $label: ACCESSIBLE" >> "$log_file"
        else
            n_ok[$fam]=$(( ${n_ok[$fam]:-0} + 1 ))
            echo "IPv$fam $ip $label: not accessible" >> "$log_file"
        fi
        fam_ip[$fam]="$ip"
    else
        echo "IPv$fam port $port ($kind): no response from checker" >> "$log_file"
        if [[ $fam == 4 ]]; then
            # IPv6 may simply not be available, so only IPv4 failures count
            no_checker=$((no_checker +1))
        fi
    fi
  done
done

# One summary line per address family
for fam in 4 6; do
    [[ -n ${fam_ip[$fam]:-} ]] || continue
    ok=${n_ok[$fam]:-0}
    open=${n_open[$fam]:-0}
    if [[ $open -eq 0 ]]; then
        echo "IP ${fam_ip[$fam]}: $ok ports checked, none accessible from the Internet"
    else
        echo "IP ${fam_ip[$fam]}: $((ok + open)) ports checked, $open accessible (listed above), $ok not accessible"
    fi
done

if [ "$no_checker" -gt 0 ]; then
    # Only show this once, however many ports failed
    echo "Could not reach the checker service"
fi

