# Postgres

One Postgres server can hold many databases. Give each app its own role and database. `postgres` is the admin account, apps should not use it.

Prerequisites: the [Proxy](proxy.md) is running and has obtained the certificate, and `~/stacks/n8n/.env` contains `DOMAIN`. Names are listed in the [README](../README.md#docker-names).

Open port 5432 in the OCI security list (TCP, stateful, destination port `5432`, same as in [Oracle VM](oracle-vm.md#1-network-do-this-before-the-instance)) and in the OS firewall (above the REJECT rule) only if you need access from outside the VM.

## Files

```bash
docker network create --subnet 172.30.0.0/24 db
```

```
~/stacks/postgres/
├── .env
├── compose.yaml      from this repo: postgres/compose.yaml
├── pg_hba.conf
├── cert-sync.sh      from this repo: postgres/cert-sync.sh
├── backup.sh         from this repo: postgres/backup.sh
├── certs/            (created by cert-sync.sh)
└── backups/          (created by backup.sh)
```

Copy [`compose.yaml`](../postgres/compose.yaml), [`cert-sync.sh`](../postgres/cert-sync.sh) and [`backup.sh`](../postgres/backup.sh) from this repository into `~/stacks/postgres/` on the VM. To keep Postgres off the public internet, change the port mapping in `compose.yaml` to `127.0.0.1:5432:5432`.

`~/stacks/postgres/.env` (`chmod 600 .env`):

```
POSTGRES_PASSWORD=<openssl rand -hex 16>
```

The data path `/var/lib/postgresql` is correct for the Postgres 18 image.

`~/stacks/postgres/pg_hba.conf` (containers on the `db` network may skip TLS, everyone else must use it):

```
local   all all               trust
host    all all 172.30.0.0/24 scram-sha-256
hostssl all all all           scram-sha-256
```

## Start it

`cert-sync.sh` copies the certificate Caddy obtained for your domain.

```bash
cd ~/stacks/postgres
chmod 644 pg_hba.conf && chmod +x cert-sync.sh backup.sh
sudo ./cert-sync.sh
docker compose up -d
```

## Roles and databases

Create the role and database for n8n. Do not paste several psql statements at once, `\password` swallows the rest of the line:

```bash
docker compose exec postgres psql -U postgres -c 'CREATE ROLE n8n LOGIN' -c 'CREATE DATABASE n8n OWNER n8n' -c 'REVOKE CONNECT ON DATABASE n8n FROM PUBLIC'
docker compose exec postgres psql -U postgres -c '\password n8n'     # paste a new openssl rand -hex 24, store it in a password manager
```

Adding another app later:

```bash
docker compose exec postgres psql -U postgres -c 'CREATE ROLE myapp LOGIN' -c 'CREATE DATABASE myapp OWNER myapp' -c 'REVOKE CONNECT ON DATABASE myapp FROM PUBLIC'
docker compose exec postgres psql -U postgres -c '\password myapp'
```

A dev copy of a database: `CREATE DATABASE myapp_dev TEMPLATE myapp OWNER myapp;` (the source must have no active connections).

## Certificate renewal

Caddy renews the certificate in its own volume, `cert-sync.sh` copies the current one for Postgres. Run `sudo crontab -e` and add:

```
0 3 * * 1 /home/ubuntu/stacks/postgres/cert-sync.sh && docker exec pg-main psql -U postgres -c 'SELECT pg_reload_conf()'
```

Postgres picks up the new files on reload.

## Backups

Postgres has no automatic backups. `backup.sh` dumps every database and the roles into `~/stacks/postgres/backups/`, and keeps 7 days (it deletes older files there, so keep nothing else in that folder).

Run it once, then schedule it (`crontab -e` as `ubuntu`, not root):

```
30 2 * * * /home/ubuntu/stacks/postgres/backup.sh
```

Check that a recent `n8n-<date>.dump` exists: `ls ~/stacks/postgres/backups`.

These dumps share the VM's disk. Also take a boot volume backup (see [Oracle VM](oracle-vm.md#8-vm-maintenance)), and copy dumps off the VM.

## Maintenance

```bash
cd ~/stacks/postgres && docker compose pull && docker compose up -d   # minor Postgres updates
docker compose exec postgres psql -U postgres -c '\l+'                # database sizes
```

A new Postgres major version needs a dump and restore, not just a pull.

## Known issue: no access from outside the VM

From outside the VM, connections to port 5432 time out even with the OCI and OS rules in place. The cause was not found. Connections from other containers on the `db` network work.

Before relying on external access, also check which source address Postgres sees for outside clients (`client_addr` in `pg_stat_activity`), because the `172.30.0.0/24` rule in `pg_hba.conf` allows non-TLS logins.

Workaround from a laptop: `ssh -N -L 5433:localhost:5432 enz-lab`, then connect to `localhost:5433` with `sslmode=disable`. This does not help hosted services.

Next: [n8n](n8n.md).
