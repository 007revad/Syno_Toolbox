#!/usr/bin/env bash
# shellcheck disable=SC2034
#
# https://www.synology-forum.de/threads/nginx2root-sicherheitsluecke.142187/page-2
#
# Warn if HTTP/2 is enabled in DSM's nginx (nginx2root)
#
# Reads the config nginx has actually loaded (nginx -T), not the compiled-in modules.
# DSM 7.4.1: HTTP/2 enabled shows
#     http2_max_client_body_buffer_size 8m;
#     default_listen_option ssl_http2;
# and after disabling HTTP/2 only
#     http2_max_client_body_buffer_size 8m;
# remains, which is just a buffer size and must NOT count as enabled.
#
# DSM 6.2.4: HTTP/2 enabled shows
#     listen 5071 default_server ssl http2;
#     listen [::]:5071 default_server ssl http2;
# in /etc/nginx/nginx.conf and after disabling HTTP/2 shows nothing there.
#
# DSM 6.2.4 Web Station virtual hosts can also enable HTTP/2 on their own, in
# /etc/nginx/app.d/server.webstation-vhost.conf:
#     listen      443 ssl http2;
#     listen      [::]:443 ssl http2;
# That is not controlled by the DSM Settings checkbox. Each virtual host has
# its own 'HTTP/2' checkbox (Web Station > Virtual Host > Create/Edit > HTTPS
# settings). The files that matched are listed to show where HTTP/2 is enabled.

scriptver="1.2.0-toolbox"

nginx=/usr/bin/nginx
sgkv=/usr/syno/bin/synogetkeyvalue

dsm="$("$sgkv" /etc.defaults/VERSION majorversion 2>/dev/null)"
if ! [[ $dsm =~ ^[0-9]+$ ]] || [[ $dsm -lt 6 ]]; then
    echo "Not supported: requires DSM 6 or later"
    exit 0
fi

if [[ ! -x $nginx ]]; then
    echo "Could not find nginx"
    exit 0
fi

# nginx -T tests the config and dumps it. It does not change anything.
if ! conf="$("$nginx" -T 2>&1)"; then
    echo "Could not read the nginx configuration"
    exit 0
fi

# Ignore commented-out lines, then look for an HTTP/2 enabling directive:
#   ssl_http2                       (default_listen_option ssl_http2;) - seen on DSM 7.4.1
#   listen ... http2;               (older nginx syntax)  - seen on DSM 6.2.4
#   http2 on;                       (newer nginx syntax)  - not yet seen on DSM
# http2_max_client_body_buffer_size etc. don't match any of these.
#
# nginx -T precedes each config file with a "# configuration file <path>:"
# line, so awk tracks the current file and prints the file of each match.
matches="$(awk '
    /^# configuration file / { file = $4; sub(/:$/, "", file); next }
    /^[[:space:]]*#/ { next }
    /(^|[^[:alnum:]_])ssl_http2([^[:alnum:]_]|$)/ ||
    /^[[:space:]]*listen[^;]*[[:space:]]http2([[:space:]]|;)/ ||
    /^[[:space:]]*http2[[:space:]]+on[[:space:]]*;/ {
        print (file == "" ? "(unknown file)" : file)
    }
' <<< "$conf" | sort -u)"

dsmconf=/etc/nginx/nginx.conf
vhostconf=/etc/nginx/app.d/server.webstation-vhost.conf
rproxyconf=/etc/nginx/app.d/server.ReverseProxy.conf

if [[ -n $matches ]]; then
    other="$matches"  # matches not covered by the specific warnings below

    # DSM's own 'Enable HTTP/2' setting (DSM 6 and 7)
    if grep -qxF "$dsmconf" <<< "$matches"; then
        echo "WARNING: HTTP/2 is enabled in DSM's nginx"
        if [[ $dsm -ge 7 ]]; then
            echo "Untick 'Enable HTTP/2' in Control Panel > Network > Connectivity"
        else
            echo "Untick 'Enable HTTP/2' in Control Panel > Network > DSM Settings"
        fi
        other="$(grep -vxF "$dsmconf" <<< "$other")"
    fi

    # DSM 6 Web Station virtual hosts have their own 'HTTP/2' checkbox
    if [[ $dsm -le 6 ]] && grep -qxF "$vhostconf" <<< "$matches"; then
        vhost_http2_qty="$(grep -c '"http2" : true' /var/packages/WebStation/etc/VirtualHost.json 2>/dev/null)"
        if [[ $vhost_http2_qty -gt 1 ]]; then
            echo "WARNING: HTTP/2 is enabled for $vhost_http2_qty Web Station virtual hosts"
        else
            echo "WARNING: HTTP/2 is enabled for $vhost_http2_qty Web Station virtual host"
        fi
        echo "Untick 'HTTP/2' for each virtual host in Web Station > Virtual Host > Edit"
        other="$(grep -vxF "$vhostconf" <<< "$other")"
    fi

    # DSM 6 Reverse Proxy rules have their own 'Enable HTTP/2' checkbox
    if [[ $dsm -le 6 ]] && grep -qxF "$rproxyconf" <<< "$matches"; then
        rproxy_http2_qty="$(grep -cE 'listen [0-9].*http2' "$rproxyconf" 2>/dev/null)"
        if [[ $rproxy_http2_qty -gt 1 ]]; then
            echo "WARNING: HTTP/2 is enabled for $rproxy_http2_qty Reverse Proxies"
        else
            echo "WARNING: HTTP/2 is enabled for $rproxy_http2_qty Reverse Proxy"
        fi
        echo "Untick 'Enable HTTP/2' for each reverse proxy in Control Panel > Application Portal > Reverse Proxy > Edit"
        other="$(grep -vxF "$rproxyconf" <<< "$other")"
    fi

    # DSM 6 Application Portal apps have their own 'Enable HTTP/2' checkbox
    if [[ $dsm -le 6 ]]; then
        app_matches="$(grep -E '^/etc/nginx/app\.d/server\.[^/]+\.conf$' <<< "$other" | grep -vF 'server.webstation.conf')"
        if [[ -n $app_matches ]]; then
            app_names=""
            while IFS= read -r f; do
                name="${f##*/server.}"; name="${name%.conf}"
                # Use the display name from AppPortal.json (e.g. "File Station")
                # if there is one, otherwise the name from the nginx file name
                appjson="/usr/syno/etc/packages/$name/AppPortal.json"
                if [[ -f $appjson ]]; then
                    display="$(sed -n 's/^[[:space:]]*"application"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$appjson" 2>/dev/null | head -n1)"
                    if [[ -n $display ]]; then
                        name="$display"
                    fi
                fi
                app_names="${app_names:+$app_names, }$name"
                other="$(grep -vxF "$f" <<< "$other")"
            done <<< "$app_matches"
            echo "WARNING: HTTP/2 is enabled in Application Portal for: $app_names"
            echo "Untick 'Enable HTTP/2' for each in Control Panel > Application Portal > Application > Edit"
        fi
    fi

    # Any other file that enables HTTP/2
    if [[ -n $other ]]; then
        echo "WARNING: HTTP/2 found enabled in:"
        while IFS= read -r file; do
            echo "  $file"
        done <<< "$other"
    fi
else
    echo "HTTP/2 is disabled in DSM's nginx"

    if [[ $dsm -le 6 ]]; then
        # Virtual Hosts
        if /usr/syno/bin/synopkg is_onoff WebStation >/dev/null 2>&1; then
            # Web Station is installed and running
            vhost_qty="$(grep -c '"http2"' /var/packages/WebStation/etc/VirtualHost.json 2>/dev/null)"
            if [[ -n $vhost_qty ]] && [[ $vhost_qty -gt 0 ]]; then
                echo "HTTP/2 is disabled in all Virtual Hosts"
            fi
        fi

        # Reverse Proxies
        rproxy_qty="$(grep -cE 'listen [0-9]' "$rproxyconf" 2>/dev/null)"
        if [[ -n $rproxy_qty ]] && [[ $rproxy_qty -gt 0 ]]; then
            echo "HTTP/2 is disabled in all Reverse Proxies"
        fi

        # Application Portal apps
        app_qty="$(grep -l '"http2"' /usr/syno/etc/packages/*/AppPortal.json 2>/dev/null | wc -l)"
        if [[ $app_qty -gt 0 ]]; then
            echo "HTTP/2 is disabled in all Application Portal apps"
        fi
    fi
fi

exit 0
