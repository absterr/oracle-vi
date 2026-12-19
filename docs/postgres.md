# Postgres

One Postgres server can hold many databases. Give each app its own role and database, and give both the same name (the remote access rule below depends on it). `postgres` is the admin account, apps should not use it.

Prerequisites: the [Proxy](proxy.md) is running and has obtained the certificate, and `~/stacks/n8n/.env` contains `DOMAIN`. Names are listed in the [README](../README.md#docker-names).

For access from outside the VM, open port 5432 in the OCI security list: an ingress rule, stateful, source `0.0.0.0/0`, TCP, destination port `5432` (same dialog as in [Oracle VM](oracle-vm.md#1-network-do-this-before-the-instance)). Without this rule, connections from outside time out and nothing reaches the VM. The OS firewall must not block the port either (a rule above the REJECT rule). Skip both if you only need access from inside the VM.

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

## Access rules (`pg_hba.conf`)

`~/stacks/postgres/pg_hba.conf`:

```
local   all      all                       trust
host    all      postgres  all             reject
host    n8n      n8n       172.30.0.0/24   scram-sha-256
host    n8n      n8n       all             reject
hostssl sameuser all       all             scram-sha-256
```

Postgres uses the first line that matches a connection. There is no fall-through, and a connection that matches nothing is refused. So the order matters.

- `local`: the Unix socket inside the container, reachable only with `docker exec`. This is how you do admin work and how `cert-sync.sh` reloads the config.
- `postgres` is rejected over the network, from anywhere. Admin work goes through `docker compose exec postgres psql -U postgres`.
- `n8n` may connect from the `db` network without TLS (that is how the n8n container connects), and is rejected from everywhere else.
- Everyone else: TLS is required, and the database name must equal the role name (`sameuser`). A role `myapp` can connect to database `myapp`, nothing else. A new app needs no change to this file.

A dev copy such as `myapp_dev` does not match `sameuser`. To let the role `myapp` connect to it, add this line above the last one:

```
hostssl myapp_dev myapp all scram-sha-256
```

After editing, check the file as the container sees it:

```bash
docker exec pg-main psql -U postgres -c 'SELECT line_number, type, database, user_name, address, auth_method, error FROM pg_hba_file_rules'
```

You should see one row per line and an empty `error` column. If the rows show the old rules, the container still has the old copy of the file (the file is a single-file bind mount). Restart it:

```bash
cd ~/stacks/postgres && docker compose restart postgres
```

Connections drop for a few seconds. n8n reconnects by itself. If the rows are right, `SELECT pg_reload_conf()` is enough for later changes that the container already sees.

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

Adding another app later (role and database with the same name):

```bash
docker compose exec postgres psql -U postgres -c 'CREATE ROLE myapp LOGIN' -c 'CREATE DATABASE myapp OWNER myapp' -c 'REVOKE CONNECT ON DATABASE myapp FROM PUBLIC'
docker compose exec postgres psql -U postgres -c '\password myapp'
```

A dev copy of a database: `CREATE DATABASE myapp_dev TEMPLATE myapp OWNER myapp;` (the source must have no active connections). See the `pg_hba.conf` section for the extra line it needs.

## Connecting from outside the VM

Needs the OCI rule for port 5432 (see the top of this page). Use these settings:

- Host: the domain name, not the IP. The certificate is issued for the domain.
- `sslmode=verify-full` and `sslrootcert=system`. The second one makes libpq (version 16 or newer) use the operating system's trusted CAs, so no CA file is needed for the Let's Encrypt certificate.
- Role and database of the app. `postgres` and `n8n` are rejected from outside on purpose.

Test from a machine with Docker. The official `postgres` image ships almost no CA certificates, so the command installs them inside the throwaway container first. Type the password at the prompt:

```bash
docker run --rm -it postgres:18 sh -c 'apt-get update -qq && apt-get install -y -qq ca-certificates >/dev/null 2>&1 && psql "host=<domain> dbname=myapp user=myapp sslmode=verify-full sslrootcert=system"'
```

Tested on this setup:

- Without TLS (`sslmode=disable`) from outside, the connection is refused before any password prompt. Outside clients show up with their real IP, not as the `db` network gateway, so the container-network rule does not match them.
- A rejected role (`postgres`, `n8n`) gets `pg_hba.conf rejects connection` over TLS, also before the password prompt.
- If you see `certificate verify failed` from the Docker test, the container has no CA certificates. The server sends a complete chain.

Port 5432 is open to every source address, so protection is `pg_hba.conf`, TLS and long random passwords. Postgres has no lockout for repeated failed logins. Expect scanners to probe the port and leave failed-login lines in the Postgres log.

## Tools that need a locked role

`postgres` and `n8n` are refused from outside. A tool that needs one of them (for example a table browser for the n8n database) should run on the VM:

- As a container on the `db` network, it matches the `172.30.0.0/24` line of the `n8n` role.
- As a process on the VM host connecting through the published port, the source address Postgres sees has not been tested. Check `client_addr` in `pg_stat_activity` before adding a rule for it.
- Or remove the `host n8n n8n all reject` line, which also opens the `n8n` role to anyone over TLS.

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

Next: [n8n](n8n.md).
