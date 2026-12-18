# Oracle Cloud Always Free ARM VM + n8n + Postgres

Provision an Always Free Ampere A1 VM (2 OCPU / 12 GB, Ubuntu 24.04 aarch64) on Oracle Cloud Infrastructure (OCI), even when the console says "out of capacity", then run n8n behind Caddy (HTTPS) with a self-hosted Postgres 18 that can also serve other projects, plus Telegram alerts and a daily status report.

Tested on: Frankfurt region, December 2026. Re-check limits and UI against Oracle's docs, they change.

## Status

- Working: VM, n8n (3.4.3) behind Caddy, self-hosted Postgres used by n8n, nightly backups script, daily Telegram report and `/report` command.
- Set up, not tested: error workflow that sends failed runs to Telegram.
- Not working yet: connecting to Postgres from outside the VM (see [Postgres](docs/postgres.md#known-issue-no-access-from-outside-the-vm)). Connections from other containers on the VM work.
- Not done yet: workflow timeouts, health check with an outside monitor, database browser UI.

## Guides

Follow them in this order:

1. [Oracle VM](docs/oracle-vm.md): network, OCI CLI, instance creation, DNS, SSH, server setup.
2. [n8n and Caddy](docs/n8n.md): files, certificate, Neon migration, error workflow.
3. [Postgres](docs/postgres.md): server, TLS, roles, backups.
4. [Monitoring](docs/monitoring.md): Telegram bot, daily report, `/report` command.
5. [Troubleshooting](docs/troubleshooting.md): symptoms and fixes.

n8n and Postgres depend on each other. [n8n](docs/n8n.md) says when to switch to Postgres and when to come back.

## Repository layout

```
.
├── README.md
├── .env.example          every environment variable used, with notes
├── create-instance.sh    OCI instance retry loop
├── docs/                 the guides above
├── n8n/
│   └── compose.yaml      n8n and Caddy
├── postgres/
│   ├── compose.yaml      Postgres with TLS
│   ├── backup.sh         nightly dumps
│   └── cert-sync.sh      copies Caddy's certificate for Postgres
└── report/
    ├── report.sh         status report to Telegram
    └── bot.py            listens for /report
```

This repository is documentation only. The scripts here are copies to place on the VM, each guide says where. Paths in the guides are the paths on the VM.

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

`~/.oci/` (config and API key), SSH private keys, every `.env` (`~/n8n`, `~/postgres` and `~/monitor` on the VM), the Telegram bot token and chat ID, `~/postgres/certs/`, `~/postgres/backups/`, database dumps (including `~/n8n/n8n.dump`), `launch.log` (may contain OCIDs), and your instance IP.
