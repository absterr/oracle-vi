# n8n and Caddy

Run n8n behind Caddy (automatic HTTPS). Postgres lives in its own stack ([Postgres](postgres.md)) and n8n reaches it over a shared Docker network.

Order: do section 1 here, then set up Postgres, then come back for section 3 (and section 2 first if you are migrating from Neon).

## 1. Files

Create the shared network first:

```bash
docker network create --subnet 172.30.0.0/24 db
```

`~/n8n/Caddyfile`:

```
n8n.example.duckdns.org {
    reverse_proxy n8n:5678
}
```

`~/n8n/compose.yaml`: copy [`n8n/compose.yaml`](../n8n/compose.yaml) from this repository. It pins the n8n version, check the latest release notes before bumping it.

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
DB_POSTGRESDB_PASSWORD=<n8n role password from the Postgres guide>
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

Now set up [Postgres](postgres.md), then return here.

## 2. Migrating an existing n8n from Neon (optional)

Do this after Postgres is up and before starting n8n. Keep the same `N8N_ENCRYPTION_KEY`. Stop n8n first so nothing writes during the dump and two instances don't both run triggers. This copies workflows, credentials, users and settings, and leaves run history behind. `N8N_WEBHOOK_URL` needs a recent n8n (older versions use `WEBHOOK_URL`).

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

Start n8n (section 3) and check that workflows and credentials are present. Rollback: restore your old `compose.yaml` and `.env` and start n8n again, while the old database still exists.

Keep the dump until nightly backups are confirmed and n8n has been stable for a few days, then delete it. Do not keep it in `~/postgres/backups/`, `backup.sh` deletes files there after 7 days.

## 3. Start n8n

```bash
cd ~/n8n && docker compose up -d
docker compose ps
docker compose logs n8n | tail -30
```

Ctrl+C only stops `logs -f`. Containers run on, and `restart: unless-stopped` brings them back after a reboot.

## 4. Failed-run alerts (error workflow)

Needs the Telegram bot from [Monitoring](monitoring.md#telegram-bot).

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

## Updating n8n

After bumping the pinned version in `compose.yaml` (back up first, see [Postgres](postgres.md#backups)):

```bash
cd ~/n8n && docker compose pull && docker compose up -d
```

Use a strong unique n8n password. The login page is public.
