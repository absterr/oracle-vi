# Proxy (Caddy)

One Caddy serves every web app on the VM. It publishes ports 80 and 443, gets the HTTPS certificate automatically, and reaches apps by container name over the `proxy` Docker network. Postgres later reuses its certificate.

Only one container can publish 80 and 443, which is why Caddy is its own stack and not bundled with n8n. Names are listed in the [README](../README.md#docker-names).

Prerequisites: the VM is set up with ports 80 and 443 open ([Oracle VM](oracle-vm.md#7-server-setup)) and the DuckDNS name points at it.

## 1. Directories and network

```bash
mkdir -p ~/stacks/{proxy,postgres,n8n}
docker network create proxy
```

## 2. Files

```
~/stacks/proxy/
├── compose.yaml      from this repo: proxy/compose.yaml
└── Caddyfile
```

Copy [`proxy/compose.yaml`](../proxy/compose.yaml) from this repository.

`~/stacks/proxy/Caddyfile` (the site address is your hostname without `https://`, the upstream is the n8n container name):

```
n8n.example.duckdns.org {
    reverse_proxy enz-n8n:5678
}
```

`cert-sync.sh` ([Postgres](postgres.md)) reads `DOMAIN` from `~/stacks/n8n/.env`. Create that file now with only this line, the [n8n guide](n8n.md#1-files) adds the rest:

```bash
(umask 077; echo 'DOMAIN=n8n.example.duckdns.org' > ~/stacks/n8n/.env)
```

## 3. Start it

```bash
cd ~/stacks/proxy && docker compose up -d
docker compose logs caddy | tail -20    # certificate issued?
```

A 502 from the site is expected until n8n runs. The certificate and the Let's Encrypt account live in the `caddy-main-data` volume. Do not delete it, requesting certificates repeatedly can hit Let's Encrypt rate limits.

## Adding another app

1. Add a site block to the Caddyfile with that app's hostname and `reverse_proxy <container-name>:<port>`.
2. In the app's compose file, join the external `proxy` network (do not publish 80 or 443).
3. `cd ~/stacks/proxy && docker compose restart caddy`.

Next: [Postgres](postgres.md).
