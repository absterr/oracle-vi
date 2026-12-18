# Oracle Cloud Always Free ARM VM + n8n + Postgres

Provision an Always Free Ampere A1 VM (2 OCPU / 12 GB, Ubuntu 24.04 aarch64) on Oracle Cloud Infrastructure (OCI), even when the console says "out of capacity", then run n8n behind Caddy (HTTPS) with a self-hosted Postgres 18 that can also serve other projects, plus Telegram alerts and a daily status report.

Tested on: Frankfurt region, December 2026. Re-check limits and UI against Oracle's docs, they change.

## Limits to know

- Always Free A1 quota: **2 OCPU / 12 GB total** (enforced since 2026). Do not request more, instances over the quota get disabled.
- Always Free storage: 200 GB combined. Ubuntu image default boot volume is ~46.6 GB.
- Resources must be created in your **home region**.
- Idle reclaim: Oracle may reclaim an instance if, over 7 days, CPU (95th percentile), network, and (A1) memory are all under 20%. Reclaim usually means the instance is stopped, not deleted, but Oracle does not document this. Keep backups.
- The console may fix A1.Flex at 1 OCPU / 6 GB. The CLI lets you set 2 / 12.
- A1 capacity is often unavailable. Retry with the script in step 4.

## Requirements

- OCI account (Free Tier), a domain or free DuckDNS subdomain.
- A machine with bash, and [uv](https://docs.astral.sh/uv/) (or [pip](https://pip.pypa.io/en/stable/)).
- A Telegram account (for alerts and reports, step 14).

## 1. Network (do this before the instance)

Creating the VCN inside the instance form left the public IP toggle disabled. Create it first.

1. Console: Networking > Virtual cloud networks > **Start VCN Wizard** > **Create VCN with Internet Connectivity**. Accept the defaults (public subnet 10.0.0.0/24).
2. Open the VCN > Security Lists > Default Security List > **Add Ingress Rule**, twice:
    - Source CIDR `0.0.0.0/0`, protocol TCP, destination port `80`
    - Same, destination port `443`
    - Leave source port range blank. Do not use a range like `80-443`.
    - Keep **Stateless** off (stateful rules need no matching egress rule).
    - SSH (22) is already allowed by default.

## 2. OCI CLI and API key

```bash
uv tool install oci-cli
oci --version
```

1. Console: profile menu > My profile > API keys > Add API key > generate, download the private key.
2. Move it and lock it down:
    ```bash
    mkdir -p ~/.oci
    mv ~/Downloads/<key>.pem ~/.oci/oci_api_key.pem
    chmod 600 ~/.oci/oci_api_key.pem
    ```
3. Paste Oracle's "Configuration file preview" into `~/.oci/config`, then **replace the placeholder** `key_file=<path to your private keyfile> # TODO` with `key_file=/home/<you>/.oci/oci_api_key.pem`.
4. `chmod 600 ~/.oci/config` (or `oci setup repair-file-permissions --file ~/.oci/config`).
5. Test: `oci iam availability-domain list`

## 3. Collect values for the script

```bash
# Compartment: for the root compartment this is the TENANCY OCID (not the user OCID)
grep '^tenancy' ~/.oci/config

# Availability domains
oci iam availability-domain list --query 'data[].name'

# Public subnet (pick the public one from your VCN)
oci network subnet list --compartment-id <tenancy-ocid> \
  --query 'data[].{name:"display-name",id:id}' --output table

# Image: pick Canonical Ubuntu 24.04 (aarch64, not Minimal)
oci compute image list --compartment-id <tenancy-ocid> --shape VM.Standard.A1.Flex \
  --query 'data[].{name:"display-name",id:id}' --output table
```

Generate an SSH key pair if you don't have one, and note the **public** key path:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/oci_lab.key
```

## 4. Create the instance (retry loop)

[`create-instance.sh`](create-instance.sh) reads its settings from environment variables, so no OCIDs live in the file. Export the values from step 3, then run it:

```bash
export COMPARTMENT_ID="<tenancy-ocid>"
export SUBNET_ID="<public-subnet-ocid>"
export IMAGE_ID="<image-ocid>"
export ADS="<ad-1-name> <ad-2-name> <ad-3-name>"   # space-separated

chmod +x create-instance.sh
./create-instance.sh 2>&1 | tee -a launch.log
```

Optional variables: `SSH_KEY_FILE` (default `~/.ssh/oci_lab.key.pub`, must be the public key), `DISPLAY_NAME` (default `enz-lab`), `OCPUS` (2), `MEMORY_GB` (12), `SLEEP_SECS` (120). A missing required variable stops the script immediately.

- It cycles all your ADs, waits `SLEEP_SECS` between rounds, and exits on success.
- It only retries on capacity/rate-limit/network errors. Any other error stops it and prints the response.
- Run it in `tmux` and keep the machine awake. It can take hours or days.
- On success, the public IP is on the instance page (Compute > Instances). SSH user is `ubuntu`.

## 5. DNS

1. You can sign in at [duckdns](https://www.duckdns.org/).
2. Add a subdomain, set its IP to the instance's public IP.
3. Verify: `getent hosts <name>.duckdns.org`.

## 6. SSH config

`~/.ssh/config`:

```
Host enz-lab
    HostName <public-ip>
    User ubuntu
    IdentityFile ~/.ssh/oci_lab.key
    IdentitiesOnly yes
    ServerAliveInterval 30
    ServerAliveCountMax 4
```

```bash
chmod 600 ~/.ssh/config
ssh enz-lab
```

## 7. Server setup

```bash
sudo apt update && sudo apt upgrade -y
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker ubuntu     # log out and back in
docker run --rm hello-world
```

Open 80/443 in the OS firewall. Insert **above** the REJECT rule or they have no effect:

```bash
sudo iptables -L INPUT -n --line-numbers      # note the REJECT line number (e.g. 5)
sudo iptables -I INPUT 5 -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT 5 -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save
```

Confirm password SSH is off: `sudo sshd -T | grep -i passwordauthentication` should say `no`.

## 8. n8n and Caddy files

Postgres lives in its own stack (step 9) and n8n reaches it over a shared Docker network. Create the network first:

```bash
docker network create --subnet 172.30.0.0/24 db
```

`~/n8n/Caddyfile`:

```
n8n.example.duckdns.org {
    reverse_proxy n8n:5678
}
```

`~/n8n/compose.yaml` (pin the n8n version, check the latest release notes before bumping it):

```yaml
services:
    n8n:
        image: docker.n8n.io/n8nio/n8n:3.4.3
        restart: unless-stopped
        env_file: .env
        networks: [default, db]
        environment:
            N8N_HOST: ${DOMAIN}
            N8N_PROTOCOL: https
            N8N_WEBHOOK_URL: https://${DOMAIN}/
            N8N_PROXY_HOPS: "1"
        volumes:
            - n8n_data:/home/node/.n8n
    caddy:
        image: caddy:2
        restart: unless-stopped
        ports: ["80:80", "443:443"]
        volumes:
            - ./Caddyfile:/etc/caddy/Caddyfile
            - caddy_data:/data
volumes:
    n8n_data:
    caddy_data:
networks:
    db:
        external: true
```

`~/n8n/.env` (`chmod 600 .env`, no quotes around values, `DOMAIN` has no `https://`):

```
DOMAIN=n8n.example.duckdns.org
N8N_ENCRYPTION_KEY=<openssl rand -hex 32, or your existing key when migrating>
DB_TYPE=postgresdb
DB_POSTGRESDB_HOST=postgres
DB_POSTGRESDB_PORT=5432
DB_POSTGRESDB_DATABASE=n8n
DB_POSTGRESDB_SCHEMA=public
DB_POSTGRESDB_USER=n8n
DB_POSTGRESDB_PASSWORD=<n8n role password from step 9>
DB_POSTGRESDB_SSL_ENABLED=false
EXECUTIONS_DATA_PRUNE=true
EXECUTIONS_DATA_MAX_AGE=72
EXECUTIONS_DATA_SAVE_ON_SUCCESS=none
N8N_DIAGNOSTICS_ENABLED=false
GENERIC_TIMEZONE=<your/timezone>
```

Start only Caddy for now. It requests the HTTPS certificate that Postgres will reuse:

```bash
cd ~/n8n && docker compose up -d caddy
docker compose logs caddy | tail -20    # certificate issued?
```

## 9. Postgres

One Postgres server can hold many databases. Give each app its own role and database. `postgres` is the admin account, apps should not use it.

Open port 5432 in the OCI security list (same as step 1: TCP, stateful, destination port `5432`) and in the OS firewall (above the REJECT rule) only if you need access from outside the VM.

```
~/postgres/
├── .env
├── compose.yaml
├── pg_hba.conf
├── cert-sync.sh
├── backup.sh
└── certs/        (created by cert-sync.sh)
```

`~/postgres/.env` (`chmod 600 .env`):

```
POSTGRES_PASSWORD=<openssl rand -hex 16>
```

`~/postgres/compose.yaml`. To keep Postgres off the public internet, change the port mapping to `127.0.0.1:5432:5432`:

```yaml
services:
    postgres:
        image: postgres:18
        restart: unless-stopped
        environment:
            POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
        command: >
            postgres -c ssl=on
            -c ssl_cert_file=/certs/server.crt
            -c ssl_key_file=/certs/server.key
            -c hba_file=/etc/postgresql/pg_hba.conf
        ports: ["0.0.0.0:5432:5432"]
        volumes:
            - postgres_data:/var/lib/postgresql
            - ./certs:/certs:ro
            - ./pg_hba.conf:/etc/postgresql/pg_hba.conf:ro
        networks: [db]
volumes:
    postgres_data:
networks:
    db:
        external: true
```

The data path `/var/lib/postgresql` is correct for the Postgres 18 image.

`~/postgres/pg_hba.conf` (containers on the `db` network may skip TLS, everyone else must use it):

```
local   all all               trust
host    all all 172.30.0.0/24 scram-sha-256
hostssl all all all           scram-sha-256
```

`~/postgres/cert-sync.sh` copies the certificate Caddy obtained for your domain:

```bash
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
```

Start it:

```bash
cd ~/postgres
chmod 644 pg_hba.conf && chmod +x cert-sync.sh backup.sh
sudo ./cert-sync.sh
docker compose up -d
```

Create the role and database for n8n. Do not paste several psql statements at once, `\password` swallows the rest of the line:

```bash
docker compose exec postgres psql -U postgres -c 'CREATE ROLE n8n LOGIN' -c 'CREATE DATABASE n8n OWNER n8n' -c 'REVOKE CONNECT ON DATABASE n8n FROM PUBLIC'
docker compose exec postgres psql -U postgres -c '\password n8n'     # paste a new openssl rand -hex 24, store it in a password manager
```

Keep the certificate current. Run `sudo crontab -e` and add:

```
0 3 * * 1 /home/ubuntu/postgres/cert-sync.sh && docker compose -f /home/ubuntu/postgres/compose.yaml exec -T postgres psql -U postgres -c 'SELECT pg_reload_conf()'
```

Adding another app later:

```bash
docker compose exec postgres psql -U postgres -c 'CREATE ROLE myapp LOGIN' -c 'CREATE DATABASE myapp OWNER myapp' -c 'REVOKE CONNECT ON DATABASE myapp FROM PUBLIC'
docker compose exec postgres psql -U postgres -c '\password myapp'
```

A dev copy of a database: `CREATE DATABASE myapp_dev TEMPLATE myapp OWNER myapp;` (the source must have no active connections).

**Known issue:** from outside the VM, connections to port 5432 time out even with the OCI and OS rules in place. The cause was not found. Before relying on external access, also check which source address Postgres sees for outside clients, because the `172.30.0.0/24` rule above allows non-TLS logins.

## 10. Start n8n

If you are migrating from Neon, do step 11 first.

```bash
cd ~/n8n && docker compose up -d
docker compose ps
docker compose logs n8n | tail -30
```

Ctrl+C only stops `logs -f`. Containers run on, and `restart: unless-stopped` brings them back after a reboot.

## 11. Migrating an existing n8n from Neon (optional)

Keep the same `N8N_ENCRYPTION_KEY`. Stop n8n first so nothing writes during the dump and two instances don't both run triggers. This copies workflows, credentials, users and settings, and leaves run history behind. `N8N_WEBHOOK_URL` needs a recent n8n (older versions use `WEBHOOK_URL`).

```bash
cd ~/n8n && docker compose stop n8n
umask 077
read -rsp 'Neon direct URL: ' NEON_URL; echo       # direct (non-pooled) connection string
docker run --rm postgres:18 pg_dump -Fc --exclude-table-data='execution_*' "$NEON_URL" > ~/n8n/n8n.dump && echo OK
```

Use the Postgres major version that Neon runs (`SELECT version()`). Then restore into the empty `n8n` database:

```bash
cd ~/postgres
docker compose exec -T postgres pg_restore -U n8n -d n8n --no-owner --no-privileges --exit-on-error < ~/n8n/n8n.dump && echo OK
```

Start n8n (step 10) and check that workflows and credentials are present. Rollback: restore your old `compose.yaml` and `.env` and start n8n again, while the old database still exists.

Keep the dump until nightly backups are confirmed and n8n has been stable for a few days, then delete it. Do not keep it in `~/postgres/backups/`, `backup.sh` deletes files there after 7 days.

## 12. Backups

Postgres has no automatic backups. `~/postgres/backup.sh` dumps every database and the roles, and keeps 7 days:

```bash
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
```

Run it once, then schedule it (`crontab -e` as `ubuntu`, not root):

```
30 2 * * * /home/ubuntu/postgres/backup.sh
```

These dumps share the VM's disk. Also take a boot volume backup, and copy dumps off the VM.

## 13. Maintenance

```bash
cd ~/n8n && docker compose pull && docker compose up -d   # after bumping the pinned n8n version (back up first)
cd ~/postgres && docker compose pull && docker compose up -d   # minor Postgres updates
df -h / && docker system df                               # disk
docker compose exec postgres psql -U postgres -c '\l+'    # database sizes
```

- A new Postgres major version needs a dump and restore, not just a pull.
- Create a boot volume backup (Console > Boot volumes > Backups). Five are free.
- Keep `N8N_ENCRYPTION_KEY` and all database passwords in a password manager, not only on the VM.
- Check the instance's Monitoring graphs weekly for the idle-reclaim thresholds.
- Use a strong unique n8n password. The login page is public.

## 14. Telegram alerts

Alerts and reports go to a Telegram bot. The token stays on the VM and in n8n credentials only.

1. Create a bot with @BotFather (`/newbot`) and send it any message.
2. Get your chat ID (the prompt hides the token):

    ```bash
    read -rsp 'Bot token: ' T; echo
    curl -s "https://api.telegram.org/bot$T/getUpdates"
    ```

    Look for `"chat":{"id":...`. An empty result means the bot hasn't seen a message yet.

3. Store both for the VM scripts (`chmod 600`, no quotes):

    ```bash
    mkdir -p ~/monitor && cd ~/monitor && touch .env && chmod 600 .env
    ```

    `~/monitor/.env`:

    ```
    TELEGRAM_TOKEN=
    TELEGRAM_CHAT_ID=
    ```

    Test:

    ```bash
    (set -a; . ~/monitor/.env; curl -s "https://api.telegram.org/bot$TELEGRAM_TOKEN/sendMessage" -d chat_id="$TELEGRAM_CHAT_ID" -d text="test from enz-lab")
    ```

### Failed-run alerts (n8n error workflow)

1. In n8n, create a workflow named `Error Handler`: **Error Trigger**, then a **Telegram** node (Send Message) with a credential holding the bot token and your chat ID.
2. Message text:

    ```
    n8n failure: {{ $json.workflow.name }}
    Node: {{ $json.execution.lastNodeExecuted }}
    Error: {{ $json.execution.error.message }}
    {{ $json.execution.url }}
    ```

3. Save and publish it.
4. In each workflow that matters: **Options > Settings > Error workflow**, select `Error Handler`, save.

The Error Trigger only fires for automatic runs (schedule, webhook), not manual runs from the editor. To test, use a published throwaway workflow with a Webhook trigger and a Stop and Error node. Untested so far.

## 15. Daily report and `/report`

```
~/monitor/
├── .env
├── report.sh
└── bot.py
```

`~/monitor/report.sh` sends CPU load, memory, disk, container status, failed runs (24h), database sizes and per-container usage. It runs outside n8n, so it works when n8n is broken. Failed runs count `error` and `crashed` in `execution_entity`.

```bash
#!/bin/bash
set -eu
set -a; . /home/ubuntu/monitor/.env; set +a
pg() { docker compose -f /home/ubuntu/postgres/compose.yaml exec -T postgres psql -U postgres -d n8n -Atc "$1"; }

msg=$(
  echo "<b>enz-lab report</b> $(date '+%F %H:%M %Z')"
  echo
  echo "<b>System</b>"
  echo "• Load (1/5/15 min): $(cut -d' ' -f1-3 /proc/loadavg) on $(nproc) cores"
  free -m | awk '/Mem:/ {printf "• Memory: %.1f / %.1f GiB\n", $3/1024, $2/1024}'
  df -h --output=used,size,pcent / | awk 'NR==2 {print "• Disk: " $1 " / " $2 " (" $3 ")"}'
  echo
  echo "<b>Containers</b>"
  docker ps -a --format '• {{.Names}}: {{.Status}}'
  echo
  echo "<b>n8n</b>"
  echo "• Failed runs (24h): $(pg "select count(*) from execution_entity where status in ('error','crashed') and \"deletedAt\" is null and \"stoppedAt\" > now() - interval '24 hours'")"
  echo
  echo "<b>Database sizes</b>"
  pg "select '• ' || datname || ': ' || pg_size_pretty(pg_database_size(datname)) from pg_database where not datistemplate"
  echo
  echo "<b>Container usage</b>"
  docker stats --no-stream --format '{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}' |
    awk -F'|' '{print "• " $1; print "   – CPU: " $2; print "   – Memory: " $3}'
  echo
  echo "Send /report to get this again"
)

curl -fsS "https://api.telegram.org/bot$TELEGRAM_TOKEN/sendMessage" \
  -d chat_id="$TELEGRAM_CHAT_ID" -d parse_mode=HTML --data-urlencode text="$msg" > /dev/null
```

```bash
chmod 700 ~/monitor/report.sh
```

Schedule it daily at 06:00 UTC (the VM runs UTC, so this is 07:00 in Nigeria), in the `ubuntu` crontab (`crontab -e`):

```
0 6 * * * /home/ubuntu/monitor/report.sh
```

`~/monitor/bot.py` listens for `/report` from your chat (long polling) and runs the script. It ignores other chats and discards commands sent while it was down. Long polling does not work while a webhook is set on the bot (check with `getWebhookInfo`, the `url` should be empty).

```python
#!/usr/bin/env python3
import json, os, subprocess, urllib.parse, urllib.request

TOKEN = os.environ["TELEGRAM_TOKEN"]
CHAT = int(os.environ["TELEGRAM_CHAT_ID"])
URL = f"https://api.telegram.org/bot{TOKEN}/getUpdates"

# discard anything sent while the service was down
with urllib.request.urlopen(URL, urllib.parse.urlencode({"offset": -1}).encode(), timeout=10) as r:
    last = json.load(r)["result"]
offset = last[-1]["update_id"] + 1 if last else 0

while True:
    body = urllib.parse.urlencode(
        {"offset": offset, "timeout": 50, "allowed_updates": json.dumps(["message"])}
    ).encode()
    # client timeout must exceed Telegram's long-poll timeout
    with urllib.request.urlopen(URL, body, timeout=60) as r:
        updates = json.load(r)["result"]
    for u in updates:
        offset = u["update_id"] + 1
        m = u.get("message", {})
        if m.get("chat", {}).get("id") == CHAT and m.get("text", "").split("@")[0] == "/report":
            subprocess.run(["/home/ubuntu/monitor/report.sh"], timeout=120)
```

`/etc/systemd/system/report-bot.service` (edit with `sudoedit`, which uses your own editor config, set `export EDITOR=nvim` in `~/.bashrc`):

```ini
[Unit]
Description=Telegram report bot
After=network-online.target docker.service
Wants=network-online.target

[Service]
User=ubuntu
EnvironmentFile=/home/ubuntu/monitor/.env
ExecStart=/usr/bin/python3 /home/ubuntu/monitor/bot.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload && sudo systemctl enable --now report-bot
systemctl status report-bot --no-pager
journalctl -u report-bot -n 20 --no-pager    # logs
```

## Troubleshooting

| Symptom                                                           | Cause / fix                                                                                                                       |
| ----------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `Out of capacity for shape VM.Standard.A1.Flex`                   | Normal. Use the retry script, try all ADs, try different times of day.                                                            |
| `CannotParseRequest` (400)                                        | Check `--compartment-id` is the **tenancy** OCID (`ocid1.tenancy...`), not the user OCID.                                         |
| CLI `FileNotFoundError ... <path to your private keyfile> # TODO` | Replace the `key_file=` placeholder in `~/.oci/config`.                                                                           |
| "Permissions too open" warning                                    | `chmod 600 ~/.oci/config`                                                                                                         |
| Public IPv4 toggle greyed out in console                          | Create the VCN first (step 1), then select the existing public subnet.                                                            |
| 80/443 unreachable though security list allows them               | iptables rules inserted after the REJECT rule (step 7).                                                                           |
| 502 in Caddy logs right after start                               | n8n still starting. Scanner noise (`/.env`, `/wp-admin`) is normal on a public IP.                                                |
| `--debug` makes the script treat every error as a retry           | Debug output contains words matched by the retry pattern. Don't leave it on.                                                      |
| `pg_restore: database "n8n" does not exist`                       | The `CREATE DATABASE` statement did not run. Create it (step 9), then restore again.                                              |
| Statements after `\password` in psql are ignored                  | `\password` takes the rest of the line. Run it on its own, or use separate `-c` options.                                          |
| `network db declared as external, but could not be found`         | `docker network create --subnet 172.30.0.0/24 db` (step 8).                                                                       |
| Port 5432 times out from outside the VM                           | Unresolved, see the known issue in step 9.                                                                                        |
| `/report` gets no reply                                           | `systemctl status report-bot`, then `journalctl -u report-bot -n 20`. A webhook set on the bot blocks polling (`getWebhookInfo`). |
| `sudo nvim` ignores your config                                   | It runs as root, which has its own config. Use `sudoedit` with `EDITOR=nvim` set.                                                 |

## Do not commit

`~/.oci/` (config and API key), SSH private keys, every `.env` (`~/n8n`, `~/postgres` and `~/monitor`), the Telegram bot token and chat ID, `~/postgres/certs/`, `~/postgres/backups/`, database dumps (including `~/n8n/n8n.dump`), `launch.log` (may contain OCIDs), and your instance IP.
