# Oracle Cloud Always Free ARM VM + n8n + Postgres

Provision an Always Free Ampere A1 VM (2 OCPU / 12 GB, Ubuntu 24.04 aarch64) on Oracle Cloud Infrastructure (OCI), even when the console says "out of capacity", then run n8n behind a shared Caddy (HTTPS) with a self-hosted Postgres 18 that can also serve other projects, plus Telegram alerts and a daily status report.

Tested on: Frankfurt region, December 2026. Re-check limits and UI against Oracle's docs, they change.

## Status

- **Working**
    - VM and n8n (3.4.3) behind a shared Caddy instance.
    - Self-hosted Postgres used by n8n.
    - Nightly backup script.
    - Daily Telegram report and `/report` command.
    - Error workflow that sends failed executions to Telegram.
    - External Postgres access ([see documentation](docs/postgres.md#connecting-from-outside-the-vm)): TLS login and rejection rules tested from a laptop. No application role besides `n8n` exists yet, so no actual project has connected.

- **Not done**
    - Workflow timeouts.
    - External health monitoring.
    - Database browser UI.

## Guides

Follow them in this order:

1. [Oracle VM](docs/oracle-vm.md): network, OCI CLI, instance creation, DNS, SSH, server setup.
2. [Proxy](docs/proxy.md): the shared Caddy and its HTTPS certificate.
3. [Postgres](docs/postgres.md): server, TLS, roles, backups.
4. [n8n](docs/n8n.md): files, Neon migration, error workflow.
5. [Monitoring](docs/monitoring.md): Telegram bot, daily report, `/report` command.
6. [Troubleshooting](docs/troubleshooting.md): symptoms and fixes.

## Layout on the VM

```
~/stacks/proxy      what runs: compose.yaml, Caddyfile
~/stacks/postgres   compose.yaml, .env, pg_hba.conf, certs/, backups/, backup.sh, cert-sync.sh
~/stacks/n8n        compose.yaml, .env
~/ops/monitor       operational scripts: report.sh, bot.py, .env
~/projects          your own node and python projects (create when needed)
```

Rule: `stacks` is what runs, `ops` is operational scripts, `projects` is what you develop.

Where each file in this repository goes:

| In this repository                                   | On the VM                     |
| ---------------------------------------------------- | ----------------------------- |
| `proxy/compose.yaml`                                 | `~/stacks/proxy/compose.yaml` |
| `postgres/compose.yaml`, `backup.sh`, `cert-sync.sh` | `~/stacks/postgres/`          |
| `n8n/compose.yaml`                                   | `~/stacks/n8n/compose.yaml`   |
| `report/report.sh`, `bot.py`                         | `~/ops/monitor/`              |

## Docker names

Every name is pinned, so nothing depends on the directory a stack lives in. Scheme: lowercase words joined by hyphens, `<thing>-main` for shared infrastructure, an `enz-` prefix for things that belong to this n8n. Check this table before adding anything, a clash is easiest to spot here.

| Kind                          | Name                                | Used by                                          |
| ----------------------------- | ----------------------------------- | ------------------------------------------------ |
| Project / service / container | `proxy` / `caddy` / `caddy-main`    | publishes 80 and 443                             |
| Project / service / container | `postgres` / `postgres` / `pg-main` | publishes 5432                                   |
| Project / service / container | `n8n` / `n8n` / `enz-n8n`           | no published ports                               |
| Volume                        | `caddy-main-data`                   | certificate and ACME account, mounted at `/data` |
| Volume                        | `pg-main-data`                      | database files, mounted at `/var/lib/postgresql` |
| Volume                        | `enz-n8n-data`                      | n8n files, mounted at `/home/node/.n8n`          |
| Network                       | `proxy` (external)                  | `caddy-main`, `enz-n8n`                          |
| Network                       | `db` (external, 172.30.0.0/24)      | `pg-main`, `enz-n8n`                             |
| Port                          | 80, 443 on 0.0.0.0                  | `caddy-main`                                     |
| Port                          | 5432 on 0.0.0.0                     | `pg-main`                                        |

- Duplicate container names make Docker refuse to start. Run `docker volume ls` before pinning a new volume name.
- Only one container can publish 80 and 443. A second web app joins the `proxy` network and gets a site block in the existing Caddyfile, see [Proxy](docs/proxy.md#adding-another-app).

## Repository layout

```
.
├── README.md
├── .env.example          every environment variable used, with notes
├── create-instance.sh    OCI instance retry loop
├── docs/                 the guides above
├── proxy/
│   └── compose.yaml      shared Caddy
├── postgres/
│   ├── compose.yaml      Postgres with TLS
│   ├── backup.sh         nightly dumps
│   └── cert-sync.sh      copies Caddy's certificate for Postgres
├── n8n/
│   └── compose.yaml      n8n
└── report/
    ├── report.sh         status report to Telegram
    └── bot.py            listens for /report
```

This repository is documentation only. The scripts and compose files here are copies to place on the VM, each guide says where. Paths in the guides are the paths on the VM.

## Limits to know

- Always Free A1 quota: **2 OCPU / 12 GB total** (enforced since 2026). Do not request more, instances over the quota get disabled.
- Always Free storage: 200 GB combined. Ubuntu image default boot volume is ~46.6 GB.
- Resources must be created in your **home region**.
- Idle reclaim: Oracle may reclaim an instance if, over 7 days, CPU (95th percentile), network, and (A1) memory are all under 20%. Reclaim usually means the instance is stopped, not deleted, but Oracle does not document this. Keep backups.
- The console may fix A1.Flex at 1 OCPU / 6 GB. The CLI lets you set 2 / 12.
- A1 capacity is often unavailable. Retry with the script in [Oracle VM](docs/oracle-vm.md#4-create-the-instance-retry-loop).

## Requirements

- OCI account (Free Tier), a domain or free DuckDNS subdomain.
- A machine with bash, and [uv](https://docs.astral.sh/uv/) (or [pip](https://pip.pypa.io/en/stable/)).
- A Telegram account (for alerts and reports).

## Do not commit

`~/.oci/` (config and API key), SSH private keys, every `.env` (`~/stacks/n8n`, `~/stacks/postgres` and `~/ops/monitor` on the VM), the Telegram bot token and chat ID, `~/stacks/postgres/certs/`, `~/stacks/postgres/backups/`, database dumps (including anything in `~/archive`), `launch.log` (may contain OCIDs), and your instance IP.
