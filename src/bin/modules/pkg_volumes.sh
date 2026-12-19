#!/usr/bin/env bash
#----------------------------------------------------------
# Syno_Toolbox module: pkgs_on_volume.sh
# Lists volumes packages are installed on
#
# Always prints something and exits 0 - api.cgi's run action
# treats empty output as a failure. 
#----------------------------------------------------------

fail(){ 
    echo "$1"
    exit 1
}

# Find volumes: /volume1 to /volume99 or /volumeUSB# (not /volume0) that are mounted.
is_mounted_volume(){ 
    # Currently not used
    [[ $1 =~ ^/volume[1-9][0-9]?$ && $1 =~ ^/volumeUSB[1-9][0-9]?$ ]] || return 1
    [[ -d $1 ]] || return 1
    df -h 2>/dev/null | grep -q -E "[[:space:]]${1}\$"
}

get_volumes(){ 
    # Currently not used
    local v
    for v in /volume*; do
        if is_mounted_volume "$v"; then
            echo "$v"
        fi
    done
}

# Prints one tab separated line per installed package: volume, name
# Built like the "Add non-system packages to array" part of syno_app_mover.sh
list_installed(){ 
    local link target package package_volume package_name
    cd /var/packages || fail "Failed to cd to /var/packages"
    while IFS= read -r -d '' link && IFS= read -r -d '' target; do
        if [[ ${link##*/} == "target" ]] && echo "$target" | grep -q 'volume'; then
            # Check symlink target exists
            if [[ -e "/var/packages${link#.}" ]]; then
                # Skip broken packages with no INFO file
                package="$(printf %s "$link" | cut -d'/' -f2)"
                if [[ -f "/var/packages/${package}/INFO" ]]; then
                    package_volume="$(printf %s "$target" | cut -d'/' -f1,2)"
                    package_name="$(/usr/syno/bin/synogetkeyvalue "/var/packages/${package}/INFO" displayname)"
                    if [[ -z $package_name ]]; then
                        package_name="$(/usr/syno/bin/synogetkeyvalue "/var/packages/${package}/INFO" package)"
                    fi

                    printf '%s\t%s\n' "$package_volume" "$package_name"
                fi
            fi
        fi
    done < <(find . -maxdepth 2 -type l -printf '%p\0%l\0')
}

list_installed | sort -t $'\t' -k1,1 -k2,2f

