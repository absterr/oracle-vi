# Oracle Cloud Always Free ARM VM + n8n

Provision an Always Free Ampere A1 VM (2 OCPU / 12 GB, Ubuntu 24.04 aarch64) on Oracle Cloud Infrastructure (OCI), even when the console says "out of capacity", then run n8n behind Caddy (HTTPS) with a Neon Postgres database.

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
- A Neon Postgres database (free) if using n8n.

## 1. Network (do this before the instance)

Creating the VCN inside the instance form left the public IP toggle disabled. Create it first.

1. Console: Networking > Virtual cloud networks > **Start VCN Wizard** > **Create VCN with Internet Connectivity**. Accept the defaults (public subnet 10.0.0.0/24).
2. Open the VCN > Security Lists > Default Security List > **Add Ingress Rule**, twice:
    - Source CIDR `0.0.0.0/0`, protocol TCP, destination port `80`
    - Same, destination port `443`
    - Leave source port range blank. Do not use a range like `80-443`.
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

## 8. n8n + Caddy

`~/n8n/Caddyfile`:

```
n8n.example.duckdns.org {
    reverse_proxy n8n:5678
}
```

`~/n8n/compose.yaml`:

```yaml
services:
    n8n:
        image: docker.n8n.io/n8nio/n8n
        restart: unless-stopped
        env_file: .env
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
```

`~/n8n/.env` (`chmod 600 .env`, no quotes around values, `DOMAIN` has no `https://`):

```
DOMAIN=n8n.example.duckdns.org
N8N_ENCRYPTION_KEY=<openssl rand -hex 32, or your existing key when migrating>
DB_TYPE=postgresdb
DB_POSTGRESDB_HOST=<neon host>
DB_POSTGRESDB_PORT=5432
DB_POSTGRESDB_DATABASE=<db>
DB_POSTGRESDB_SCHEMA=public
DB_POSTGRESDB_USER=<user>
DB_POSTGRESDB_PASSWORD=<password>
DB_POSTGRESDB_SSL_ENABLED=true
DB_PING_TIMEOUT_MS=10000
EXECUTIONS_DATA_PRUNE=true
EXECUTIONS_DATA_MAX_AGE=72
EXECUTIONS_DATA_SAVE_ON_SUCCESS=none
N8N_DIAGNOSTICS_ENABLED=false
GENERIC_TIMEZONE=<your/timezone>
```

Start:

```bash
cd ~/n8n && docker compose up -d
docker compose ps
docker compose logs caddy | tail -20    # Caddy certificate issued?
```

Ctrl+C only stops `logs -f`. Containers run on, and `restart: unless-stopped` brings them back after a reboot.

Migrating from another n8n: keep the same `N8N_ENCRYPTION_KEY` and database, and stop the old instance first so two instances don't both run triggers. `N8N_WEBHOOK_URL` needs a recent n8n (older versions use `WEBHOOK_URL`).

## 9. Maintenance

```bash
cd ~/n8n && docker compose pull && docker compose up -d   # update (back up the DB first)
df -h / && docker system df                               # disk
```

- Create a boot volume backup (Console > Boot volumes > Backups). Five are free.
- Keep `N8N_ENCRYPTION_KEY` and DB credentials in a password manager, not only on the VM.
- Check the instance's Monitoring graphs weekly for the idle-reclaim thresholds.
- Use a strong unique n8n password. The login page is public.

## Troubleshooting

| Symptom                                                           | Cause / fix                                                                               |
| ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `Out of capacity for shape VM.Standard.A1.Flex`                   | Normal. Use the retry script, try all ADs, try different times of day.                    |
| `CannotParseRequest` (400)                                        | Check `--compartment-id` is the **tenancy** OCID (`ocid1.tenancy...`), not the user OCID. |
| CLI `FileNotFoundError ... <path to your private keyfile> # TODO` | Replace the `key_file=` placeholder in `~/.oci/config`.                                   |
| "Permissions too open" warning                                    | `chmod 600 ~/.oci/config`                                                                 |
| Public IPv4 toggle greyed out in console                          | Create the VCN first (step 1), then select the existing public subnet.                    |
| 80/443 unreachable though security list allows them               | iptables rules inserted after the REJECT rule (step 7).                                   |
| 502 in Caddy logs right after start                               | n8n still starting. Scanner noise (`/.env`, `/wp-admin`) is normal on a public IP.        |
| `--debug` makes the script treat every error as a retry           | Debug output contains words matched by the retry pattern. Don't leave it on.              |

## Do not commit

`~/.oci/` (config and API key), SSH private keys, `.env`, `launch.log` (may contain OCIDs), and your instance IP.
