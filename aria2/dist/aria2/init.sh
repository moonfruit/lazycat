#!/bin/sh
set -eu
umask 077
case "$ARIA2_RPC_SECRET" in ''|*[!0-9a-f]*) exit 1 ;; esac
[ "${#ARIA2_RPC_SECRET}" -eq 64 ]
cd /root/.aria2
cat /pkg/aria2.conf > aria2.conf.tmp
printf '\nrpc-secret=%s\n' "$ARIA2_RPC_SECRET" >> aria2.conf.tmp
mv aria2.conf.tmp aria2.conf
touch session server-stat
printf '{"secret":"%s"}\n' "$ARIA2_RPC_SECRET" > /run/ariang/instance.json.tmp
mv /run/ariang/instance.json.tmp /run/ariang/instance.json
