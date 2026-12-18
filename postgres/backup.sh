#!/bin/bash
set -eu
umask 077
cd /home/ubuntu/postgres
mkdir -p backups
day=$(date +%F)
docker compose exec -T postgres pg_dumpall -U postgres --globals-only > backups/globals-$day.sql
for db in $(docker compose exec -T postgres psql -U postgres -Atc "select datname from pg_database where not datistemplate and datname<>'postgres'"); do
  docker compose exec -T postgres pg_dump -U postgres -Fc "$db" > backups/$db-$day.dump
done
find backups -type f -mtime +7 -delete
