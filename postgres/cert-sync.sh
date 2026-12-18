#!/bin/bash
set -eu
cd /home/ubuntu/postgres
domain=$(grep '^DOMAIN=' /home/ubuntu/n8n/.env | cut -d= -f2)
dir=/data/caddy/certificates/acme-v02.api.letsencrypt.org-directory/$domain
mkdir -p certs
for ext in crt key; do
  docker compose -f /home/ubuntu/n8n/compose.yaml cp caddy:$dir/$domain.$ext certs/server.$ext
done
chown 999:999 certs/server.*
chmod 600 certs/server.key
