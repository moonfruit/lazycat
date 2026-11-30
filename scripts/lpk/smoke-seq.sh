#!/usr/bin/env bash
set -euo pipefail
manifest=$1 platform=$2 version=$3 lpk=$4
[[ $platform == linux/amd64 ]]
seq_image=$(yq -er '.services.seq.image' "$manifest")
gelf_image=$(yq -er '.services.gelf.image' "$manifest")
[[ $version == "${seq_image#datalust/seq:}" || $version == "${seq_image#datalust/seq:}".* ]]
work=$(mktemp -d)
mkdir "$work/state"
project=seq-test-${RANDOM}-$$
network=$project
volume=$project-store
seq=$project-seq
dex=$project-dex
gelf=$project-gelf
cleanup() {
    docker rm -f "$seq" "$dex" "$gelf" >/dev/null 2>&1 || true
    docker network rm "$network" >/dev/null 2>&1 || true
    docker volume rm "$volume" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT
tar -xOf "$lpk" content.tar | tar -xf - -C "$work"
tar -xOf "$lpk" package.yml | yq -e '.admin_only == true' >/dev/null
yq -o=json '.' "$manifest" | jq -e '.application.oidc_redirect_path == "/oidc/callback" and .application.public_path == null and
  .application.upstreams[0].backend == "https://seq/" and .application.upstreams[0].disable_backend_ssl_verify == true and
  .services.seq.entrypoint == "" and .services.seq.command == "bash /pkg/run.sh" and
  .services.seq.binds == ["/lzcapp/var/data:/data","/lzcapp/pkg/content/seq:/pkg","/lzcapp/pkg/content/seqinit:/seqinit"] and
  .services.gelf.environment == ["SEQ_ADDRESS=http://seq:5341"] and
  .application.injects[0].on == "request" and .application.injects[0].when == ["/*"] and .application.injects[0].auth_required == false' >/dev/null
[[ $(yq -er '.application.ingress[] | select(.service == "seq" and .protocol == "tcp" and .port == 5341) | .publish_port' "$manifest") == 5341 ]]
[[ $(yq -er '.application.ingress[] | select(.service == "gelf" and .protocol == "udp" and .port == 12201) | .publish_port' "$manifest") == 12201 ]]
yq -er '.application.injects[0].do' "$manifest" > "$work/guard.js"
node - "$work/guard.js" <<'JS'
const script = new (require('node:vm').Script)(require('node:fs').readFileSync(process.argv[2], 'utf8'));
for (const [uid,role,expected] of [['owner','ADMIN',200],['other','NORMAL',403],['','ADMIN',403]]) {
  let status=200;
  script.runInNewContext({ctx:{safe_uid:uid,headers:{get:name=>name==='X-HC-User-Role'?role:''},response:{send:s=>{status=s}}}});
  if (status !== expected) throw Error('Unexpected LazyCat access policy');
}
JS

docker network create --internal "$network" >/dev/null
docker volume create "$volume" >/dev/null
# The private network has no published host ports. Dex uses two synthetic identities.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=idp.test \
    -addext subjectAltName=DNS:idp.test -keyout "$work/idp.key" -out "$work/idp.crt" 2>/dev/null
start_dex() {
    cat > "$work/dex.yaml" <<EOF
issuer: https://idp.test:5556/dex
storage: {type: memory}
web: {https: "0.0.0.0:5556", tlsCert: /fixture/idp.crt, tlsKey: /fixture/idp.key}
oauth2: {skipApprovalScreen: true}
enablePasswordDB: true
staticClients:
  - id: seq-fixture
    name: Seq
    secret: "$1"
    redirectURIs: ["https://seq/oidc/callback"]
staticPasswords:
  - email: owner@example.test
    username: owner
    userID: "3fc72650-c08a-449b-a117-99787b530a60"
    hash: '\$2a\$10\$2b2cU8CPhOTaGrs1HRQuAueS7JTT5ZHsHSzYiFPm1leZck7Mc8T4W'
  - email: second@example.test
    username: second
    userID: "8f92fbb4-1248-4625-bc6a-45e97b6dfb88"
    hash: '\$2a\$10\$2b2cU8CPhOTaGrs1HRQuAueS7JTT5ZHsHSzYiFPm1leZck7Mc8T4W'
EOF
    docker run -d --platform "$platform" --name "$dex" --network "$network" --network-alias idp.test \
        --user 0:0 -v "$work:/fixture:ro" ghcr.io/dexidp/dex:v2.46.1 dex serve /fixture/dex.yaml >/dev/null
}
start_seq() {
    export LAZYCAT_AUTH_OIDC_CLIENT_ID=seq-fixture LAZYCAT_AUTH_OIDC_ISSUER_URI=https://idp.test:5556/dex
    export LAZYCAT_AUTH_OIDC_CLIENT_SECRET="$2"
    yq -er '.services.seq.environment[] | envsubst(nu,ne)' "$manifest" > "$work/seq.env"
    docker run -d --platform "$platform" --name "$seq" --network "$network" --network-alias seq \
        --env-file "$work/seq.env" -e SSL_CERT_FILE=/fixture/idp.crt -v "$work/idp.crt:/fixture/idp.crt:ro" \
        -v "$volume:/data" -v "$work/seq:/pkg:ro" -v "$work/seqinit:/seqinit:ro" \
        --entrypoint bash "$1" /pkg/run.sh >/dev/null
    for ((i=0; i<180; i++)); do
        if [[ $(docker inspect -f '{{.State.Running}}' "$seq") != true ]]; then break; fi
        if docker exec "$seq" curl -fksS --max-time 2 https://localhost/health >/dev/null 2>&1; then return; fi
        sleep 1
    done
    docker logs "$seq" 2>&1 | grep -F '[lzc-setup]' >&2 || true
    echo "Seq failed to start after OIDC configuration" >&2; return 1
}
client() {
    docker run --rm --platform "$platform" --network "$network" -v "$PWD/seq/tests:/checks:ro" \
        -v "$work/state:/state" python:3.13-alpine python /checks/session.py "$@"
}
"$(dirname "$0")/docker-pull.sh" "$platform" \
    ghcr.io/dexidp/dex:v2.46.1 datalust/seq:2026.1.17114 "$seq_image" "$gelf_image" python:3.13-alpine
first_secret=$(openssl rand -hex 24)
start_dex "$first_secret"
start_seq datalust/seq:2026.1.17114 "$first_secret"
docker run -d --platform "$platform" --name "$gelf" --network "$network" --network-alias gelf \
    -e SEQ_ADDRESS=http://seq:5341 "$gelf_image" >/dev/null
client seed
docker rm -f "$dex" >/dev/null
docker stop -t 40 "$seq" >/dev/null
docker rm "$seq" >/dev/null
second_secret=$(openssl rand -hex 24)
start_dex "$second_secret"
start_seq "$seq_image" "$second_secret"
client upgrade
docker stop -t 40 "$seq" >/dev/null
docker rm "$seq" >/dev/null
docker volume rm "$volume" >/dev/null
docker volume create "$volume" >/dev/null
start_seq "$seq_image" "$second_secret"
client fresh
echo "Seq $version on $platform passed first login, HTTP/GELF ingestion, client secret rotation and persisted events."
