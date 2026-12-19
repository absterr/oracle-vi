#!/bin/bash
set -eu
cd "$(dirname "$0")"
domain=$(grep '^DOMAIN=' /home/ubuntu/stacks/n8n/.env | cut -d= -f2)
dir=/data/caddy/certificates/acme-v02.api.letsencrypt.org-directory/$domain
mkdir -p certs
for ext in crt key; do
  docker cp caddy-main:$dir/$domain.$ext certs/server.$ext
done
chown 999:999 certs/server.*
chmod 600 certs/server.key
