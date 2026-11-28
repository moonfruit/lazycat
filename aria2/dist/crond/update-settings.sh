#!/bin/sh
set -eu

fetch() {
    curl -fsSL --connect-timeout 5 --max-time 25 "$1"
}

# The image has BusyBox and curl. Accept tracker URLs as data and escape
# JSON strings before putting upstream text into a changeGlobalOption call.
ip=$(fetch "${IP_URL:-https://ipv4.ip.sb}" || :)
trackers=$(fetch "${TRACKER_URL:-https://cdn.jsdelivr.net/gh/XIU2/TrackersListCollection/best_aria2.txt}" || :)
options=$(printf '%s\n' "$trackers" | awk -F '[,[:space:]]+' '
    { for (i = 1; i <= NF; i++)
        if ($i ~ /^(https?|udp|wss?):\/\// && $i !~ /[[:cntrl:]"\\]/) {
            list = list (list ? "," : "") $i
        }
    }
    END { if (list) printf "\"bt-tracker\":\"%s\"", list }')
case "$ip" in
    ''|*[!0-9.]*) ;;
    *) options="${options}${options:+,}\"bt-external-ip\":\"$ip\"" ;;
esac
[ -n "$options" ] || { echo "No tracker or IP update available" >&2; exit 1; }

reply=$(printf '{"jsonrpc":"2.0","id":"cron","method":"aria2.changeGlobalOption","params":["token:%s",{%s}]}' "${ARIA2_RPC_SECRET:?}" "$options" |
    curl -fsS --max-time 10 -H 'Content-Type: application/json' --data-binary @- http://aria2:6800/jsonrpc)
printf '%s\n' "$reply" | grep -Eq '"result"[[:space:]]*:[[:space:]]*"OK"' || {
    echo "aria2 rejected the settings update" >&2
    exit 1
}
echo "aria2 settings updated"
