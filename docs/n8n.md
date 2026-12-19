# n8n

Run n8n behind the shared Caddy ([Proxy](proxy.md)). It reaches Postgres ([Postgres](postgres.md)) over the `db` Docker network and Caddy over the `proxy` network, and publishes no ports of its own. Names are listed in the [README](../README.md#docker-names).

Prerequisites: the Proxy and Postgres guides are done, and the `n8n` role and database exist.

## 1. Files

```
~/stacks/n8n/
├── compose.yaml      from this repo: n8n/compose.yaml
└── .env
```

Copy [`n8n/compose.yaml`](../n8n/compose.yaml) from this repository. It pins the n8n version, check the latest release notes before bumping it.

`~/stacks/n8n/.env` (`chmod 600 .env`, no quotes around values, `DOMAIN` has no `https://`). `DOMAIN` already exists from the Proxy guide, add the rest:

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

`DB_POSTGRESDB_HOST=postgres` is the Postgres service name, resolved on the `db` network.

## 2. Migrating an existing n8n from Neon (optional)

Do this before starting n8n for the first time here. Keep the same `N8N_ENCRYPTION_KEY`. Stop the old n8n first so nothing writes during the dump and two instances don't both run triggers. This copies workflows, credentials, users and settings, and leaves run history behind. `N8N_WEBHOOK_URL` needs a recent n8n (older versions use `WEBHOOK_URL`).

```bash
mkdir -p ~/archive && chmod 700 ~/archive
umask 077
read -rsp 'Neon direct URL: ' NEON_URL; echo       # direct (non-pooled) connection string
docker run --rm postgres:18 pg_dump -Fc --exclude-table-data='execution_*' "$NEON_URL" > ~/archive/n8n.dump && echo OK
```

Use the Postgres major version that Neon runs (`SELECT version()`). Then restore into the empty `n8n` database:

```bash
cd ~/stacks/postgres
docker compose exec -T postgres pg_restore -U n8n -d n8n --no-owner --no-privileges --exit-on-error < ~/archive/n8n.dump && echo OK
```

Start n8n (section 3) and check that workflows and credentials are present. Keep the old n8n config and the Neon database until the new setup has been stable for a few days, that is the rollback.

Keep the dump in `~/archive`, not in `~/stacks/postgres/backups/`, because `backup.sh` deletes files there after 7 days. Delete it once nightly backups are confirmed.

## 3. Start n8n

```bash
cd ~/stacks/n8n && docker compose up -d
docker compose ps
docker compose logs n8n | tail -30
```

Ctrl+C only stops `logs -f`. Containers run on, and `restart: unless-stopped` brings them back after a reboot.

Open `https://<your domain>` and create the owner account. Use a strong unique password, the login page is public.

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
cd ~/stacks/n8n && docker compose pull && docker compose up -d
```
