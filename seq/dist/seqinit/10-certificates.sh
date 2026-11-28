#!/usr/bin/env bash
# Seq init script（服务启动前由 seqentry 执行）：
# 生成自签证书并启用 HTTPS 监听。lzc-ingress 以 https 回源时，
# Seq 的 OIDC 中间件才会生成 https 且不带端口的 redirect_uri，
# 与懒猫在 dex 中注册的回调地址严格一致。
set -e

CERTS=/data/Certificates
if [[ ! -f $CERTS/localhost.pfx ]]; then
    umask 077
    mkdir -p "$CERTS"
    tmp=$(mktemp -d "$CERTS/.issue-XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    password=$(openssl rand -hex 32)
    # lzcinit 的 Go 代理校验证书主机名（要求 SAN），域名为服务名 seq
    openssl req -x509 -newkey rsa:2048 -days 3650 -nodes \
        -subj "/CN=seq" -addext "subjectAltName=DNS:seq,DNS:localhost" \
        -keyout "$tmp/key" -out "$tmp/cert" 2>/dev/null
    openssl pkcs12 -export -inkey "$tmp/key" -in "$tmp/cert" \
        -out "$tmp/localhost.pfx" -password "pass:$password"
    seqsvr config set -k certificates.defaultPassword -v "$password"
    mv "$tmp/localhost.pfx" "$CERTS/localhost.pfx"
fi

seqsvr config set -k certificates.certificatesPath -v "$CERTS"
